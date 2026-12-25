# Milestone 10 - Infrastructure, CI/CD, and production readiness

[High-level plan](../../PLAN.md) | [API contract](api-contract.md)

## Scope

Provision and release the approved system safely and repeatably.

## Requirements

- Bicep validation and what-if complete successfully for each environment without unintended resource changes.
- CI restores, lints, builds, tests, validates OpenAPI and Bicep, and publishes versioned artifacts.
- Workload identity federation deploys without long-lived deployment secrets.
- Database migrations run as a controlled release step and are backward-compatible with the deployment sequence.
- Release the existing keyword search; vector extensions, embeddings and
  semantic-search rollout/rollback are deferred to Milestone 11.
- The API passes staging health, contract, dependency, upload, authorization, and smoke tests before promotion.
- The frontend is deployed with environment-specific API and Entra settings and passes Playwright smoke tests.
- Rollback, failed migration, failed slot swap, dependency outage, and graceful shutdown procedures are tested and documented.
- Local database backup/restore and coordinated Azure database/storage recovery
  have documented procedures and pass isolated restore rehearsals.
- Managed-runtime configuration, Swagger exposure, backup validation, data retention, and alert thresholds are finalized.

## Deployment approach

Azure resources are provisioned with Bicep and separated by environment. The deployment includes Azure Static Web Apps Standard, Azure App Service, Azure Database for PostgreSQL Flexible Server, private Blob Storage, Azure OpenAI or a reference to an approved deployment, Application Insights, Log Analytics, Key Vault, managed identities, role assignments, health checks, CORS settings, and diagnostic settings.

The API uses managed identity for Azure resources wherever supported. Secrets, storage keys, database passwords, and AI keys must not be committed or placed directly in ordinary deployment configuration. Entra application registrations, scopes, consent, and service principals are handled through controlled Microsoft Graph automation or documented administrative steps where Bicep cannot manage them.

The release pipeline uses GitHub Actions with workload identity federation:

1. Restore, lint, build, and test the backend and frontend.
2. Validate the OpenAPI document and Bicep templates.
3. Run a Bicep what-if operation.
4. Deploy or update infrastructure.
5. Produce and apply an EF Core migration bundle as a controlled release step.
6. Deploy the API to an App Service staging slot.
7. Run readiness, API, and dependency smoke tests.
8. Swap the validated staging slot into production.
9. Deploy the frontend with environment-specific API and Entra configuration.
10. Run post-deployment Playwright smoke tests.

The production API uses App Service's managed .NET runtime. Custom API-container deployment is outside this milestone's scope and requires a separate runtime/release design. Workspace SDKs and development services are never deployed as production artifacts.

App Service uses `/api/v1/health/ready` for health checks and enables Always On. Monitoring and alerts cover HTTP failures and latency, dependency health, failed analyses, and Azure OpenAI throttling. Production Swagger access, data retention, SQL backup validation, rate limits, and upload limits are release prerequisites.

## Promotion and recovery

Apply backward-compatible migrations as a controlled release step rather
than an uncontrolled server-startup side effect. Verify staging health,
contracts, authorization, uploads and dependencies before swapping slots.
Failed validation prevents promotion.

Retain versioned artifacts and rehearse failed migration, failed slot swap,
dependency outage and graceful shutdown. Recovery procedures must distinguish
application rollback from database restoration and preserve inventory.

### Local database backup and restore

Maintain the existing `scripts/linux_containers/backup-db.ps1` / `scripts/linux_containers/backup-db.sh` and
`scripts/linux_containers/restore-db.ps1` / `scripts/linux_containers/restore-db.sh` interfaces as local Compose
PostgreSQL recovery tools. Keep their everyday commands and safety warnings in
the [README](../../README.md#back-up-and-restore-the-local-database).
They support either mock or live AI mode; they do not manage Azure backups.

Preserve these contracts:

- Backup writes a timestamped PostgreSQL custom-format archive to the
  Git-ignored `backups` directory or an explicitly selected existing directory.
  Do not overwrite existing archives or publish partial/failed dumps.
- Restore requires an explicit file and `--confirm`, validates the archive
  before mutation, and uses a single transaction with rollback on errors.
  Replace archived objects/data, not merge them; objects absent from the archive
  are not guaranteed to be removed. Ownership and grants are not restored.
- Require trusted archives and stopped application/worker writers, leaving
  PostgreSQL running. Scripts do not install dependencies or start services.
  Preserve Windows path translation and explicit WSL distribution selection.
- Protect archives as private data, including Windows ACLs for WSL-mounted
  destinations. Git-ignore and Linux file modes are not sufficient protection
  on Windows mounts. Define retention and secure disposal for retained copies.

Validate a real backup/restore round trip against disposable local resources,
including Chinese item names/descriptions, inventory relationships and review
state. Verify failed dumps leave no published backup, invalid archives do not
mutate data, and a restore-time SQL failure rolls back changes. Exercise both
the Windows wrapper and native Ubuntu entry points; mocked command tests alone
do not establish recoverability. Never run destructive rehearsal against a
developer's existing inventory.

### Azure backup and coordinated recovery

Define an owner-approved recovery point objective (RPO), recovery time objective
(RTO), backup retention, restore permissions and recovery runbook before
production promotion. Configure Azure Database for PostgreSQL backup and
point-in-time recovery for those requirements; do not treat the local dump
scripts as an Azure recovery solution.

Database archives do not include Blob photos/crops, queued messages or
environment configuration. Specify how database references and private Blob
content remain consistent across the recovery point, including interaction
with retention deletion. Define queue/outbox reconciliation so stale messages,
retries or replay cannot create duplicate inventory or bypass explicit review.
Recover configuration and identity permissions through approved deployment and
secret mechanisms, never by placing credentials in database archives.

Rehearse restoration into isolated non-production Azure resources, with
application and worker writes disabled until validation/reconciliation
finishes. Verify schema/application compatibility, tenant/owner authorization,
inventory and review state, private photo/crop access, and safe resumption of
queued analyses. Record achieved recovery point/time against the approved
objectives. Document validation, cutover, abort and cleanup steps separately
from application-artifact rollback. Retain safe evidence, not archive contents,
credentials or private photos, in validation records.

## Acceptance criteria

A staging-to-production rehearsal succeeds, all release gates pass, and an owner signs the production readiness checklist.

Backup/recovery acceptance additionally requires:

- A real isolated local dump/restore rehearsal passes through the supported
  Windows and Ubuntu interfaces, including failure/rollback checks.
- An isolated Azure recovery rehearsal meets the approved RPO/RTO and retention
  requirements, with database, Blob and queue/outbox consistency validated
  before application/worker writes resume.
- Recovery permissions, protected backup handling, runbooks and safe validation
  evidence are reviewed and signed off. Local script availability or a
  successful dump alone does not satisfy this gate.
