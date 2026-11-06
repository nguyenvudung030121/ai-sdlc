# Checklist: NestJS backend

BLOCK if:
- Request body/query/params not validated by a DTO with `class-validator` (or the project's equivalent) on a new/changed endpoint.
- A request body passed straight into Prisma `data` (mass assignment: the client can set `role`, `ownerId`, …) — pick the allowed fields,
  or rely on a `ValidationPipe` with `whitelist: true` where the project uses one.
- Business logic in the controller instead of the service; Prisma called from a controller.
- A new module/provider not registered, or a circular import papered over with `forwardRef` without reason.
- Guard/role decorator missing compared with sibling routes in the same controller.
- Exceptions thrown as plain `Error` where the client needs a 4xx (`NotFoundException`, `BadRequestException`, `ForbiddenException`, `ConflictException`).
- A new or changed guard, permission decorator or route ships with unit tests only (mocked Prisma/guards) and no integration spec (supertest on the real
  module and DB) when the app has `APP_<id>_INT` — `[weak-test]`: which routes carry the guard and where it reads the project/tenant id only show over HTTP
  (checklist `integration-specs`).

Flag:
- DTO fields optional in the DTO but required by the service (or vice versa).
- Response leaks internal fields (password hashes, encrypted keys, internal ids) — map to a response shape.
- Config read via `process.env` scattered in services instead of the config module.
- Tests: service unit tests mock Prisma consistently with the existing specs; integration specs boot the app with the same setup as `main.ts` (pipes, prefix, parsers).
- The app has no integration setup yet (`APP_<id>_INT` empty) while the diff changes guards/routes: name it as a follow-up (init's integration step).
- Long-running work (AI calls, file processing) blocking a request without timeout.
- Synchronous `fs`/`crypto`/`zlib` calls in a request path (they block the event loop for every user).
