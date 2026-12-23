# Checklist: Kubernetes manifests (GKE, EKS, any cluster)

Loaded by itself when a changed YAML file is a Kubernetes manifest.

BLOCK if:
- A `kind: Secret` with real values is committed (base64 is not encryption) — use the cloud's secret manager, External Secrets or Sealed Secrets. A real value already committed must be rotated.
- `privileged: true`, `hostPath`, `hostNetwork` or the container runtime socket in an app's pod; `cluster-admin` or `*` rules bound to an app's service account.
- An internal service exposed: `type: LoadBalancer` / `NodePort`, or a new Ingress / Gateway route, when no AC says it is public.
- An immutable field changed (`spec.selector` of a Deployment, `volumeClaimTemplates`): the apply fails, or someone deletes and recreates the resource. A PVC or namespace removed: its data goes with it.
- A Deployment that serves traffic without a `readinessProbe`; a `livenessProbe` that checks the database or another service (one outage restarts every pod).
- `replicas` raised above 1 for an app that runs in-process cron jobs or keeps sessions, locks or sockets in memory (jobs run twice, state splits).

Flag:
- No memory request and limit, no CPU request; a slow-starting app without a `startupProbe`.
- `:latest` or another reused image tag (no rollback, pods of one Deployment can differ).
- Runs as root: `runAsNonRoot`, `allowPrivilegeEscalation: false`, `seccompProfile: RuntimeDefault`. The namespace's `default` service account.
- The app does not finish its requests on SIGTERM within `terminationGracePeriodSeconds`.
- More than one replica without a PodDisruptionBudget and topology spread; an HPA together with a fixed `replicas`.
- A ConfigMap / Secret read through env or `subPath` is not reloaded: the change needs a rollout.
- A CronJob without `concurrencyPolicy` and `backoffLimit`.
- A value changed in one environment's manifest and not in the others: intended?
