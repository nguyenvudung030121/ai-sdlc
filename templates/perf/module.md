---
module: __MODULE__
app: __APP__
stack: __STACK__
created: __DATE__
---
# __MODULE__ — performance

<!-- Local measurements, kept between runs so later runs compare with earlier ones. Written by /ai-sdlc:perf; `sdlc perf run` appends to Runs. -->

## Scenarios
| Scenario | What it exercises | Data / load | Target (only if the user set one) |
|---|---|---|---|
| <scenario> | <endpoint, page + interaction, or app flow> | <seed size · VUs · warm-up/steady, or device> | <e.g. p95 ≤ 300 ms> |

## Environment — a run on another machine, build or data set is not comparable
- Machine: __MACHINE__
- Build: <production build / profile mode — never dev mode> · Data: <test DB, rows per table> · Started with: <command>
- Seeded data: <its own container (project / sprint / account) | removed by <cleanup script>, run on <date>> — never left where e2e or other tests read

## Findings (latest audit, biggest impact first)
| # | Impact | Evidence (numbers · file:line) | Fix idea | Status |
|---|---|---|---|---|

## Runs (medians of the repeats; appended by `sdlc perf run` — keep this section last)
| Date | Label | Scenario | Commit | p50 ms | p95 ms | p99 ms | req/s | failed | LCP p75 ms | INP p75 ms | CLS p75 | Thresholds |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
