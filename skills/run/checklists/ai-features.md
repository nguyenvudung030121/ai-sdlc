# Checklist: AI / LLM features in the product

BLOCK if:
- An AI step that is designed to return a *proposal* now persists data itself (user confirmation is the write step).
- Provider selection / fallback order / model choice changed without being asked.
- Provider API keys returned to the client, logged, or sent to a different provider.
- Model output (HTML/Markdown/JSON) used as trusted: rendered without sandbox, executed, or written to DB without validation.
- Model JSON parsed without schema validation; a malformed reply produces partial data instead of a clear error.
- Ids/references from the model accepted without checking they exist in the input (hallucinated ids) and belong to the requesting user or tenant.
- Model-produced tool arguments reach SQL, a file path, a URL fetch or a privileged API without the handler validating them again.
- The user confirms one action and a different one runs (other arguments, another record, a later model turn, a retry).
- Retrieval (RAG), memory, conversation history or a prompt cache shared across users or tenants: the filter is not in the query or the cache key.

Flag:
- Prompt built from user files without size limits (token blow-up, cost).
- No timeout / cancellation on long AI calls; no user-visible error state.
- Uploaded document content placed in the system prompt where it can override instructions (prompt injection) — keep it in a clearly delimited data section.
- Prompt injection alone is not a finding: name the deterministic check that is missing (authorization, validation, confirmation) — a prompt is not one.
- Deterministic work done by the model that code could do (parsing, diffing, counting) — prefer code, use AI for judgment.
