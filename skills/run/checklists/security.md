# Checklist: security (auth, public routes, secrets, uploads, user input)

BLOCK if:
- A secret/key/token is returned to a client, logged, put in a URL, committed, or embedded in a mobile binary/config (`BuildConfig`, `Info.plist`, `.env` bundled in Flutter assets).
- A route is reachable without the auth guard the rest of the module uses, and the task did not ask for that.
- Authorization is checked on the client only, or an id from the request is trusted without checking ownership (IDOR: user A reads/edits B's record by changing an id).
- Public/share tokens resolve to more than the one resource they were issued for; guessable tokens; no expiry/revocation where the feature implies one.
- Raw SQL / shell / file path built from user input (injection, path traversal).
- File upload without size/type limits; uploaded content rendered as trusted HTML.
- AI-generated or user HTML rendered without sandbox/sanitization.
- Permission model changed in a way the project marked as a PENDING decision.

Flag:
- New endpoint without a test proving the forbidden case is forbidden.
- CORS widened, cookies without `HttpOnly`/`Secure`/`SameSite` where relevant.
- Error messages leaking internals (stack traces, SQL) to clients.
- New dependency: popular? maintained? pinned? (supply chain)
