# Checklist: AI / LLM features in the product

BLOCK if:
- An AI step that is designed to return a *proposal* now persists data itself (user confirmation is the write step).
- Provider selection / fallback order / model choice changed without being asked.
- Provider API keys returned to the client, logged, or sent to a different provider.
- Model output (HTML/Markdown/JSON) used as trusted: rendered without sandbox, executed, or written to DB without validation.
- Model JSON parsed without schema validation; a malformed reply produces partial data instead of a clear error.
- Ids/references from the model accepted without checking they exist in the input (hallucinated ids).

Flag:
- Prompt built from user files without size limits (token blow-up, cost).
- No timeout / cancellation on long AI calls; no user-visible error state.
- Uploaded document content placed in the system prompt where it can override instructions (prompt injection) — keep it in a clearly delimited data section.
- Deterministic work done by the model that code could do (parsing, diffing, counting) — prefer code, use AI for judgment.
