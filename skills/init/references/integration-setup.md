# Init step "Integration": API-level tests on a real database

For server apps (NestJS/Express/Fastify, Spring, Django …): integration specs call an entry point for real — route → guard → validation → service → DB — and
catch what faked unit tests cannot (a route without its guard, a permission read from the wrong place, a transaction that does not hold). When they are
required: `../../run/references/test-layers.md` (I1–I7). They run in G11.

## 1. Detect
- Existing setup: an e2e/integration runner config (`test/jest-e2e.json`, `jest-int.*`, `*.e2e-spec.ts`, `*.int-spec.ts`, supertest in devDependencies).
- Only the framework's sample (e.g. NestJS `app.e2e-spec.ts` calling `/` or `/health`) does **not** count as a layer: write "no integration layer" in
  `rules/<app>/testing.md` as an honest gap — never "not part of the gate" as if that were a choice.

## 2. Propose (the user decides; one AskUserQuestion)
- **Set it up now (recommended for apps with auth/permissions or multi-table writes)** — an integration DB (`sdlc testdb create <app> --int`: `<dev db>_int`,
  migrated once, then only pending migrations before each run), a runner config limited to the integration spec pattern, a shared boot helper that applies
  the same global setup as production (pipes, prefix, body parsers — extract it from `main` so both use it), an auth helper, data factories with cleanup,
  and one golden spec. Do it as the project's first task through `ai-sdlc:run` — it touches the app's code.
- **Later** — leave `APP_<id>_INT` empty; G11 stays silent; the gatekeeper names missing integration specs as follow-ups.

## 3. Config (once the setup exists)
```bash
APP_<id>_INT='npx jest --config test/jest-int.json --runInBand {tests}'   # {tests} = given specs, empty = whole suite; run in DIR
APP_<id>_INT_RE='\.int-spec\.ts$'                                          # the unit runner must not match these (G5 skips them; check its testRegex)
APP_<id>_INT_REQUIRED_RE='\.(controller|guard|decorator|pipe|interceptor|middleware|dto)\.ts$|prisma/schema\.prisma$'
APP_<id>_INT_DB=testdb                                                     # written by `sdlc testdb create <app> --int`
# APP_<id>_INT_PARSER=jest                                                 # default: TEST_PARSER
```
Add the project's own sensitive folders to `INT_REQUIRED_RE` (auth, permissions, sharing). Record the choice as a decision row (SD) in `ai-sdlc/project.md`.

## 4. Verify
`bash ai-sdlc/bin/sdlc testdb plan` lists the integration DB; `bash ai-sdlc/bin/sdlc gate --full` shows a G11 line for the app.

## 5. Python + OpenSearch (ephemeral `testcontainers`)
For Python data/search pipelines targeting OpenSearch, run real mapping, bulk/DLQ, and query integration tests in `G11` against an ephemeral container instead of mocking `OpenSearch`:
- Install `testcontainers[opensearch]` (or `testcontainers`) as a dev dependency and import from **`testcontainers.community.opensearch`** (`testcontainers.opensearch` is deprecated):
  ```python
  from testcontainers.community.opensearch import OpenSearchContainer

  with (
      OpenSearchContainer(
          image="opensearchproject/opensearch:3.1.0",
          security_enabled=False,
          initial_admin_password="Testing!#345",  # required on OpenSearch >= 2.12/3.x even with security disabled
      )
      .with_env("OPENSEARCH_JAVA_OPTS", "-Xms512m -Xmx512m")
      .with_env("search.allow_expensive_queries", "false")
  ) as container:
      client = container.get_client(timeout=30, retry_on_timeout=True)
  ```
- Isolate indices per test/branch with a unique prefix, give Docker >= 2 GB RAM, and on Linux/WSL2 ensure `vm.max_map_count >= 262144` (`sudo sysctl -w vm.max_map_count=262144`; `sdlc doctor` checks this automatically).
- Wire into `ai-sdlc/sdlc.config.sh` (keep unit tests excluding `-m integration` so `G5` stays fast):
  ```bash
  APP_py_TEST='uv run pytest -m "not integration"'
  APP_py_INT='uv run pytest -m integration {tests}'
  APP_py_INT_RE='(^|/)tests/integration/.*\.py$|\.int_test\.py$'
  APP_py_INT_REQUIRED_RE='(ingest|bulk|mapping|ecs|opensearch|search|extract|archive).*\.py$'
  ```
