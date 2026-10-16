# Checklist: silent failures (any code)

BLOCK if the diff adds:
- Empty catch / `catch (_) {}` / `.catch(() => {})` / `onError = {}` / `try? ` discarding an error that matters.
- A fallback that hides failure as success: `.catch(() => [])`, returning mock/default data when the real call fails,
  `?? []` on a failed fetch — the user sees "no data" instead of "error". Fallback to MOCK data on API failure is never silent: it must be visible.
- Errors converted to `null`/`false` with no log and no caller check.
- Lost cause: `throw new Error("failed")` without the original error / stack.
- Un-awaited promise / fire-and-forget coroutine whose failure nobody observes (unless explicitly intended and logged); `array.forEach(async …)`, which awaits nothing.
- AI/LLM reply parsing that swallows malformed JSON and returns partial data as if valid.

Flag:
- Logs without context (which id/input), wrong severity, log-and-continue where it should stop.
- Retries without limit/backoff; timeouts missing on network calls.
- UI with no error state for a call that can fail.
