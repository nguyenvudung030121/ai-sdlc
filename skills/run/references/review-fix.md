# Review findings (bot comments on the PR)

1. `bash ai-sdlc/bin/sdlc bb comments <PR_ID>` (or the user pastes them).
2. Classify: CRITICAL/HIGH ⇒ must fix · MEDIUM ⇒ fix if inside this change's scope · LOW/nit ⇒ optional.
3. Delegate to the `fixer` agent with the list; it checks G0 first, fixes root causes, re-runs the gate.
4. The bot does not know the project's decisions/guardrails: a finding that contradicts them is answered with a PR comment (`bb comment`), not "fixed".
5. Won't-fix of a CRITICAL/HIGH needs the user's explicit OK, recorded on the PR.
6. Push to the same branch; never open a second PR for the same task.
