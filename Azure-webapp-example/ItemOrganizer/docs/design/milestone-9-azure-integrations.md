# Milestone 9 - Entra ID, remaining live Azure integrations, and observability

[High-level plan](../../PLAN.md) | [API contract](api-contract.md)

## Scope

Integrate Entra authentication, managed Azure resource access and
privacy-preserving telemetry. Vision provider configuration comes from
Milestone 8; embedding integration is deferred to Milestone 11.

## Requirements

- Entra ID tokens with each approved scope produce the documented allow/deny behavior.
- The deployed API accesses Azure Database for PostgreSQL Flexible Server, private Blob Storage, and the configured Azure OpenAI vision deployment through managed identity or the approved secret mechanism; no credentials are present in source or ordinary configuration. Embedding deployment access is added in Milestone 11.
- Live integration tests are explicitly invoked, isolated from the default local test run, and clean up their test data.
- Application Insights and Log Analytics capture correlation IDs, dependency failures, analysis failures, throttling, latency, and authorization failures without recording photo content or secrets.
- Readiness and liveness checks, alerts, retention settings, rate limits, and upload limits are verified in a non-production environment.

## Identity and dependency access

The frontend obtains delegated access tokens through its configured Entra
application. The API validates issuer/approved tenant and required read,
write and analyze scopes, then enforces tenant and owner resource boundaries.
Combined upload/analysis operations require both write and analyze scope.

Use a tenant-specific HTTPS v2.0 authority, the API's configured audience,
issuer/signature/lifetime validation and unmapped `tid`, `oid` and `scp` claims.
Reject missing/empty owner claims and tokens from other tenants. Do not treat
application roles as delegated scopes. The SPA requests read, write and analyze
scopes together and handles interactive consent only when silent acquisition
reports interaction required.

Use managed identity for supported database, storage and Azure OpenAI access.
Grant resource-specific permissions rather than embedding keys in ordinary
configuration. Approved secret mechanisms handle any dependency that cannot
use managed identity; identifiers and non-secret deployment settings remain
environment-specific configuration.

### Resource configuration

- `Database:UseManagedIdentity` enables a periodically refreshed Entra password
  for `https://ossrdbms-aad.database.windows.net/.default`. The database connection
  identifies the Entra database principal and requires `SSL Mode=VerifyFull`;
  passwords/passfiles are invalid in this mode. Refresh successful credentials
  every five minutes and retry failed refreshes after ten seconds. Ordinary
  password/approved-secret connections remain available when this mode is off.
- `PhotoStorage:ServiceUri` and `Analysis:QueueServiceUri` select credential-based
  HTTPS service roots, taking precedence over the local/shared-key connection.
  Configure both for cloud operation. These clients must not fall back to
  shared keys after an identity failure. `AzureResources:ManagedIdentityClientId`
  optionally selects a user-assigned identity for `DefaultAzureCredential`.
- Managed Blob reads use read-only, HTTPS user-delegation SAS URLs with the
  existing one-to-fifteen-minute lifetime. Cloud containers and both queues
  must already exist; runtime requests do not create them. Local shared-key
  development retains lazy container/queue creation.
- Grant Blob Data Contributor at the photo container and Blob Delegator at
  the account, Queue Data Contributor on both queues, OpenAI User at the AI
  resource, and the required PostgreSQL DML grants to the runtime principal.
  Schema migrations use a separately authorized deployment principal; do not
  grant runtime identity schema-administration privileges.

## Operational signals

Liveness checks the API process; readiness checks required dependency access.
Application Insights/Log Analytics correlate requests and operations through
safe IDs and capture dependency failures, latency, authorization failures,
analysis failures and throttling. They do not capture raw photos, queries,
provider payloads, tokens or secrets.

Application Insights export is opt-in through `Telemetry:Enabled` and
`APPLICATIONINSIGHTS_CONNECTION_STRING`. Export an application-owned allowlist,
not automatic HTTP/SQL/exception/log collection: route templates, method,
status/result codes, duration, trace/correlation IDs, analysis IDs and worker
disposition. Blob/Queue/AI operations and database commands use fixed names,
never blob paths, SQL text, query strings, user identities or request bodies.
Flush telemetry at graceful shutdown. Suppress ordinary framework HTTP/SQL/SAS
logging and log only safe exception types/IDs from application failure paths.

Readiness has a bounded five-second dependency budget and checks PostgreSQL,
Blob access and both cloud queues. In live vision mode it also checks
authenticated OpenAI model-service reachability without a paid inference call;
deployment inference validity requires the separate live test. Liveness does
not probe dependencies. Health responses must not be cached.

Configure alerts and limits for HTTP failures, dependency outages, provider
throttling, failed analyses and request/upload load. Retention processing
remains idempotent and observable without preserving deleted content.

Default per-process fixed-window limits are 120 ordinary requests and ten
uploads per minute per tenant/owner; both photo-upload routes share the upload
bucket. Anonymous requests are partitioned by peer IP. No requests are queued.
Return problem details, correlation ID and `Retry-After` on rejection. Health
probes are exempt. Keep the 10 MiB photo and 11 MiB HTTP/multipart bounds.
For multiple replicas, use approved edge/distributed limits as well; do not
claim the in-process limiter is an aggregate account quota or trust arbitrary
forwarded IP headers.

## Live test isolation

Invoke live tests explicitly against a dedicated non-production environment.
Use authorized users/resources, approved synthetic fixtures and bounded test
data cleanup. Verify allowed/denied scopes and owners, managed-resource access,
dependency failure reporting, telemetry privacy and alert behavior separately
from deterministic local tests.

The opt-in deployed-API suite requires separate read-only, write-only,
analyze-only and full-scope delegated tokens plus another owner's read token.
It checks real Entra allow/deny and owner boundaries and deletes its unique
container fixture in `finally`. Default tests use locally signed JWTs and
simulated delegation-key responses; they do not prove cloud RBAC or consent.
Retain only safe outcomes and identifiers, never tokens or raw responses.

## Acceptance criteria

The live integration and observability checklist passes in a dedicated Azure development environment with evidence retained for review.

Verify token consent/issuer/audience/scope/owner denial; runtime identity access
to PostgreSQL, private photos/crops, both queues and vision; expired-token
renewal and dependency outages; trace-linked safe telemetry delivery to the
workspace-backed Application Insights resource; rate/upload limits; retention
and retry behavior; and alert firing/recovery. Require approved numeric alert
thresholds, action groups and retention settings before live acceptance.
Milestone 10 owns repeatable infrastructure provisioning, not a waiver of these
Milestone 9 checks.
