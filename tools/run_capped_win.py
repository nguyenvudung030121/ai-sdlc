#!/usr/bin/env python3
"""OS-level physical memory containment on Windows using Win32 Job Objects + IOCP watchdog.

Avoids ulimit/RLIMIT_AS traps that break PyArrow/Polars mmap arenas.
Spawns the target command CREATE_SUSPENDED, assigns it to a Job Object configured with
JOB_OBJECT_LIMIT_JOB_MEMORY | JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE (no breakaway flags),
resumes the main thread, and monitors the I/O Completion Port for memory-limit events.
On OOM, terminates the entire process tree and exits with code 137.
On wall-clock timeout (--timeout), terminates the job and exits with code 124.
"""

import argparse
import ctypes
import subprocess
import sys
import threading
import time

EXIT_OOM = 137
EXIT_TIMEOUT = 124

# Win32 constants
CREATE_SUSPENDED = 0x00000004
JOB_OBJECT_LIMIT_JOB_MEMORY = 0x00000200
JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x00002000
JobObjectAssociateCompletionPortInformation = 7
JobObjectExtendedLimitInformation = 9
JOB_OBJECT_MSG_ACTIVE_PROCESS_ZERO = 4
JOB_OBJECT_MSG_PROCESS_MEMORY_LIMIT = 7
JOB_OBJECT_MSG_JOB_MEMORY_LIMIT = 8
INFINITE = 0xFFFFFFFF
INVALID_HANDLE_VALUE = ctypes.c_void_p(-1).value


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Run a command under a hard Win32 Job Object physical memory limit.",
    )
    parser.add_argument("--mem-mb", type=int, help="Hard job memory ceiling in MiB.")
    parser.add_argument("--timeout", type=int, default=0, help="Optional wall-clock timeout in seconds.")
    parser.add_argument("--selftest", action="store_true", help="Validate CLI and constants without spawning.")
    parser.add_argument("cmd", nargs=argparse.REMAINDER, help="Command to execute (prefix with --).")
    args = parser.parse_args(argv)
    if args.cmd and args.cmd[0] == "--":
        args.cmd = args.cmd[1:]
    return args


def run_windows(mem_mb: int, timeout_s: int, cmd: list) -> int:
    from ctypes import wintypes

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

    class IO_COUNTERS(ctypes.Structure):
        _fields_ = [(f, ctypes.c_uint64) for f in (
            "ReadOperationCount", "WriteOperationCount", "OtherOperationCount",
            "ReadTransferCount", "WriteTransferCount", "OtherTransferCount",
        )]

    class JOBOBJECT_BASIC_LIMIT_INFORMATION(ctypes.Structure):
        _fields_ = [
            ("PerProcessUserTimeLimit", ctypes.c_int64),
            ("PerJobUserTimeLimit", ctypes.c_int64),
            ("LimitFlags", wintypes.DWORD),
            ("MinimumWorkingSetSize", ctypes.c_size_t),
            ("MaximumWorkingSetSize", ctypes.c_size_t),
            ("ActiveProcessLimit", wintypes.DWORD),
            ("Affinity", ctypes.c_size_t),
            ("PriorityClass", wintypes.DWORD),
            ("SchedulingClass", wintypes.DWORD),
        ]

    class JOBOBJECT_EXTENDED_LIMIT_INFORMATION(ctypes.Structure):
        _fields_ = [
            ("BasicLimitInformation", JOBOBJECT_BASIC_LIMIT_INFORMATION),
            ("IoInfo", IO_COUNTERS),
            ("ProcessMemoryLimit", ctypes.c_size_t),
            ("JobMemoryLimit", ctypes.c_size_t),
            ("PeakProcessMemoryUsed", ctypes.c_size_t),
            ("PeakJobMemoryUsed", ctypes.c_size_t),
        ]

    class JOBOBJECT_ASSOCIATE_COMPLETION_PORT(ctypes.Structure):
        _fields_ = [
            ("CompletionKey", ctypes.c_void_p),
            ("CompletionPort", wintypes.HANDLE),
        ]

    class STARTUPINFOW(ctypes.Structure):
        _fields_ = [
            ("cb", wintypes.DWORD), ("lpReserved", wintypes.LPWSTR),
            ("lpDesktop", wintypes.LPWSTR), ("lpTitle", wintypes.LPWSTR),
            ("dwX", wintypes.DWORD), ("dwY", wintypes.DWORD),
            ("dwXSize", wintypes.DWORD), ("dwYSize", wintypes.DWORD),
            ("dwXCountChars", wintypes.DWORD), ("dwYCountChars", wintypes.DWORD),
            ("dwFillAttribute", wintypes.DWORD), ("dwFlags", wintypes.DWORD),
            ("wShowWindow", wintypes.WORD), ("cbReserved2", wintypes.WORD),
            ("lpReserved2", ctypes.POINTER(wintypes.BYTE)),
            ("hStdInput", wintypes.HANDLE), ("hStdOutput", wintypes.HANDLE),
            ("hStdError", wintypes.HANDLE),
        ]

    class PROCESS_INFORMATION(ctypes.Structure):
        _fields_ = [
            ("hProcess", wintypes.HANDLE), ("hThread", wintypes.HANDLE),
            ("dwProcessId", wintypes.DWORD), ("dwThreadId", wintypes.DWORD),
        ]

    kernel32.CreateJobObjectW.restype = wintypes.HANDLE
    kernel32.CreateIoCompletionPort.restype = wintypes.HANDLE
    kernel32.CreateProcessW.argtypes = [
        wintypes.LPCWSTR, wintypes.LPWSTR, ctypes.c_void_p, ctypes.c_void_p,
        wintypes.BOOL, wintypes.DWORD, ctypes.c_void_p, wintypes.LPCWSTR,
        ctypes.POINTER(STARTUPINFOW), ctypes.POINTER(PROCESS_INFORMATION),
    ]

    h_job = kernel32.CreateJobObjectW(None, None)
    if not h_job:
        raise OSError(ctypes.get_last_error(), "CreateJobObjectW failed")

    h_iocp = kernel32.CreateIoCompletionPort(INVALID_HANDLE_VALUE, None, 0, 1)
    if not h_iocp:
        kernel32.CloseHandle(h_job)
        raise OSError(ctypes.get_last_error(), "CreateIoCompletionPort failed")

    info = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
    info.BasicLimitInformation.LimitFlags = (
        JOB_OBJECT_LIMIT_JOB_MEMORY | JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
    )
    info.JobMemoryLimit = mem_mb * 1024 * 1024
    if not kernel32.SetInformationJobObject(
        h_job, JobObjectExtendedLimitInformation, ctypes.byref(info), ctypes.sizeof(info)
    ):
        err = ctypes.get_last_error()
        kernel32.CloseHandle(h_iocp)
        kernel32.CloseHandle(h_job)
        raise OSError(err, "SetInformationJobObject(ExtendedLimit) failed")

    assoc = JOBOBJECT_ASSOCIATE_COMPLETION_PORT(ctypes.c_void_p(1), h_iocp)
    if not kernel32.SetInformationJobObject(
        h_job, JobObjectAssociateCompletionPortInformation, ctypes.byref(assoc), ctypes.sizeof(assoc)
    ):
        err = ctypes.get_last_error()
        kernel32.CloseHandle(h_iocp)
        kernel32.CloseHandle(h_job)
        raise OSError(err, "SetInformationJobObject(CompletionPort) failed")

    state = {"oom": False, "timed_out": False, "done": threading.Event()}

    def iocp_watchdog():
        msg_id = wintypes.DWORD(0)
        comp_key = ctypes.c_size_t(0)
        overlapped = ctypes.c_void_p(0)
        while True:
            ok = kernel32.GetQueuedCompletionStatus(
                h_iocp, ctypes.byref(msg_id), ctypes.byref(comp_key), ctypes.byref(overlapped), INFINITE
            )
            if not ok:
                break
            if msg_id.value in (JOB_OBJECT_MSG_JOB_MEMORY_LIMIT, JOB_OBJECT_MSG_PROCESS_MEMORY_LIMIT):
                state["oom"] = True
                kernel32.TerminateJobObject(h_job, EXIT_OOM)
                break
            if msg_id.value == JOB_OBJECT_MSG_ACTIVE_PROCESS_ZERO:
                break
        state["done"].set()

    watchdog = threading.Thread(target=iocp_watchdog, daemon=True)
    watchdog.start()

    si = STARTUPINFOW()
    si.cb = ctypes.sizeof(STARTUPINFOW)
    pi = PROCESS_INFORMATION()
    cmdline = subprocess.list2cmdline(cmd)
    buf = ctypes.create_unicode_buffer(cmdline)
    if not kernel32.CreateProcessW(
        None, buf, None, None, True, CREATE_SUSPENDED, None, None, ctypes.byref(si), ctypes.byref(pi)
    ):
        err = ctypes.get_last_error()
        kernel32.PostQueuedCompletionStatus(h_iocp, 0, 0, None)
        kernel32.CloseHandle(h_iocp)
        kernel32.CloseHandle(h_job)
        raise OSError(err, f"CreateProcessW failed for: {cmdline}")

    if not kernel32.AssignProcessToJobObject(h_job, pi.hProcess):
        err = ctypes.get_last_error()
        kernel32.TerminateProcess(pi.hProcess, 1)
        kernel32.CloseHandle(pi.hThread)
        kernel32.CloseHandle(pi.hProcess)
        kernel32.CloseHandle(h_iocp)
        kernel32.CloseHandle(h_job)
        raise OSError(err, "AssignProcessToJobObject failed")

    kernel32.ResumeThread(pi.hThread)
    kernel32.CloseHandle(pi.hThread)

    deadline = time.monotonic() + timeout_s if timeout_s > 0 else None
    while True:
        wait_ms = 200
        if deadline is not None:
            rem = deadline - time.monotonic()
            if rem <= 0:
                state["timed_out"] = True
                kernel32.TerminateJobObject(h_job, EXIT_TIMEOUT)
                break
            wait_ms = min(200, max(1, int(rem * 1000)))
        res = kernel32.WaitForSingleObject(pi.hProcess, wait_ms)
        if res == 0:
            break

    exit_code = wintypes.DWORD(1)
    kernel32.GetExitCodeProcess(pi.hProcess, ctypes.byref(exit_code))
    state["done"].wait(timeout=2.0)

    kernel32.CloseHandle(pi.hProcess)
    kernel32.CloseHandle(h_iocp)
    kernel32.CloseHandle(h_job)

    if state["oom"]:
        sys.stderr.write(f"[sdlc-memcap] OOM: job exceeded {mem_mb} MB hard limit (exit {EXIT_OOM})\n")
        return EXIT_OOM
    if state["timed_out"]:
        sys.stderr.write(f"[sdlc-memcap] timeout: job exceeded {timeout_s}s (exit {EXIT_TIMEOUT})\n")
        return EXIT_TIMEOUT
    return int(exit_code.value)


def main(argv=None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    if args.selftest:
        print(f"run_capped_win ok · platform={sys.platform} · oom_exit={EXIT_OOM} · timeout_exit={EXIT_TIMEOUT}")
        return 0
    if not args.mem_mb or args.mem_mb <= 0 or not args.cmd:
        sys.stderr.write("usage: run_capped_win.py --mem-mb <MB> [--timeout <secs>] -- <command...>\n")
        return 2
    if sys.platform != "win32":
        sys.stderr.write("run_capped_win.py requires Windows (Win32 Job Objects); use systemd-run cgroup v2 on Linux.\n")
        return 3
    return run_windows(args.mem_mb, args.timeout, args.cmd)


if __name__ == "__main__":
    sys.exit(main())
