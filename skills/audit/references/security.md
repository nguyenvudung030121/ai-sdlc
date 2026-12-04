# Audit — the security pass

Adapted from Cloudflare's security-audit skill (github.com/cloudflare/security-audit-skill, MIT): its attack classes and its rule that a finding
names a crossed boundary and a result. Its multi-agent workflow, coverage ledger and validators are not used here.

Read `bash ai-sdlc/bin/sdlc checklist security` first (and `ai-features` when the code calls a model): its BLOCK lines are what to look for, its
top lines are the bar a `[security]` finding must meet. Then go through these, in the flows you traced in step 1. Read only — never send a request
to a running service, never run the code.

## Start where the trust changes
For each entry point you mapped: who can call it (anonymous, any user, another tenant, another app, a web page, a file the user opens), what it
accepts, where the check is that limits it, and what it reaches after that check. A check one frame up counts; a check only in the UI does not.

## Obvious things — check each, literally
- Secrets committed: `git ls-files` for key, certificate and credential files; a grep of the source for `-----BEGIN`, `password =`, `apiKey`, `Bearer `.
  Name the file and line, never the value.
- `.gitignore` covers env files, keys, local config and uploads.
- Debug mode, test or seed accounts, `/debug` `/admin` `/test` `/metrics` routes: can a release build or production config turn them on?
- `TODO`/`FIXME`/`HACK` near auth, validation or permissions (`TODO: add auth`).
- `eval`, `exec`, `Function(`, a shell or SQL string built from input.
- Redirects from `next` / `return` / `url` / `redirect` parameters without an allowlist.
- CORS `*` together with credentials; cookies holding a session without `HttpOnly`/`Secure`.
- Error responses carrying stack traces, SQL or internal paths.
A flag is not yet a finding: follow it to what an actor gains, or drop it.

## Business logic — no scanner finds these
- Steps skipped, reordered or replayed: pay once, confirm twice; a finished flow started again; a cancelled one resumed.
- Partial failure: step 2 of 3 fails — is step 1 undone?
- Numbers: negative, zero, very large, rounding, string ↔ number.
- One effect, two paths: the same change reachable through an endpoint with a weaker check (bulk, import, export, admin, legacy, retry).
- Defaults: config missing, a feature flag off, a dependency down — open or closed?

## Features used for something else
- Export / backup that includes data above the caller's access, other users' data, deleted or draft records.
- Import / restore that writes records normal validation or permission would refuse.
- Search, filter or sort that reveals records the caller cannot open (counts, ordering, "no results" vs "no access").
- Error messages or flows (login, reset password, invite, register) that tell whether an account exists.
- Webhook, callback or image URLs the server fetches (SSRF), also after a redirect.

## Mobile
The `Mobile` lines of the security checklist, read in the merged-manifest sense: exported components, intent filters and link domains as the app
ships them. When the deciding file is generated or comes from the build (merged manifest, entitlements, store config), the finding is a
`[note] to check: <the fact>`, not a must-fix.

## Before you write it
The five things from the checklist (who · what they send · the missing check · whose data or action · the result) and the `file:line` of the
missing check. Missing one ⇒ `[note]` or drop it. Repeats of one root cause are one finding.
