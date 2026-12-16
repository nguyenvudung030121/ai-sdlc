---
name: perf
description: Measure, explain and fix the performance of one module or feature, on demand — backend load and web vitals with k6, Python large-file Disk I/O & O(1) memory scale ladders (`kind=io`), and mobile startup/frames with platform tools — as baseline → findings report → fixes through ai-sdlc:run → before/after check. Only when the user calls it; never part of the pipeline.
disable-model-invocation: true
argument-hint: "<module or feature> [scenario] [--check]"
---

# AI-SDLC perf — measure first, fix one thing, measure again

Scope: `$ARGUMENTS`. No gate, no hook, nothing blocks: results stay in `ai-sdlc/perf/` (local). References are under `references/` (next to this `SKILL.md`, `${CLAUDE_SKILL_DIR}/references/`).

1. **SCOPE** — find the module/feature in the code (routes, screens, services, pipelines) and run `bash ai-sdlc/bin/sdlc perf detect <path>` (app · stacks · base URL · checklists).
   Load the reference for each stack it prints: `backend.md` · `web.md` · `data-io.md` · `mobile.md`. Agree on **one** scenario in one message: what it exercises
   (endpoint / page + interaction / large-file I/O stream / app flow), data size or scale ladder (`--ladder 50m,500m`), load (VUs or req/s, steady duration) or device, and the target if the user has one —
   no target ⇒ report numbers, never invent a pass mark. Then `bash ai-sdlc/bin/sdlc perf new <module> <http|browser|io> <scenario>` and fill the
   scenario file (`.js` for k6, `.py` for `io`) and `ai-sdlc/perf/<module>.md` (Scenarios, Environment). Mobile on-device scenarios use the platform tools instead (mobile reference).
2. **READY** — `bash ai-sdlc/bin/sdlc perf check <path>` (for `io`, add `--kind io` if the app also has a web URL — no `k6` or server needed). NOT READY ⇒ stop with NEEDS_HUMAN naming exactly what to install or start. Never install
   tools, start or rebuild servers, or point load at a host outside `SDLC_PERF_HOSTS` — perf never targets production. Ask when unsure which
   database the app uses. **Seeded data never stays where e2e or other tests read it** — a shared test DB counts (e2e reads it): seed into a
   container of its own (own project / sprint / account), or write a cleanup script next to the seed script and run it when the perf work ends;
   report which one in the module file and the final message. Load that writes data follows the same rule.
3. **BASELINE** — `bash ai-sdlc/bin/sdlc perf run <module> <scenario> --label baseline` (for `io`: add `--ladder <small>,<large> --cold-cache` to prove `O(1)` memory and real disk I/O; 3 repeats, medians, recorded in the
   module file). Every later run keeps the machine, build, data and load identical, or it is not comparable.
4. **FIND** — explain the numbers with the reference's tools (CPU profile, query count / EXPLAIN, bundle and render profile, frame timeline) and the
   perf lines of the checklists `perf detect` named (`bash ai-sdlc/bin/sdlc checklist <name>`). Long profiler or log output ⇒ `ai-sdlc:scout` digest.
   A finding = impact estimate · evidence (numbers and `file:line`) · fix idea. Read code; do not change it here.
5. **REPORT** — one table, biggest impact first, also written to the module file's Findings; ask which to fix. Stop here unless the user picks.
6. **FIX** — one finding at a time through the `ai-sdlc:run` skill (own branch, test-first where testable, gate, gatekeeper). Its AC is measurable —
   "p95 of <scenario> ≤ X ms on this machine" — plus a functional test that keeps the behavior.
7. **CHECK** — after each fix: `bash ai-sdlc/bin/sdlc perf run <module> <scenario> --label after-<n>`; report before → after from the Runs table.
   A change within noise (about ±10 % between repeats) or worse is reported as such; propose dropping it rather than keeping complexity that buys nothing.

`--check` in the arguments ⇒ only steps 2–3, label `check`, compared with the module's last run.
Finish with `SDLC_RESULT: DONE <module> <metric before → after> | NEEDS_HUMAN <why>`.
