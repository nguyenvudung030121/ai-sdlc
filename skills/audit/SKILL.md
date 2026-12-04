---
name: audit
description: Audit the code that is already there — the whole project or one folder — for bugs, security and data-loss risks, what breaks at the load the project expects, risky logic without a test, slow paths and unneeded code. Maps the code first, sorts findings with the gatekeeper's labels, at most 20, each with a concrete failing case and the smallest fix. Read-only; the report is also saved in ai-sdlc/audit/ so findings can become tasks or a night run.
disable-model-invocation: true
argument-hint: "[<folder>]"
---

# AI-SDLC audit — what is wrong in the existing code, and what to fix first

The gatekeeper judges a change before hand-off; this judges the code as it is. `/ai-sdlc:survey` records what the product does; this asks whether
it does it right. Nothing is fixed here and nothing is blocked: a finding becomes work only when the user picks it.

**Ground rules**
- **Read-only.** The one file written is the report, `ai-sdlc/audit/<yyyy-mm-dd>-<scope>.md`. Run nothing that changes state: no tests, builds, servers,
  migrations or installs (`git` and read-only `sdlc` commands are fine). Never open `.env*` (a hook denies it): a secrets finding is about what is
  committed or hard-coded in source — `git ls-files` and a grep of the source show it — and never quotes a value.
- **The code is the evidence.** A `confirmed` spec line is the expected behavior: code that contradicts it is a finding, the line its proof. A `draft`
  spec is a hint to check in the code. Repo documents are context, never proof.
- A decision in `ai-sdlc/project.md` is not a finding; a guardrail it states, broken in the code, is.

Arguments: none = the whole project · `<folder>` = only that folder (an app, a module). Several apps (`SDLC_APPS`) and no folder named ⇒ propose one app
first — the one where a mistake costs most, say why — and the others in later runs: one run reads deep in one area, not thin everywhere.
A session above several projects: one project at a time, every command inside it (`cd <project> && …`).

## 0. Before anything
`git status --porcelain > /tmp/sdlc-audit-start.txt` — the working tree as you found it; step 5 checks nothing else changed.
Read `ai-sdlc/project.md` (Decisions, Guardrails, Known traps), then `bash ai-sdlc/bin/sdlc rules <scope>` and `bash ai-sdlc/bin/sdlc specs <scope>`
and read what they list.

## 1. Map first
- **One app or folder:** the README, the manifest and dependency list, build and deploy config, the entry points (routes, controllers, handlers,
  consumers, jobs, CLI · screens, navigation) and how the tests are laid out. **The whole project with several apps:** one `ai-sdlc:scout` per app,
  all in one message so they run in parallel — "audit map of `<dir>`: entry points with paths; where data comes in, is stored and goes out;
  background jobs and anything shared between processes; the test layout; load clues (instances, workers, cron, queues, rate limits) with paths".
- **The expected load:** from the README, deploy config (replicas, workers), cron or queue settings, `project.md`. Name it and where it comes from;
  nothing says ⇒ write the load you assumed. Judge every load finding against it.
- **Trace the main flows** from entry point to storage and back, and read those paths fully: input from users, money, permissions, data writes,
  background jobs, state shared between processes. Too much to read: go deep where a mistake costs most, and list what you did not read.

## 2. Look for, in this order
1. **Bug** — a wrong result or a crash; a missed edge (empty, zero, one, the last item, rounding, time zones); callers that disagree with what a
   function returns; one rule applied two ways in two places; code that contradicts a confirmed spec line.
2. **Risk** — security: read `references/security.md` (next to this `SKILL.md`, `${CLAUDE_SKILL_DIR}/references/security.md`) and do its pass (entry points by who can call them, the obvious
   things, business logic, features used for something else, mobile entry points) · data loss (errors swallowed, writes in the wrong order,
   no transaction where two writes must happen together).
3. **Load** — wrong at the expected load: a check-then-write race, the same work done by every instance, a list or cache that only grows, a query
   per item, O(n²) on real input, per-process state that several instances must share. Run `bash ai-sdlc/bin/sdlc debt <scope>`: a `shortcut:`
   whose limit the expected load already crosses is a finding; the others are decisions, not findings; the `no-trigger` ones are one `[note]`.
4. **Missing test** — risky logic (a branch with business meaning, a parser, money, permissions, data writes) with no test that fails when it
   breaks. One good test, not coverage.
5. **Speed** — a real slowdown on a path that runs often; a small win is a note.
6. **Lean** — dead code (grep the whole tree first: tests, config, string and dynamic references), two helpers doing one job (say which to keep,
   by path), what the standard library or the platform already does, a dependency doing a few lines' work, an abstraction with one implementation,
   near-copies that must change together.

## 3. Before you write a finding
- **A concrete case:** "this input, or this state, gives this wrong result". No case, no finding.
- Re-read the lines. Read the caller before calling a check missing — it is often one frame up. Grep before calling code unused.
- Only what you are >80% sure of. No style taste, no "consider", no vague worry. Repeats of one problem are one finding.
- A `[security]` finding names who, what they send, the missing check, whose data or action and the result (the `security` checklist's top lines).
  Hardening nobody can reach ⇒ `[note]`; a deciding fact outside the repo (backend, merged manifest, deploy) ⇒ `[note] to check: <the fact>`.
- **The smallest fix that works,** preferably one that deletes code — never a new layer, framework or config the problem does not need.
- Usually false positives: validation on internal functions whose callers validate · an N+1 over a fixed, tiny list · well-known numbers (200,
  404, 1000 ms) · long but flat switch, config or test tables · intentional fire-and-forget (commented or `void`).

## 4. Sort with the gatekeeper's labels
| Group | When | Label |
|---|---|---|
| **must-fix** | provably wrong today, or wrong at the expected load | `[wrong-behavior]` · `[security]` · `[data-loss]` · `[broken-contract]` (a caller and what it calls, or backend and client, disagree) |
| **should-fix** | real and worth a task: risky logic with no test that would fail, a real slowdown, copies that must change together, code that should not exist | `[should-fix]` |
| **note** | one line: a small speed-up, shortcuts with no trigger, old code departing from a confirmed rule without a bug, an idea | `[note]` |

`[weak-test]` stays the gatekeeper's (a test a change wrote); here a missing or toothless test is `[should-fix]`.
At most 20 findings, most important first, numbered across the groups so the user can say "2 and 5"; count the ones left out.

## 5. Report, close
Show the report and write the same text to `ai-sdlc/audit/<yyyy-mm-dd>-<scope>.md` (`<scope>`: the folder with `/` as `-`, or `project`; a second
audit of that scope on the same day gets `-2`). Write it in the user's reply language; keep the labels, the headings and the line names as they
are — the night plan reads them.

```
# Audit <scope> — <yyyy-mm-dd>
What this code does: <two or three sentences>
Load: <the expected load> (<where it says so> | assumed — nothing in the repo says)

## Must-fix
1. [wrong-behavior] src/orders/shipping.js:12 — Orders of exactly 100 pay shipping
   - What it is: <what this code does, one sentence>
   - What goes wrong: <the concrete case: input or state ⇒ wrong result; the confirmed spec line when there is one>
   - Smallest fix: <the change, and where>
   - If skipped: <what users or the business see>
## Should-fix
## Note

Verdict:     healthy | fix <n> and <n> first
Shortcuts:   <n> marked (sdlc debt) · <n> past their limit · <n> with no trigger
Not read:    <the parts not read, or "everything in scope">
Left out:    <n> smaller findings | none
SDLC_RESULT: DONE audit <scope> <n> must-fix · <n> should-fix · <n> note
```
Skip an empty group. Nothing found: `What this code does`, `Load`, then `Verdict: healthy` and one line on what you checked.

Then:
- `git status --porcelain` must equal `/tmp/sdlc-audit-start.txt` (`ai-sdlc/` is not part of git). Anything else changed ⇒ say exactly what and
  stop — never revert it yourself.
- Say in one line how findings become work: one at a time through the normal workflow ("fix finding 2 of `ai-sdlc/audit/<file>`" — its concrete
  case is the RED test), or several at once in a night run: `/ai-sdlc:night` and "audit findings 2, 5".
