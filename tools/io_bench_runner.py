#!/usr/bin/env python3
"""Cross-OS benchmark runner for `sdlc perf run` (kind=io).

Spawns a Python Data/IO scenario in a fresh child process, samples Peak RSS/USS and
disk I/O every 50 ms via psutil (falling back to stdlib resource.getrusage when
psutil is absent), and writes a canonical JSON summary for `gate/perf.sh`.
"""

import argparse
import json
import os
import subprocess
import sys
import tempfile
import threading
import time

try:
    import psutil  # type: ignore
except Exception:
    psutil = None

try:
    import resource
except Exception:
    resource = None


def parse_scale_bytes(spec: str) -> int:
    s = (spec or "").strip().lower()
    if not s or s == "default":
        return 0
    mult = 1
    for suffix, factor in (("gb", 1024**3), ("g", 1024**3), ("mb", 1024**2), ("m", 1024**2), ("kb", 1024), ("k", 1024), ("b", 1)):
        if s.endswith(suffix):
            s = s[: -len(suffix)]
            mult = factor
            break
    try:
        return int(float(s) * mult)
    except ValueError:
        return 0


def sample_tree(pid: int, stats: dict, stop_evt: threading.Event, interval_s: float = 0.05) -> None:
    if psutil is None:
        return
    try:
        root = psutil.Process(pid)
    except Exception:
        return
    while not stop_evt.is_set():
        rss_total = 0
        uss_total = 0
        has_uss = False
        read_b = 0
        write_b = 0
        has_io = False
        try:
            procs = [root] + root.children(recursive=True)
        except Exception:
            break
        for p in procs:
            try:
                mi = p.memory_full_info() if hasattr(p, "memory_full_info") else p.memory_info()
                rss_total += getattr(mi, "rss", 0)
                if hasattr(mi, "uss"):
                    uss_total += mi.uss
                    has_uss = True
            except Exception:
                try:
                    mi = p.memory_info()
                    rss_total += getattr(mi, "rss", 0)
                except Exception:
                    pass
            try:
                io = p.io_counters()
                read_b += getattr(io, "read_bytes", 0)
                write_b += getattr(io, "write_bytes", 0)
                has_io = True
            except Exception:
                pass
        if rss_total > stats["peak_rss_bytes"]:
            stats["peak_rss_bytes"] = rss_total
        if has_uss and uss_total > stats["peak_uss_bytes"]:
            stats["peak_uss_bytes"] = uss_total
            stats["has_uss"] = True
        if has_io:
            stats["io_read_bytes"] = max(stats["io_read_bytes"], read_b)
            stats["io_write_bytes"] = max(stats["io_write_bytes"], write_b)
            stats["has_io"] = True
        stop_evt.wait(interval_s)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Run a Python Data/IO perf scenario and record metrics.")
    parser.add_argument("--python", default=sys.executable, help="Python executable for the scenario.")
    parser.add_argument("--script", required=True, help="Path to the .py scenario script.")
    parser.add_argument("--scale", default="default", help="Scale token (e.g. 50m, 500m, 2g).")
    parser.add_argument("--cold-cache", action="store_true", help="Pass --cold-cache to the scenario.")
    parser.add_argument("--summary-export", required=True, help="Output JSON summary path.")
    parser.add_argument("--memcap-sh", default="", help="Optional path to gate/memcap.sh.")
    parser.add_argument("--memcap-mb", type=int, default=0, help="Optional hard RAM cap in MiB.")
    args = parser.parse_args(argv)

    fd, scen_out = tempfile.mkstemp(prefix="sdlc-io-scen-", suffix=".json")
    os.close(fd)
    try:
        cmd = [args.python, args.script, "--scale", args.scale, "--summary-export", scen_out]
        if args.cold_cache:
            cmd.append("--cold-cache")
        if args.memcap_mb > 0 and args.memcap_sh:
            cmd = ["bash", args.memcap_sh, str(args.memcap_mb), "--"] + cmd

        stats = {
            "peak_rss_bytes": 0,
            "peak_uss_bytes": 0,
            "has_uss": False,
            "io_read_bytes": 0,
            "io_write_bytes": 0,
            "has_io": False,
        }
        stop_evt = threading.Event()
        ru_before = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss if resource else 0
        t0 = time.perf_counter()
        proc = subprocess.Popen(cmd)
        sampler = threading.Thread(target=sample_tree, args=(proc.pid, stats, stop_evt), daemon=True)
        sampler.start()
        rc = proc.wait()
        wall_ms = (time.perf_counter() - t0) * 1000.0
        stop_evt.set()
        sampler.join(timeout=1.0)
        ru_after = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss if resource else 0

        scen_data = {}
        if os.path.isfile(scen_out) and os.path.getsize(scen_out) > 0:
            try:
                with open(scen_out, encoding="utf-8") as fh:
                    scen_data = json.load(fh)
            except Exception:
                scen_data = {}
        elif rc == 0:
            sys.stderr.write(
                f"io_bench_runner: scenario '{args.scenario}' exited 0 without writing --summary-export "
                "(check that the script implements the CLI contract from templates/perf/io.py)\n"
            )
            return 2

        if stats["peak_rss_bytes"] == 0 and ru_after > 0:
            # macOS ru_maxrss is in bytes; Linux ru_maxrss is in KiB.
            peak_b = ru_after if sys.platform == "darwin" else ru_after * 1024
            # Note: RUSAGE_CHILDREN is cumulative per parent, which is fresh for each io_bench_runner.py invocation.
            if peak_b >= ru_before:
                stats["peak_rss_bytes"] = peak_b

        # Allow scenarios to report explicit wall_ms or peak_rss_mb (e.g. from internal timing excluding setup/data-gen)
        measured_wall_ms = float(scen_data.get("wall_ms") or wall_ms)
        bytes_proc = int(scen_data.get("bytes_processed") or parse_scale_bytes(args.scale) or 0)
        rows_proc = int(scen_data.get("rows_processed") or 0)
        wall_s = max(measured_wall_ms / 1000.0, 1e-6)
        mb_s = (bytes_proc / (1024.0 * 1024.0)) / wall_s if bytes_proc > 0 else None
        rows_s = rows_proc / wall_s if rows_proc > 0 else None

        peak_rss_mb = (
            float(scen_data["peak_rss_mb"])
            if "peak_rss_mb" in scen_data and scen_data["peak_rss_mb"] is not None
            else (stats["peak_rss_bytes"] / (1024.0 * 1024.0) if stats["peak_rss_bytes"] > 0 else None)
        )
        peak_uss_mb = (
            float(scen_data["peak_uss_mb"])
            if "peak_uss_mb" in scen_data and scen_data["peak_uss_mb"] is not None
            else (stats["peak_uss_bytes"] / (1024.0 * 1024.0) if stats["has_uss"] else None)
        )
        io_read_mb = (
            float(scen_data["io_read_mb"])
            if "io_read_mb" in scen_data and scen_data["io_read_mb"] is not None
            else (stats["io_read_bytes"] / (1024.0 * 1024.0) if stats["has_io"] else None)
        )
        io_write_mb = (
            float(scen_data["io_write_mb"])
            if "io_write_mb" in scen_data and scen_data["io_write_mb"] is not None
            else (stats["io_write_bytes"] / (1024.0 * 1024.0) if stats["has_io"] else None)
        )

        summary = {
            "kind": "io",
            "scale": args.scale,
            "scale_bytes": bytes_proc,
            "exit_code": rc,
            "wall_ms": round(measured_wall_ms, 2),
            "bytes_processed": bytes_proc,
            "rows_processed": rows_proc,
            "mb_per_s": round(mb_s, 2) if mb_s is not None else None,
            "rows_per_s": round(rows_s, 1) if rows_s is not None else None,
            "peak_rss_mb": round(peak_rss_mb, 2) if peak_rss_mb is not None else None,
            "peak_uss_mb": round(peak_uss_mb, 2) if peak_uss_mb is not None else None,
            "io_read_mb": round(io_read_mb, 2) if io_read_mb is not None else None,
            "io_write_mb": round(io_write_mb, 2) if io_write_mb is not None else None,
            "cold_cache": bool(args.cold_cache),
            "thresholds": scen_data.get("thresholds") or {},
        }
        os.makedirs(os.path.dirname(os.path.abspath(args.summary_export)), exist_ok=True)
        with open(args.summary_export, "w", encoding="utf-8") as fh:
            json.dump(summary, fh, indent=2)
        return rc
    finally:
        if os.path.exists(scen_out):
            try:
                os.remove(scen_out)
            except OSError:
                pass


if __name__ == "__main__":
    sys.exit(main())
