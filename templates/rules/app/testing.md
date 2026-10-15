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
- Layers covered: <unit / integration / UI / e2e — which exist and which run in the gate>
- Not testable yet: <honest gaps — never write fake tests to hide them>
