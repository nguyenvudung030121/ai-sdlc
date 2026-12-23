# Checklist: AWS (IAM, S3, SDK, queues, Lambda / ECS, Terraform / CDK / CloudFormation)

Loaded by itself when a changed file uses AWS. For an S3-compatible store (R2, Spaces, MinIO) only the S3 and SDK lines apply.

BLOCK if:
- **Keys:** a long-lived access key written in code, IaC, a task definition or CI. Workloads use a role (task role, instance profile, GitHub OIDC); an S3-compatible store reads its key from the environment.
- **IAM policy:** `*` or `service:*` actions on `Resource: "*"` for an app role; `iam:PassRole` on `Resource: "*"` (with any right to create compute it hands over every role in the account);
  a right to write policies (`iam:PutRolePolicy`, `AttachRolePolicy`, `CreatePolicyVersion`…); `ForAllValues` in an Allow without a `Null` check on the same key (a missing key matches).
- **Trust policy:** GitHub OIDC without a `token.actions.githubusercontent.com:sub` condition naming this repo and branch (any repo on GitHub could assume the role); a service principal without `aws:SourceAccount` / `aws:SourceArn` where the service supports them.
- **S3 exposure:** Block Public Access turned off, `Principal: "*"` or a `public-read` ACL when no AC says the content is public.
- **Presigned URL:** signed before checking that the caller owns the object; the key taken from client input as is; a lifetime longer than the use needs.
- **Network:** a security group open to `0.0.0.0/0` or `::/0` on anything but the public load balancer's 80/443; a database with `publicly_accessible = true`.
- **Stateful resource at risk** (RDS, DynamoDB, S3, EFS): deletion protection, `prevent_destroy` or `DeletionPolicy: Retain` removed; a renamed CDK construct / CloudFormation logical ID, or a renamed Terraform address without a `moved` block
  (each one replaces the resource, data included). Ask for the `plan` / `cdk diff` output that shows no replacement.
- **Secrets** as plain values in a task definition, Lambda environment, user data, a Terraform default or output — use Secrets Manager / SSM references.
- **Queue and event handlers** (SQS, SNS, EventBridge, streams deliver at least once): not idempotent; an SQS → Lambda batch that fails whole for one bad record (no `ReportBatchItemFailures`) or swallows the failure; no DLQ.
- **Partial failure ignored:** `DeleteObjects` (`Errors`), `SendMessageBatch` (`Failed`), `BatchWriteItem` (`UnprocessedItems`) answer 200 while some items failed.

Flag:
- SDK client created per call or in a loop (one per region + credentials, outside the Lambda handler); new code on `aws-sdk` v2 (out of support since 2025-09).
- `GetObject` whose `Body` is neither read, piped nor destroyed on every path, errors included (the socket stays open until the pool runs out).
- Only the first page read: `ListObjectsV2` stops at 1000 keys, DynamoDB `Query`/`Scan` at 1 MB — use the paginator. `Scan` on a request path.
- A plain presigned PUT does not limit the size — `createPresignedPost` with `content-length-range`, or check with `HeadObject` before using the file.
- SQS visibility timeout under 6× the function timeout; no maximum concurrency on a consumer that writes to a database; Lambda opening its own pool to RDS (small pool, RDS Proxy).
- ECS: application rights on the execution role instead of the task role; no SIGTERM handling within `stopTimeout`; no deployment circuit breaker; a mutable image tag. A rotated secret reaches only new tasks.
- Production database without backups or Multi-AZ; a log group without retention; account id or region hard-coded.
