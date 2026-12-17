# Checklist: self-review (a small, low-risk diff — `sdlc review tier` said `self`)

Read your own diff once (`bash ai-sdlc/bin/sdlc diff`; after the gatekeeper's PASS only the change since: `bash ai-sdlc/bin/sdlc diff --since-review`), as if someone else wrote it. Any "no" below ⇒ fix it, re-run the gate, read again.
Unsure about one of them ⇒ do not record a self-review: spawn the `ai-sdlc:gatekeeper` agent instead.

1. **The request:** every AC / every sentence of the request is done — not more (scope creep), not less.
2. **Boundaries:** `>` vs `>=`, empty, null/undefined, 0 / 1 / many, rounding, time zone — the one the request is about is right *and tested*.
3. **The test would catch it:** break the new behavior in your head — does a test fail? A test that only checks "no error" or mocks the thing under test does not count.
4. **Error paths:** missing record, upstream failure, bad input are handled where the code around it handles them — not swallowed, not newly thrown to a caller that does not expect it.
5. **Contract:** a changed response, type, function signature or behavior is updated at every caller — `git grep` it, files outside the diff too (backend and client).
6. **Leftovers:** no debug output, commented-out code, unused imports or dead code added.
7. **Project:** the touched code follows `sdlc rules` for these paths (layer, golden file) and no guardrail in `ai-sdlc/project.md`.
8. **Specs (step 5):** the behavior this task added or changed, and any rule the user stated, is in `ai-sdlc/specs/` as draft — or the change is a
   refactor / fix / styling / config / tests only and you say so ("nothing to record: refactor").
9. **Skeptic check (try to break it):** name one concrete edge input or caller outside the diff that could break this change — and point to the exact test assertion or real caller guard that stops it. Comments claiming "safe / handled upstream" do not count without checking the caller.

Then record it, naming what you checked in one line:
`bash ai-sdlc/bin/sdlc review self "ACs 1-2 done; boundary 100 inclusive tested; error path unchanged; no contract change; spec recorded"`
