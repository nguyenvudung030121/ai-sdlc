---
status: empty
source: -
app: __APP__
---
# __APP__ — testing

- Runner and command: <as in `ai-sdlc/sdlc.config.sh`, plus any local prerequisite (emulator, DB, env)>
- Where tests live / naming: <pattern + one example path>
- Mocking: <what is mocked, with what; what must NOT be mocked (e.g. the DB layer)>
- Test data: <factories / fixtures / builders and where>
- Layers covered: <unit / integration / UI / e2e — which exist (a path each) and which run in the gate; a framework's sample spec is not a layer>
- Integration (server apps): <runner config, DB (`sdlc testdb create <app> --int`), boot helper shared with `main`, auth helper, factories + cleanup, golden spec — or "none yet" as a gap>
- When each layer is required: <the project's additions to `references/test-layers.md` I1–I7, e.g. its sensitive folders>
- Not testable yet: <honest gaps — never write fake tests to hide them>
