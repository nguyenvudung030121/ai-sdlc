# Bug fix — prove it, then fix it (INTAKE + BUILD for a defect)

Use when existing behavior is **broken or wrong**: an error, a crash, wrong output, a regression. A wanted change to correct behavior is a feature, not a bug.
The level follows the usual rules (a source change is at least LIGHT); this file only changes what INTAKE and RED mean.

1. **Reproduce first.** Get the failing input / steps / expected vs actual from the user or the report. Cannot reproduce ⇒ say what you tried and ask; never fix blind.
2. **Root cause, not symptom.** Follow the call chain from the failing entry point to the line that is wrong. Long logs or stack traces ⇒ `ai-sdlc:scout` digest.
   A regression with a known good commit ⇒ `git log -p -- <file>`, or `git bisect run <one test command>` (ask before bisecting a long range).
3. **RED = the regression test.** A test that fails today for the reported reason (same input, same wrong output). It is the AC; it stays in the suite.
   A spec that described the wrong behavior is corrected at RECORD.
4. **GREEN** — `git grep` every caller of the function you are about to change, then fix the root cause once, in the shared code — not a patch in the
   one caller the report names, and not a fix that breaks another caller. Siblings of the bug you noticed elsewhere (the same mistake copied into other code) ⇒ follow-ups, not part of this fix.
5. Then the normal pipeline: VERIFY once, RECORD, GATEKEEP.

Commit as `fix: <id> <summary>`. Hand-off names the root cause (`file:line`), the regression test, and why it was not caught before (no test, a test that missed the boundary, a wrong spec).
