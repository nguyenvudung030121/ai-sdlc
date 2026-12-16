# Checklist: Python data & large-file disk I/O (PyArrow, Parquet, Polars, DuckDB, Linux + Windows)

Applies to Python pipelines, parsers, writers, and storage modules that touch large files or run across Linux and Windows VMs.

BLOCK if:
- **PA-01 Unbounded materialization:** `pq.read_table()`, `ds.to_table()`, `.to_pandas()`, `json.load()`, `.read()`, `.readlines()`, or eager `pl.scan_*().collect()` runs on an untrusted or large-file input path without an explicit, enforced size bound — stream with `ParquetFile.iter_batches(batch_size=65_536, columns=...)`, `ds.scanner(..., batch_readahead=4, fragment_readahead=1)`, Polars `sink_parquet()`/`collect_batches()`, or DuckDB streaming.
- **PA-02 Missing column projection:** reading Parquet files without `columns=[...]` when the caller only uses a subset of fields (wastes disk I/O and RAM decoding unused columns).
- **PA-03 Small-files / tiny row groups:** writing Parquet datasets without explicit row-group sizing (`128–512 MB` target; set both `min_rows_per_group` and `max_rows_per_group` or a batch accumulator) or without `compression="zstd"` (level 3–5) where archival/lake storage is written.
- **PA-04 Memory-map handle leak:** opening temporary, mutable, or overwritten Parquet/IPC files with `memory_map=True` (C++ Arrow handles stay open until GC and trigger `WinError 32` on Windows NTFS rename/delete).
- **PA-05 Unbounded DuckDB / Polars 2.0 ordering bug:**
  - DuckDB runs on large data without `memory_limit` (50–60% of worker RAM), `temp_directory`, and `preserve_insertion_order = false` when order is not required.
  - Code relies on input row order after Polars 2.0 streaming (`collect(engine="streaming")` / `sink_parquet()`) without an explicit `.sort()`.
- **XP-01 Non-atomic writes / cross-volume replace / SMB locking:** writing directly over a live output file, creating a temp file in `/tmp` before `os.replace()` (cross-device `EXDEV` on Linux; partial reads on crash), or placing SQLite databases / locked append-only files on SMB/CIFS shares (especially with `nobrl`, causing silent corruption). Write temp files in the **same directory/volume**, `os.fsync(fd)` before closing, use `NamedTemporaryFile(delete_on_close=False)` (or close all handles first), `os.replace()` (on Windows NTFS with concurrent readers, use `MoveFileExW` + bounded retry on `WinError 32`/`5`), and `os.fsync(dir_fd)` on the parent directory for crash-consistent state/ledgers.
- **XP-02 Implicit encoding, BOM/surrogates, or raw path strings:** `open()` on text files without explicit `encoding="utf-8"` (Ruff `PLW1514`; Windows defaults to `cp1252`), reading Windows/Excel/forensic CSV exports without `encoding="utf-8-sig"` (leaks `\ufeff` into the first header), passing `surrogateescape` lone surrogates (`\udc80–\udcff`) or `\x00` NUL bytes straight into `csv.reader`/UTF-8 JSON/PyArrow/OpenSearch without sanitizing first, or string path joins instead of `pathlib.Path` (Ruff `PTH`).
- **XP-03 Lockfile unlink race:** calling `os.unlink()` / `.unlink()` on a Linux `flock` lockfile while other workers may open the same path (causes split-brain double lock on old vs new inode).
- **XP-04 Unsafe multiprocessing / Windows `c_long` overflow:**
  - Multiprocessing assuming `fork` instead of `mp.get_context("spawn")` + `if __name__ == "__main__":` (breaks on Windows and Python 3.14+ Linux default).
  - `csv.field_size_limit(sys.maxsize)` (raises `OverflowError` on Windows 32-bit `c_long`; cap at `min(sys.maxsize, 2**31 - 1)`).
- **XP-05 Cross-VM `pytest-memray` breakage:** declaring `pytest-memray` or `memray` in `pyproject.toml` without `; sys_platform != 'win32'` (no Windows wheel; breaks `uv sync` on Windows VMs) or using `@pytest.mark.limit_memory` without registering `limit_memory` under `[tool.pytest.ini_options] markers` (breaks `pytest --strict-markers` on Windows VMs).
- **XP-06 Subprocess & stdio IPC reliability (MCP servers / CLI workers):**
  - Reading subprocess `stdout` without draining `stderr` concurrently (64 KiB OS pipe deadlock), or running stdio JSON-RPC/MCP servers without unbuffered output (`-u` / `PYTHONUNBUFFERED=1`) and OS `fd 1` isolation (`os.dup(1)` + `os.dup2(2, 1)` so `print()` or C/Rust banners never corrupt JSON-RPC).
  - Killing only the parent PID (`proc.kill()`) instead of the full child process tree (`start_new_session=True` + `os.killpg` on POSIX; Windows Job Object `KILL_ON_JOB_CLOSE` + external wall-clock timer), or using Linux `PR_SET_PDEATHSIG` inside multi-threaded servers (worker thread exit kills live children).
  - Returning unbounded raw result payloads from MCP/CLI tools to an LLM instead of capping response size (e.g. 24–32 KiB) and spooling overflow to a file with explicit `truncated: true`, total counts, and an artifact handle.

Flag:
- Row-by-row Python loops transforming dicts/lists on hot ingestion paths where vectorized Arrow, Polars, or DuckDB batch operations apply.
- New streaming reader/writer shipped without an `O(1)` memory test (e.g. `@pytest.mark.limit_memory` on Unix or a scale-ladder check via `/ai-sdlc:perf`).
- Hard-coded temp directories or OS-specific path assumptions (`/tmp/...`, `C:\...`) instead of `tempfile` / config.
