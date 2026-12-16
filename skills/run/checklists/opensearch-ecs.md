# Checklist: OpenSearch & Elastic ECS (schema, bulk ingestion, DLQ, query safety)

Applies to Python/service code that builds ECS documents, manages OpenSearch index templates/mappings, runs bulk ingestion, or queries OpenSearch.

BLOCK if:
- **OS-ECS-01 Invalid ECS document shape:**
  - Flat dotted keys (`{"source.ip": "1.2.3.4"}`) sent in OpenSearch JSON payloads instead of nested objects (`{"source": {"ip": "1.2.3.4"}}`).
  - Missing mandatory `@timestamp` (UTC ISO-8601) or `ecs.version` on indexed event/security documents.
  - Canonical ECS `keyword` fields mapped as `text` (narrative fields such as `message` / `error.message` are the full-text exception; dual fields use `.text` sub-fields).
- **OS-MAP-01 OpenSearch mapping incompatibility or field explosion:**
  - Elasticsearch-only `type: "flattened"` in an OpenSearch template/mapping (Elastic ECS `ecs_flat.yml` contains 40 `flattened` fields; OpenSearch rejects `flattened` — translate to **`flat_object`**; also verify `match_only_text`/`wildcard`/`constant_keyword` support for the target OpenSearch version or translate to `text`/`keyword`). Keep ranged/numeric/date/PPL-queried fields as typed ECS fields (`flat_object` treats all subfields as unanalyzed keywords and is unsupported by range/text/PPL queries), and normalize polymorphic source fields (e.g. EVTX `EventID` scalar vs XML-attribute object) to a single consistent type before indexing.
  - `dynamic: true` left open on arbitrary/untrusted log payloads instead of an ECS subset template (`scripts/generator.py --subset <file> --semconv-version <ver>`) with `dynamic: "strict"` (or `"false"`) + `flat_object` for arbitrary labels, or projected fields exceeding 80% of `index.mapping.total_fields.limit`.
- **OS-01 Single-doc loop or materialized bulk:** calling `client.index()` inside a loop, materializing `list[dict]` of all documents before bulk ingestion, or calling `streaming_bulk(...)` without consuming the returned generator (`for ok, item in streaming_bulk(...)` or `deque(..., maxlen=0)`).
- **OS-02 Unsafe bulk chunking, retry, or missing DLQ:**
  - Leaving `max_chunk_bytes` at `opensearch-py`'s `100 * 1024 * 1024` (100 MiB) default → cap at `3–15 MiB` (default `5 * 1024 * 1024`) with `http_compress=True` on `OpenSearch(...)`.
  - Leaving `streaming_bulk` `max_retries=0` (default) or `raise_on_error=True` without a **DLQ** → require `max_retries >= 3`, `initial_backoff >= 2`, `raise_on_error=False`, DLQ persistence for failed items, and the accounting invariant `indexed + dlq == total_input`.
  - Using `parallel_bulk` while assuming per-document `429` retry or passing `max_retries`/`initial_backoff` to `parallel_bulk` (`opensearchpy/helpers/actions.py`: `parallel_bulk` accepts neither parameter and has no subset-retry backoff loop).
- **OS-03 Missing transport timeout or hot-path refresh:**
  - Constructing `OpenSearch(...)` without explicit `timeout` (`30–60` s) and `retry_on_timeout=True`.
  - Passing `refresh=True` or `refresh="wait_for"` inside production bulk ingestion loops (allowed only in isolated integration tests).
- **OS-04 Unsafe deep pagination, leaked PIT, or cross-index sort crash:** using `from + size > 10_000` or `scroll` for interactive search instead of `PIT + search_after` with a deterministic tie-breaker (`event.id`), calling `client.create_pit(index=..., params={"keep_alive": "..."})` without `try ... finally: client.delete_pit(body={"pit_id": [pit_id]})` (keyword-only args in `opensearch-py`), calling `delete_all_pits()` (destroys other sessions' PIT contexts), or sorting across multi-index wildcards (`case-*`) without explicit `unmapped_type` (throws HTTP 500 `QueryShardException` when one index lacks the field).
- **OS-05 Unsanitized `query_string`:** passing raw user input into `query_string` (`CVE-2025-9624` recursion DoS) instead of `simple_query_string` or structured DSL (`term`/`match`/`bool`).
- **OS-06 Expensive query anti-patterns:** leading wildcards (`*term`), regex/script queries on unindexed fields, or aggregations on `text` fields without `.keyword`.
- **OS-07 Unsafe `_id` generation or usage:** building `_id` from raw paths/strings that can exceed OpenSearch 3.0+'s **512-byte UTF-8** Bulk API limit or collide on equal timestamps (hash a canonical natural-key tuple — e.g. artifact hash + parser + record offset/ID — into a bounded ASCII `_id` and mirror it in `event.id`), or sorting/aggregating directly on `_id`.

Flag:
- Missing deterministic `_id` (hash of source key/offset/event) on pipelines that require idempotent replay after crash or retry.
- Bulk/mapping/query code tested only with mocked `OpenSearch` clients when `APP_<id>_INT` (ephemeral `OpenSearchContainer`) is configured — add an integration test proving real mapping acceptance, DLQ routing, and query behavior (`G11`).
- Ephemeral test/staging OpenSearch clusters running without `search.allow_expensive_queries: false` (disabling it catches expensive queries early in CI).
