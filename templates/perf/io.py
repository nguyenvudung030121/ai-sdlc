#!/usr/bin/env python3
"""Data & Disk I/O benchmark scenario for __MODULE__ / __SCENARIO__.

Run via:
  bash ai-sdlc/bin/sdlc perf run __MODULE__ __SCENARIO__ --label baseline --repeat 3 --ladder 10m,100m --cold-cache

Contract with `sdlc perf run` (`tools/io_bench_runner.py`):
- Accepts `--scale <spec>` (e.g. 10m, 100m, 1g), `--cold-cache`, `--summary-export <path>`.
- Generates synthetic input outside the timed section (prefer DuckDB `range(N)` + `COPY ... TO` over slow Python loops).
- Evicts Linux page cache rootlessly via `os.posix_fadvise(..., POSIX_FADV_DONTNEED)` when `--cold-cache` is set.
- Writes JSON to `--summary-export` with `wall_ms`, `bytes_processed`, `rows_processed`, and optional `thresholds` (`{name: crossed_bool}`).
"""

import argparse
import json
import os
from pathlib import Path
import tempfile
import time


def parse_size_bytes(spec: str) -> int:
    s = (spec or "10m").strip().lower()
    if s == "default":
        return 10 * 1024 * 1024
    mult = 1
    for suffix, factor in (("gb", 1024**3), ("g", 1024**3), ("mb", 1024**2), ("m", 1024**2), ("kb", 1024), ("k", 1024)):
        if s.endswith(suffix):
            s = s[: -len(suffix)]
            mult = factor
            break
    return max(1, int(float(s) * mult))


def drop_page_cache(path: Path) -> None:
    """Rootless Linux cold-cache eviction for a specific file (no-op on macOS/Windows)."""
    if not hasattr(os, "posix_fadvise") or not hasattr(os, "POSIX_FADV_DONTNEED"):
        return
    with path.open("rb") as fh:
        os.posix_fadvise(fh.fileno(), 0, 0, os.POSIX_FADV_DONTNEED)


def generate_input(target: Path, target_bytes: int) -> int:
    """Generate synthetic benchmark input. Replace with DuckDB `COPY (SELECT ... FROM range(N)) TO ... (FORMAT PARQUET)` for Parquet workloads."""
    line = b'{"@timestamp":"2026-01-01T00:00:00Z","ecs":{"version":"9.0.0"},"event":{"action":"process_started"},"source":{"ip":"10.0.0.1"}}\n'
    rows = max(1, target_bytes // len(line))
    chunk = line * min(rows, 8192)
    written = 0
    with target.open("wb") as fh:
        while written < rows:
            n = min(rows - written, 8192)
            fh.write(chunk if n == 8192 else line * n)
            written += n
    return rows


def run_workload(input_path: Path) -> int:
    """Replace this body with the real streaming parser/writer/pipeline under test."""
    rows = 0
    with input_path.open("rb", buffering=1024 * 1024) as fh:
        for _ in fh:
            rows += 1
    return rows


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--scale", default="10m")
    parser.add_argument("--cold-cache", action="store_true")
    parser.add_argument("--summary-export", required=True)
    args = parser.parse_args()

    target_bytes = parse_size_bytes(args.scale)
    with tempfile.TemporaryDirectory(prefix="sdlc-perf-io-") as tmp:
        inp = Path(tmp) / "input.ndjson"
        generate_input(inp, target_bytes)
        actual_bytes = inp.stat().st_size
        if args.cold_cache:
            drop_page_cache(inp)

        t0 = time.perf_counter()
        rows = run_workload(inp)
        wall_ms = (time.perf_counter() - t0) * 1000.0

    summary = {
        "wall_ms": round(wall_ms, 2),
        "bytes_processed": actual_bytes,
        "rows_processed": rows,
        # Optional user-set thresholds: {"throughput>=200MB/s": (actual_bytes / 1048576 / (wall_ms / 1000)) < 200}
        "thresholds": {},
    }
    Path(args.summary_export).write_text(json.dumps(summary), encoding="utf-8")


if __name__ == "__main__":
    main()
