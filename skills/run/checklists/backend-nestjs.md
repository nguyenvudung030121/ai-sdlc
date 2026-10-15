# Checklist: NestJS backend

BLOCK if:
- Request body/query/params not validated by a DTO with `class-validator` (or the project's equivalent) on a new/changed endpoint.
- Business logic in the controller instead of the service; Prisma called from a controller.
- A new module/provider not registered, or a circular import papered over with `forwardRef` without reason.
- Guard/role decorator missing compared with sibling routes in the same controller.
- Exceptions thrown as plain `Error` where the client needs a 4xx (`NotFoundException`, `BadRequestException`, `ForbiddenException`, `ConflictException`).

Flag:
- DTO fields optional in the DTO but required by the service (or vice versa).
- Response leaks internal fields (password hashes, encrypted keys, internal ids) — map to a response shape.
- Config read via `process.env` scattered in services instead of the config module.
- Tests: service unit tests mock Prisma consistently with the existing specs; e2e (supertest) for guard/permission behavior.
- Long-running work (AI calls, file processing) blocking a request without timeout.
