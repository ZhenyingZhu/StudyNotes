# Milestone status and revision records

[High-level plan](../../PLAN.md) | [Environment revision archive](environment-revisions.md) | [Validation history](validation-history.md)

These records describe decisions and behavior at their recorded dates. The roadmap reports current status; design documents specify target behavior. Historical completion does not validate later changes.

## Milestone 0 - Product decision revisions

These decisions resolve the original open guidance so implementation can
proceed without revisiting core product and security questions. They include
the October 6 review revisions: selecting a container during upload does not
confirm unseen detections, and analysis completion creates review drafts,
not canonical inventory. Milestone 8's remaining measured live AI acceptance
requirements and go/no-go gate were waived on October 26, 2026; this does not
establish measured recognition quality or remove runtime safety requirements.

## Milestone 1 - Environment status

## Current revision status (November 29, 2026)

The Windows/Ubuntu and native-source design was approved on November 27, 2026.
It replaces the earlier manual Ubuntu-terminal workflow, separately
provisioned WSL prerequisites, and universal host-only source adapter.

Implementation resumed with explicit administrator authorization. The current
checkpoint includes four Windows entry points, opt-in WSL/Ubuntu provisioning,
native NuGet/npm configuration transfer, workspace credential-provider setup,
native package/browser installation and lifecycle regressions.

**Verified:** Ubuntu-24.04 was installed under WSL 2 with systemd. Standalone
Docker Engine, Compose and Buildx were installed; the real daemon responds.
The Windows credential-file ACL check passes after correcting PowerShell
module resolution. There are 59 passing shell regression cases on actual
Ubuntu and 22 passing Windows regression cases; Docker/Azure and WSL
provisioning respectively are mocked in those suites.

**Workspace and restore:** The image built and the tools/providers executed
as `node`. Real Compose service health and pre-restore smoke checks passed.
Corrected root-owned SDK/cache parents and repaired stale Linux metadata on
generated build outputs. Restore reached private NuGet authentication but
failed with HTTP 401; the user reported rejected Microsoft sign-in. Exact
account/application/policy cause remains undiagnosed. npm restore and
application acceptance have not passed.

**Windows host review:** Actual WSL idle shutdown stopped Docker between
commands. A smaller WSL runtime would still need userspace and lifetime
management. The proposed no-Ubuntu runtime and a native Windows alternative
are under review, not implemented replacements. See the
[findings](environment-revisions.md#november-29-2026---findings-and-windows-alternatives).

**Remaining gates:** select the Windows approach; establish approved
private-feed authorization; restore dependencies and install EF/browser
tools; run application builds/tests and browser tests; verify host access,
real startup, detach/restart and interruption cleanup. Native Ubuntu and
Windows ARM64 full acceptance for the revised workflow have not passed.

The user requested a commit/push of the current work-in-progress checkpoint
before these end-to-end gates pass, then requested this findings checkpoint
before further environment changes. This does not mark Milestone 1 complete.
Earlier validation below remains historical, not acceptance of this revision.

**Current validation status (October 3, 2026):**

- **Prerequisite revision (November 4, 2026):** Docker Engine with `dockerd`
  replaces Docker Desktop in the planned setup. The historical results below
  are retained, but do not validate this revised prerequisite workflow.
  Clean-checkout bootstrap, launcher compatibility, port access, and the
  environment smoke test must be revalidated with Docker Engine in WSL 2.

- **Confirmed revision (November 27, 2026):** The approved environment and
  historical download-source revision below also requires native Ubuntu support, external
  file-only source selection and credentials, and the unified Linux startup
  lifecycle. Implementation and 42 mocked script regressions are complete;
  both-platform end-to-end validation remains blocked as documented below.
  The historical completion below is not validation of this revision.

- The Development Container image builds successfully on Windows ARM64.
- The pinned .NET SDK, EF Core CLI, Git, Node.js, pnpm, Azure CLI, and Bicep versions were verified inside the workspace image.
- PostgreSQL starts healthy and is reachable through its Compose service name.
- Azurite starts healthy and is reachable through its Compose service name on the Blob, Queue, and Table ports.
- The complete environment smoke test passes on Windows ARM64.
- On October 3, 2026, a second Windows AMD64 machine removed ignored files,
  containers, PostgreSQL and Azurite data, and package-cache volumes before
  running the documented bootstrap from the committed clean worktree.
- The second machine rebuilt the Development Container, verified the pinned
  tools, started healthy PostgreSQL and Azurite services, reached both by
  Compose service name, passed the smoke test, restored dependencies, applied
  migrations, and started the API and frontend successfully.
- Host requests returned HTTP 200 from the frontend, API readiness endpoint,
  and authenticated API summary endpoint. Milestone 1 therefore satisfies its
  exit criteria and is complete.

## Milestone 2 - Implementation records

**Current implementation status (September 18, 2026):**

- The current domain model covers containers, photos, analyses, items, assignments, outbox messages, and idempotency records.
- The initial EF Core migration defines PostgreSQL ownership keys, foreign keys, checks, uniqueness rules, indexes, and optimistic concurrency tokens.
- Domain tests cover analysis cancellation, completion conflicts, retries, assignment transitions, and deletion conflicts.
- PostgreSQL integration tests cover migration creation, ownership enforcement, idempotency uniqueness, atomic result persistence, rollback, and stale-version rejection.
- The database command and PowerShell wrapper provide deterministic reset, migration, and representative seed data.
- **Plan revision (October 6, 2026):** analysis detection drafts are now
  persisted separately, existing unreviewed AI items are migrated back to
  pending review, and confirmation transaction tests pass. This milestone
  remains reopened for reviewed bounding-box and private crop metadata,
  constraints, lineage, and cleanup persistence.

## Milestone 4 - Implementation records

**Current implementation status (September 25, 2026):**

- Container, manual-item, and assignment mutation routes enforce ownership,
  delegated write scope, optimistic concurrency, validation, and conflict
  responses.
- Manual items now have explicit persistence support without fabricated photo,
  analysis, or confidence values.
- The React and TypeScript frontend covers container and item creation,
  editing, deletion, inventory search, assignment, unassignment, and conflict
  feedback.
- Domain and API contract tests pass, and PostgreSQL integration tests passed
  during the September 23 validation. Frontend component tests cover container
  creation, inventory search, item editing, assignment, container inventory
  views, conflict feedback, and stale-record feedback.
- This historical validation used environment-specific frontend registry
  settings. The November 27 revision replaces source-selection environment
  variables with externally supplied source files; it does not change the
  package-access restrictions of any development environment.
- Validation on September 27, 2026 passed 9 domain tests, 7 PostgreSQL/Azurite
  integration tests, 26 API tests, 6 frontend component tests, the frontend
  type-check and production build, and the environment smoke test.

## Milestone 5 - Implementation records

**Current implementation status (September 25, 2026):**

- Multipart photo uploads validate the declared and decoded JPEG, PNG, or WebP
  format, the 10 MiB limit, 512-8000 pixel dimensions, malformed content, and
  multi-frame images before persistence.
- Uploads use server-generated blob names, private Blob Storage, per-owner
  quotas, and optional owner-scoped `Idempotency-Key` replay without persisting
  partial metadata after storage failure.
- Authorized content requests return short-lived read-only SAS URLs. Photo
  deletion blocks active analyses and referenced items, records pending
  deletion before touching storage, and safely retries failed or repeated
  deletion attempts.
- A background retention worker processes expired and pending deletions at a
  configurable interval of no more than 15 minutes.
- API and security tests pass against an in-memory storage test double. A
  dedicated integration test verifies private upload, SAS download, and
  idempotent deletion against Azurite.
- Validation on September 27, 2026 passed the complete backend,
  PostgreSQL/Azurite, frontend component, type-check, build, and environment
  smoke-test gates.

## Milestone 6 - Implementation records

**Current implementation status (September 28, 2026):**

- Analysis creation requires `ItemOrganizer.Analyze`, supports owner-scoped
  idempotency, and atomically persists the queued analysis and SQL outbox
  record before returning `202 Accepted`, `Location`, and `ETag`.
- A hosted dispatcher forwards analysis IDs to Azure Storage Queue. The worker
  processes deterministic structured results, validates schema and version
  metadata, persists items atomically, and handles cancellation before commit.
- Temporary failures use exponential retry through the sixth delivery attempt;
  permanent or exhausted failures use safe error details and dead-letter
  handling. Duplicate delivery does not recreate completed items.
- End-to-end validation on September 29, 2026 passed against the Docker Compose
  PostgreSQL and Azurite services. A real HTTP photo upload created a queued
  analysis and SQL outbox entry; the hosted dispatcher delivered it through
  Azure Storage Queue; the worker completed one delivery and atomically
  persisted two detected items with `suggested` and `unassigned` states.
- The analysis polling resource reached `completed`, PostgreSQL recorded the
  outbox as `dispatched`, the main queue drained, no dead-letter message was
  created, and all 8 PostgreSQL/Azurite integration tests passed. Milestone 6
  therefore satisfies its exit criteria and is complete.
- **Plan revision (October 6, 2026):** the pipeline now persists review drafts
  without creating inventory. This milestone remains reopened until the
  structured-output contract, deterministic fixtures, and validation cover
  optional normalized bounding boxes.

## Milestone 7 - Review validation

**Status: Complete, including the reopened scope; exit criteria passed on
October 7, 2026.**

**Implementation and validation history (October 1-7, 2026):**

- The web application uploads or captures JPEG, PNG, and WebP files, previews
  the selected source photo, starts standard or container-targeted analyses,
  polls queued and running work, displays failures and warnings, and permits
  cancellation.
- Completed analyses display detected names, categories, quantities,
  confidence, assignment status, and container suggestions. Users can accept
  or reject a suggestion or explicitly select a different container.
- `POST /api/v1/containers/{containerId}/photo-analyses` reuses the secure
  upload pipeline, validates owner-visible containers before storage, supports
  idempotent replay, creates the queued analysis and outbox record, and marks
  all completed detections as confirmed convenience-workflow assignments.
- API tests cover successful creation, invalid containers, duplicate
  submission, storage failure without analysis creation, and atomic confirmed
  result persistence. Frontend component tests cover standard upload,
  convenience upload, cancellation, and explicit suggestion acceptance and
  rejection.
- Live validation against PostgreSQL and Azurite completed a real convenience
  upload through the SQL outbox and queue worker, then returned two items
  confirmed in the selected container.
- Playwright Chromium validation resets the deterministic database, starts the
  development-authenticated API and Vite frontend, generates and uploads a
  valid 512-pixel PNG, polls through queue-worker completion, accepts an AI
  suggestion, explicitly assigns an unassigned item, refreshes the inventory,
  and verifies the container-targeted convenience workflow confirms every
  detected item.
- On October 1, 2026, both Playwright workflows, all 41 API tests, all 8
  PostgreSQL/Azurite integration tests, all 9 domain tests, all 11 frontend
  component tests, and the frontend production build passed. Milestone 7
  therefore satisfies its exit criteria and is complete.
- **Plan revision (October 6, 2026):** pending detections are now editable and
  only accepted detections are promoted to inventory through explicit
  confirmation.
- **Plan revision (October 6, 2026):** editable bounding-box review and
  confirmed derivative-crop storage were added to the milestone.
- **Completion validation (October 7, 2026):** the review UI overlays
  predicted boxes and permits numeric move, resize, creation, and removal;
  confirmation persists reviewed geometry and creates private PNG crops only
  for accepted detections. Crop upload or database failure creates no
  inventory, item deletion schedules crop cleanup, authorized inventory
  thumbnails load through the API, and manual items remain photo-free.
  All 10 domain tests, 48 API tests, 8 PostgreSQL/Azurite integration tests,
  13 frontend component tests, the frontend production build, and both
  Playwright Chromium workflows passed in the Docker Development Container.
  Milestone 7 therefore satisfies its reopened exit criteria and is complete.

## Milestone 8 - Feasibility waiver and live provider records

### December 8, 2026 - Chinese-output completion

**Status:** Milestone 8's live-provider and Chinese-output acceptance criteria
passed in the existing Docker workspace. The recognition/localization benchmark
remains waived, not measured or validated. This does not complete the reopened
environment or other milestone gates.

- The live provider requests Chinese names and non-empty Chinese descriptions,
  retains useful brand/model identifiers, and rejects missing, blank,
  overlong or Han-character-free item text with safe invalid-output failure.
  The prompt version is `2026-12-08.zh-1`.
- Generated Chinese text survives draft persistence, review and confirmation.
  Original predictions remain immutable; manual entry, user corrections and
  deterministic mock output remain unrestricted by language. No existing
  inventory is automatically translated.
- Backend validation passed: 10 domain tests, 71 API tests and 9
  PostgreSQL/Azurite integration tests. The paid live test was skipped in the
  default run and then explicitly invoked against an existing
  `gpt-5.4-mini` deployment using the workspace Azure identity; it passed.
  The synthetic English-labeled box produced Chinese item text and retained
  a visible brand/model identifier. Initial fixture validation exposed
  unresolved Skia font-family lookup; direct font-file loading fixed the
  fixture before the passing live run.
- The 14 inventory frontend tests, including Chinese review/confirmation,
  and the TypeScript/Vite production build passed. Existing dependency
  vulnerability warnings remain outside this milestone's changes.
- Validation reused existing restored dependencies; no successful fresh
  private-feed restore or complete environment lifecycle acceptance is implied.

**Status (October 26, 2026):** The remaining feasibility work is **not needed**
by user direction. The gate is waived, not passed or validated, and no longer
blocks Milestone 8A, Milestone 9, or production-infrastructure work.

**Exit criteria:** No additional feasibility exit gate is required. Record this
milestone as waived rather than complete through measured validation.

**Current implementation status (October 1, 2026):**

- The API includes a configurable Azure OpenAI Responses provider using strict
  structured output, private blob download, managed identity or an explicitly
  supplied development API key, and safe transient, rejected, and malformed
  output classifications.
- A development `gpt-5.4-mini` deployment was provisioned with GlobalStandard
  capacity and passed an Entra-authenticated Responses API test using real
  image input and strict JSON-schema output.
- The default remains the deterministic provider so ordinary local and CI
  suites do not consume Azure resources.
- The representative dataset, acceptance thresholds, live measurements, and
  stakeholder go/no-go decision were not completed. These remaining requirements
  were subsequently marked not needed on October 26, 2026.

## Milestone 8A - Planning record

**Status:** Planned on October 25, 2026; no embedding deployment, vector
extension, indexing pipeline, or semantic search endpoint is implemented.

**December 8, 2026 revision:** Renumbered to Milestone 11 and deferred until
after Milestones 9 and 10. Its infrastructure and release requirements move
with it; it does not block their completion.

## Milestone 9 - Azure integration implementation

### December 10, 2026 - Local foundations

**Status:** In progress, not complete. Local implementation and regression
checks passed; a dedicated Azure deployment/identity setup and live
integration/observability acceptance have not been performed.

- Added explicit token-credential Blob and Queue endpoints, optional
  user-assigned managed identity selection and renewable PostgreSQL Entra
  passwords with verified TLS. Cloud reads issue short-lived read-only
  user-delegation SAS URLs. Cloud containers and both queues must be
  provisioned separately; local Azurite behavior remains supported.
- Entra bearer validation uses tenant-specific v2.0 metadata, unmapped
  delegated identity/scope claims and signature/audience/lifetime checks.
  The SPA requests all three scopes, handles consent-required acquisition
  and reports sign-in failures safely. Mock authentication remains
  Development-only.
- Added opt-in Application Insights export of fixed-name dependency/database
  timing and status, route-template request telemetry, authorization/throttle
  signals and worker analysis outcomes. Raw URLs, bodies, SQL, SAS and
  exception/provider payloads are excluded. Application failure logging is
  sanitized and correlation headers now survive exception-handler response
  clearing.
- Readiness probes PostgreSQL, Blob, Queue and, in live vision mode,
  authenticated model-service reachability within a five-second budget.
  Inference deployment validity remains a separate explicit live check.
  Liveness stays dependency-free. Both upload routes share per-owner upload
  rate limits; ordinary and anonymous request limits, `Retry-After`, and
  HTTP/multipart size bounds are enforced.
- Added an opt-in deployed-API Entra scope/owner test with a unique container
  fixture and cleanup. It requires explicitly supplied scope-isolated tokens
  and does not run in ordinary tests.

**Validation:** Configured-source NuGet restore succeeded. The solution build
passed with zero warnings/errors; 10 domain, 98 API and 9 PostgreSQL/Azurite
tests passed, including signed local JWT allow/deny, simulated delegation-key
access, renewable password scope, safe telemetry, throttling and dependency
failure behavior. Both live Azure suites were skipped intentionally. All
21 frontend tests, TypeScript/Vite build, C# formatting/analyzers and three
Chromium workflows passed. Browser validation used a dedicated temporary
database, Blob container and queues; test resources were removed. The browser
geometry assertion was corrected to find the accepted detection rather than
assume randomized detection IDs sort the cable first. The backend dependency
audit reported no known vulnerabilities.

**Remaining acceptance:** Approve a dedicated non-production Azure target;
configure Entra registrations/consent and runtime/database identities/RBAC;
validate real tokens, PostgreSQL access and renewal, private photos/crops,
both queues and live vision; verify workspace-backed telemetry delivery and
privacy, outages, retention and limits; approve/configure alert thresholds,
action groups and retention, then demonstrate alert firing and recovery.
No Azure resources, permissions or alert rules were provisioned in this step.
