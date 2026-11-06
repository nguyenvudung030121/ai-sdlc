# Fill `ai-sdlc/rules/` from the code (init step "Rules")

Goal: a short, evidence-backed profile of how THIS project is built, so later work imitates it instead of guessing.
Everything you write is `status: draft`, `source: scanned`. Never write `confirmed` into a file — confirming is the user's yes to `sdlc rules confirm` (step 5).

## 0. Scaffold (mechanical)
`bash ai-sdlc/bin/sdlc rules scaffold` creates `ai-sdlc/rules/` from the templates (index.md, shared.md when ≥2 apps,
`<app>/{architecture,conventions,golden-files,testing}.md`) and never overwrites an existing file.

## 1. Is there code to scan?
App with < ~5 source files, or the user says greenfield ⇒ leave that app's files `empty` and tell the user to fill them
(architecture is their decision; record it in `project.md` Decisions). Do not invent a "typical" architecture.

## 2. Scan per app (budget: ~15 files read per app; stop when answers repeat)
The reading is mechanical, the judgment is yours: spawn one `ai-sdlc:scout` per app to scan, all in one message so they run in parallel
("code scan of `<app dir>` for the rules-scan"; the list below is its reading order). Each returns facts with paths and counts, no rules.
You write the files (§3) and decide majority vs conflict (§4) from the digests; open a file yourself only when a digest is unclear,
two digests contradict each other, or a claim would decide a rule on its own. A digest that comes back empty or off-task ⇒ scan that app yourself.
Read, in this order, stopping early when the picture is stable:
1. Manifest + entry points (package.json / build.gradle(.kts) / pubspec.yaml / Package.swift / main, app module).
2. Directory tree to depth 3 (`git ls-files | head`), ignoring generated/vendor dirs.
3. **One full vertical slice**: pick a mid-sized feature and follow it from entry to data (e.g. route → service → DB,
   or screen → view model → repository → API). This reveals layers and dependency direction.
4. 2-3 other files of each main kind (to see what is consistent) and 1-2 tests.
5. Cross-cutting: error handling, config/env access, logging, DI, navigation, theming, i18n — find the shared utility, not every use.

## 3. Write the files (each ≤ ~1.5 KB, every claim has a path)
- `architecture.md` — stack with versions from the manifest; layers + allowed dependency direction; module map; data/state flow.
- `conventions.md` — naming, where new code goes, errors/logging, "use X for Y" libraries, forbidden patterns.
- `golden-files.md` — per kind of code, 1-2 exemplars: **recent, typical, clean** (check `git log -1 --format=%cr -- <file>`; avoid
  the oldest and the biggest). Paths in backticks; they must exist.
- `testing.md` — runner/command, test placement, mocking style, layers in the gate (from `sdlc.config.sh`), honest gaps. Per layer (unit / integration /
  e2e) say whether it exists, with a path: a framework's generated sample (e.g. a `/health` e2e-spec) is not a layer — a server app without real
  integration specs gets "no integration layer" as a gap (see `integration-setup.md`), never "not part of the gate".
- `shared.md` (≥2 apps) — protocol, contract source, auth between apps, client API layer, old-client/versioning concern.
- `index.md` — 5-line overview + the file table.

## 4. Majority vs conflict
- A pattern used consistently (≳80% of the files you saw) ⇒ a rule.
- Two live styles ⇒ do NOT pick one silently: list it under `Open conflicts` with both paths, and ask the user
  (AskUserQuestion, one question per conflict, ≤4 per round). The user's answer becomes the rule.
- Old style in old files, new style in recent files ⇒ rule = the new style; mention the old one as legacy.
- Cannot tell ⇒ write `unknown`, not a guess.

## 5. Close
Print `bash ai-sdlc/bin/sdlc rules status`. Ask the user (one AskUserQuestion) which drafts they want confirmed now — all, per app, or none yet
(review first: especially Open conflicts and Forbidden). For what they pick, run `bash ai-sdlc/bin/sdlc rules confirm <app|file|all>`: the hook shows them a
yes/no prompt and the command logs it. Until confirmed, agents treat drafts as hints and the gatekeeper does not block on them.
