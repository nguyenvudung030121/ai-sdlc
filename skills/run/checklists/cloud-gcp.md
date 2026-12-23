# Checklist: Google Cloud (IAM, Cloud Storage, BigQuery, Pub/Sub, Cloud Run, Terraform)

Loaded by itself when a changed file uses Google Cloud. GKE manifests: `cloud-k8s`.

BLOCK if:
- **Keys:** a service account JSON key in the repo, an image or CI, or a new `google_service_account_key` — use the attached service account, Workload Identity (GKE) or Workload Identity Federation (CI).
- **IAM:** `roles/owner`, `roles/editor` or a project-wide admin role for an app's service account; `allUsers` / `allAuthenticatedUsers` on a bucket, service or topic when no AC says it is public;
  Terraform `google_project_iam_policy` or `_binding` where `_member` is meant (they remove the grants they do not list).
- **Signed URL:** signed before checking that the caller owns the object; the object name taken from client input as is; a lifetime longer than the use needs.
- **BigQuery SQL built from input:** values go through query parameters; table and column names, which cannot be parameters, through an allowlist.
- **BigQuery row errors ignored:** Python `insert_rows_json` returns the failed rows and does not raise; the Node client throws `PartialFailureError` — a catch that only logs it loses rows.
- **Pub/Sub handler** (delivers at least once): not idempotent; acks before the work is stored; no dead-letter topic, so one bad message comes back forever.
- **Stateful resource at risk** (Cloud SQL, bucket, dataset): `deletion_protection` or `prevent_destroy` removed, `force_destroy` added, a renamed Terraform address without a `moved` block. Ask for the `plan` output that shows no replacement.
- **Network:** Cloud SQL or a firewall rule open to `0.0.0.0/0`.
- **Secrets** as plain environment values, a Terraform default or output — use Secret Manager.

Flag:
- BigQuery cost: `SELECT *` (billed per column read; `LIMIT` does not lower it), no filter on the partition column, no `maximumBytesBilled` on a query whose input or table can grow. A dry run gives the bytes.
- BigQuery one row at a time: an `INSERT`/`UPDATE` in a loop — batch it, use a load job or the Storage Write API. A `MERGE` without a partition filter scans the whole target.
- Cloud Run: not listening on `0.0.0.0:$PORT`; work continued after the response (CPU is throttled with request-based billing — use Cloud Tasks or Pub/Sub); state kept on the instance;
  max instances × pool size above the database's connection limit.
- Cloud Storage: two writers on one object without `ifGenerationMatch`; a new bucket without uniform access and public access prevention.
- Client created per request instead of once per process; project id or region hard-coded.
