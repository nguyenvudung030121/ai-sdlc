# Perf — Python Data & Large-File Disk I/O (PyArrow, Parquet, Polars, DuckDB, OpenSearch bulk)

Works identically across Claude Code, Antigravity IDE (`/sdlc-perf`), and Gemini CLI — no `k6` or HTTP server required.

## Scenario & Scale Ladder
- Create an I/O scenario with `bash ai-sdlc/bin/sdlc perf new <module> io <scenario> [app]`.
- Always prove **`O(1)` memory complexity** with a **Scale Ladder** (`--ladder 50m,500m` or `--ladder 100m,1g` — at least a 5×–10× input jump).
  If input grows ≥ 3× while Peak USS/RSS grows > `1.8×` (configurable via `--max-rss-ratio`, ignoring tiny interpreter jitter below `--min-delta-mb`),
  `sdlc perf run` automatically marks the run **`crossed (O(N) memory growth)`** and exits `1`.
- Generate synthetic data outside the timed window with **DuckDB** (`COPY (SELECT ... FROM range(N)) TO 'input.parquet' (FORMAT PARQUET, COMPRESSION ZSTD)`) instead of slow Python `Faker` loops, inside a `tempfile.TemporaryDirectory` so nothing leaks into repo/test fixtures.
- **Cold Cache (`--cold-cache`):**
  - Linux: rootless per-file eviction via `os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)` avoids measuring 15 GB/s RAM page cache instead of real NVMe/SSD I/O.
  - Windows: each repeat runs in a fresh child process; exclude the benchmark temp dir from Windows Defender real-time scan on dedicated test VMs (or note Defender overhead in `Environment`).
- Wrap heavy benchmarks in `--memcap <MiB>` (`sdlc memcap`) to verify the workload survives under the target worker RAM ceiling without OOM (exit `137`).

## Read the numbers
- **Peak USS/RSS grows linearly with `--ladder` input size** ⇒ hidden materialization (`pq.read_table`, `.to_pandas()`, `list[dict]`, eager `.collect()`, unbounded DuckDB). Fix streaming before optimizing CPU.
- **Throughput stalls far below disk bandwidth while CPU is near 100%** ⇒ Python row-by-row loop, JSON/regex parsing, or per-row object allocation. Vectorize in Arrow/Polars/DuckDB or batch transforms.
- **Throughput stalls while CPU is low** ⇒ tiny Parquet row groups (metadata/seek thrash), unprojected wide columns, unbuffered reads, or OpenSearch bulk chunking/refresh stalls.

## Find the cause
- **CPU:** `py-spy record --native -o profile.svg -- <cmd>` (captures both Python and C++/Rust Arrow/Polars/DuckDB frames) or `cProfile` + `pstats`.
- **Memory allocations:** `memray run` / `pytest --memray` (`@pytest.mark.limit_memory("256 MB")` on Linux/macOS/WSL2) to pinpoint the exact native + Python allocation stack.
- **DuckDB:** `EXPLAIN ANALYZE` + verify `memory_limit` (50–60% RAM), `temp_directory`, and `preserve_insertion_order = false`.
- **Checklists:** `python-data-io`, `opensearch-ecs`.

## Typical fixes (each one is a task through ai-sdlc:run, measured again)
Stream with `ParquetFile.iter_batches(batch_size=65_536, columns=...)` or `ds.scanner(..., batch_readahead=4, fragment_readahead=1)` ·
coalesce Parquet writes into `128–512 MB` ZSTD row groups · replace Python row loops with vectorized Arrow/Polars/DuckDB expressions ·
use `streaming_bulk` with `3–15 MiB` `max_chunk_bytes` + `http_compress=True` and remove `refresh=True` from loops.
