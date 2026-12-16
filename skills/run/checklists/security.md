# Checklist: security (auth, public routes, secrets, uploads, user input, mobile entry points)

A `[security]` must-fix names all five: **who** (the lower-trust actor: another user, an anonymous caller, another app, a web page, a document)
· **what they send** (the input or action) · **the check that should stop it** and is missing · **whose data or which action** is reached ·
**the result** (reads B's record, runs as admin, token leaves the device). Missing one ⇒ not a BLOCK:
- hardening with no path an actor can reach (a missing header on a cookie that holds nothing sensitive, a best practice) ⇒ `[note]`;
- the deciding fact lives outside the repo (the backend checks it, the merged manifest, deploy or store config) ⇒ `[note] to check: <the fact>` — never guess either way.

BLOCK if:
- A secret/key/token is returned to a client, logged, put in a URL, committed, or embedded in a client bundle or mobile binary (`NEXT_PUBLIC_*`, `VITE_*`, `REACT_APP_*`,
  `BuildConfig`, `Info.plist`, `.env` bundled in Flutter assets).
- A route is reachable without the auth guard the rest of the module uses, and the task did not ask for that.
- Authorization is checked on the client only, or an id from the request is trusted without checking ownership (IDOR: user A reads/edits B's record by changing an id).
- Public/share tokens resolve to more than the one resource they were issued for; guessable tokens; no expiry/revocation where the feature implies one.
- Raw SQL / shell / file path built from user input (injection, path traversal).
- File upload without size/type limits; uploaded content rendered as trusted HTML.
- AI-generated or user HTML rendered without sandbox/sanitization.
- Permission model changed in a way the project marked as a PENDING decision.
- Passwords stored or compared in plaintext or with a fast hash (md5/sha1/sha256) instead of the project's bcrypt/argon2 helper.
- A server-side request to a URL taken from the user (webhook target, image/import URL) without a host allowlist (SSRF).
- Check-then-act on money, stock, quotas or unique slots outside a transaction/lock — two concurrent requests both pass the check.
- Web: a new auth/session token kept in `localStorage`/`sessionStorage`, or a new auth cookie without `HttpOnly`.

Mobile — BLOCK if:
- A deep link, App Link or custom scheme changes state, imports data, signs in or picks an account without the current session and user confirmation
  (another app or a web page can fire it).
- An OAuth / magic-link / invite / payment callback is accepted without checking the `state` or one-time value this app and this session started.
- A WebView exposes a native bridge (`addJavascriptInterface`, `WKScriptMessageHandler`, `JavaScriptChannel`) and checks the origin only on the first
  load, not after redirects, frames and navigation — a remote page reaches the native call.
- A share intent, opened file or notification action triggers a privileged action without checking the content type and what the user sees.
- After logout or an account switch, the previous account's data stays reachable: cache, local DB, WebView storage, widgets, notifications, background jobs.
- A token or personal data goes to logs, the clipboard, a notification preview, or storage that the OS backs up or another app can read.

Untrusted data & archive ingestion — BLOCK if:
- Calling `tar.extractall()`, `tar.extract()`, or `shutil.unpack_archive()` directly on untrusted archives — even with `filter="data"` (`CVE-2025-4517`, `CVE-2026-4360`, `CVE-2026-7774`, `CVE-2026-11940`): require a `safe_extract()` helper that resolves canonical paths under the target directory, rejects symlinks, hardlinks, special/device files, drive letters, UNC paths and `..` segments, and caps entry count plus total extracted bytes.
- Guarding against Zip Bombs using only `ZipInfo.file_size` header metadata instead of counting actual decompressed bytes streamed from the reader and aborting when the byte budget is exceeded.
- Reading untrusted Parquet files without bounding Thrift metadata (`thrift_string_size_limit`, `thrift_container_size_limit`) or schema nesting depth, opening untrusted files without `O_NOFOLLOW | O_NONBLOCK` + regular-file verification (`S_ISREG`, preventing hangs on FIFOs or device files like `/dev/zero`), or introducing banned/vulnerable parsers (`orjson` CVE-2026-120505/120506/111182, `pyarrow < 14.0.1` CVE-2023-47248).
- Passing credentials, API keys, or tokens via `subprocess` CLI arguments (exposed in `/proc/<pid>/cmdline` and Windows process command lines) instead of environment variables, stdin, or `0600` temp files.

Subprocess, MCP tool execution & cryptographic/audit integrity — BLOCK if:
- Running external binaries or OS commands via `subprocess` with `shell=True`, executing Windows `.bat`/`.cmd` scripts with untrusted arguments (`CVE-2024-24576` BatBadBut — Windows `CreateProcess` implicitly invokes `cmd.exe` even when `shell=False`), passing an unscrubbed `env` (leaving `DOTNET_STARTUP_HOOKS`, `LD_PRELOAD`, `LD_LIBRARY_PATH`, or `PYTHONPATH` exposed), or concatenating user/evidence/LLM arguments into a shell string instead of passing an argv list with `shell=False` and rejecting shell metacharacters, response-file syntax (`@file`), and dangerous exec/in-place flags (including combined short options such as `sed -i.bak` or `find -exec`).
- Validating or modifying paths against protected case, evidence, audit, or control directories without resolving symlinks and canonical paths first (allowing path traversal or symlink overwrite of read-only/evidence files).
- Writing or verifying signed decision ledgers, hash chains, approval state, or key material without holding the case/resource lock from load to save, breaking backward-compatible verification of earlier signed records, or leaking unwrapped private keys / passphrases into logs, backups, exports, or shared pending-review files.
- Exposing an MCP tool that bypasses a human-in-the-loop approval gate, or returning untrusted evidence/artifact text to an LLM without provenance / untrusted-data boundaries.

Flag:
- New endpoint without a test proving the forbidden case is forbidden.
- CORS widened, cookies without `HttpOnly`/`Secure`/`SameSite` where relevant.
- Error messages leaking internals (stack traces, SQL) to clients.
- No rate limit or lockout on login, OTP, password reset, invite or expensive endpoints (where the project has a limiter).
- A cookie-authenticated, state-changing endpoint without CSRF protection (SameSite or token).
- Untrusted XML/YAML/serialized data parsed with unsafe settings (external entities, `yaml.load`, `pickle`, Java/Kotlin object deserialization);
  request objects deep-merged into config or shared objects (prototype pollution: `__proto__`, `constructor`).
- New dependency: popular? maintained? pinned? no HIGH advisory (`npm audit --audit-level=high` or the platform's equivalent)? (supply chain)
- Debug mode, test accounts or a `/debug` / `/admin` route that a release build or production config can turn on.
- A redirect target taken from a parameter (`next`, `return`, `url`) without an allowlist (open redirect).
