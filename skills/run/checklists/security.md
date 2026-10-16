# Checklist: security (auth, public routes, secrets, uploads, user input)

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

Flag:
- New endpoint without a test proving the forbidden case is forbidden.
- CORS widened, cookies without `HttpOnly`/`Secure`/`SameSite` where relevant.
- Error messages leaking internals (stack traces, SQL) to clients.
- No rate limit or lockout on login, OTP, password reset, invite or expensive endpoints (where the project has a limiter).
- A cookie-authenticated, state-changing endpoint without CSRF protection (SameSite or token).
- Untrusted XML/YAML/serialized data parsed with unsafe settings (external entities, `yaml.load`, `pickle`, Java/Kotlin object deserialization);
  request objects deep-merged into config or shared objects (prototype pollution: `__proto__`, `constructor`).
- New dependency: popular? maintained? pinned? no HIGH advisory (`npm audit --audit-level=high` or the platform's equivalent)? (supply chain)
