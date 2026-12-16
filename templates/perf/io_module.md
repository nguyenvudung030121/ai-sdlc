---
module: __MODULE__
app: __APP__
stack: __STACK__
kind: io
created: __DATE__
---
# __MODULE__ — Data & Disk I/O performance

<!-- Local measurements, kept between runs so later runs compare with earlier ones. Written by /ai-sdlc:perf; `sdlc perf run` appends to Runs. -->

## Scenarios
| Scenario | What it exercises | Scale / Ladder | Target (only if the user set one) |
|---|---|---|---|
| <scenario> | <Parquet/Arrow stream, parser, writer, or bulk pipeline> | <e.g. --ladder 50m,500m --cold-cache> | <e.g. ≥ 200 MB/s · O(1) RSS ≤ 512 MB> |

## Environment — a run on another machine, filesystem or dataset is not comparable
- Machine: __MACHINE__
- Storage: <NVMe / SSD / VM disk · ext4/XFS/NTFS> · Python: <version · uv lock hash>
- Synthetic data: <generated via DuckDB in temp dir and cleaned up after run — never left in repo or test fixtures>

## Findings (latest audit, biggest impact first)
| # | Impact | Evidence (numbers · file:line) | Fix idea | Status |
|---|---|---|---|---|

## Runs (medians of the repeats; appended by `sdlc perf run` — keep this section last)
| Date | Label | Scenario | Commit | Scale | Wall ms | MB/s | Rows/s | Peak RSS MB | Peak USS MB | I/O Read MB | Status |
|---|---|---|---|---|---|---|---|---|---|---|---|
