# Checklist: core (always)

BLOCK if:
- Gate `--full` not green, or G0 red (then nothing else is trustworthy).
- A test was weakened, skipped or deleted to get green; a baseline was raised.
- New/changed tests lack the trace tag; no real RED evidence for test-first work.
- A changed file cannot be traced to an AC/requirement (scope creep) — ask, default to "creep".
- A PENDING project decision is touched without the user's answer.
- Data-state (if on): UI looks real while still mock with no notice; UNKNOWN area touched without updating `ai-sdlc/data-state.md`.
- Project guardrails in `ai-sdlc/project.md` violated.
- An applicable e2e suite is `MISSING`/`STALE`/`FAIL`/`NOTREADY` (`sdlc e2e status`) and the user did not waive it.
- Behavior contradicts a **`confirmed`** spec in `ai-sdlc/specs/` (and the user did not ask for the change).
- Code departs from a **`confirmed`** rule in `ai-sdlc/rules/` (wrong layer/location, second library for an existing job, ignores the golden file's structure). `draft` rules never BLOCK.

Should-fix (in tests this diff wrote or changed):
- A test that waits on real time (sleep, debounce, fixed delays) instead of controlling it (fake timers, a clock the test owns, waiting for a condition).
- A test that polls an expensive query in a loop or wait (a search over the whole rendered tree retried until it matches) where one cheap lookup would do.
- A test file over the project's time budget per test: G12 WARN/FAIL (`APP_<id>_TEST_SLOW_MS`) — name the expensive part.

Flag:
- Out-of-scope issues noticed but not recorded as follow-ups.
- Debug leftovers (`console.log`, `print`, `debugPrint`, commented-out code).
- Dead code / unused exports introduced by this diff.
- Comment noise (restating what code does) where the project wants minimal comments.

Never BLOCK for old debt outside the diff.
