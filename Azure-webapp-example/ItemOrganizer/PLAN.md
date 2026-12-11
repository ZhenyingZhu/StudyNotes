# Item Organizer - High-level plan

## Goal

Help users record what they own and where it is stored. Support manual
inventory and photo-assisted identification, require human review before AI
detections become inventory, and expose APIs for other tools.

## Architecture

- React/TypeScript frontend and ASP.NET Core API on .NET 10.
- PostgreSQL stores inventory, ownership, review drafts and operation state.
- Private Azure Blob Storage holds photos and confirmed crops; Storage Queue
  and a SQL outbox support asynchronous analysis.
- Azure OpenAI identifies items; deterministic mock AI is the local default.
- Microsoft Entra ID provides cloud authentication and per-user access.
- Production targets Azure Static Web Apps and App Service's managed runtime,
  with Bicep infrastructure and GitHub Actions delivery.

The Windows development-host approach is **under review**. The implemented
prototype uses Linux containers through Ubuntu in WSL 2. A minimal managed
WSL runtime without Ubuntu and a fully native Windows setup are alternatives,
not completed replacements. Native Ubuntu remains a supported Linux target.
Production architecture is unchanged by this development-host review.

Windows 10 is also available as a development-host option through WSL 2.
The available Windows 10 Pro host (build 19045) supports WSL 2, but its WSL
and Virtual Machine Platform features are currently disabled and no Linux
distribution is registered. Using this option requires hardware virtualization,
enabling those features, installing WSL 2 and Ubuntu, restarting as needed,
and validating the development environment; compatibility is not validation.

## Current status

The plan is accepted. Manual inventory, secure photo ingestion, asynchronous
analysis, explicit review and private crops have historical validation.
Live AI identification produces Chinese item names and descriptions, with
Chinese-output acceptance verified separately from the waived recognition
benchmark. Keyword search exists; semantic search is not implemented.

The Ubuntu-host prototype built the workspace image and passed real
pre-restore smoke checks, plus 59 mocked shell and 22 mocked Windows
regressions. Runtime testing exposed WSL idle shutdown, root-owned SDK/cache
directories and stale Linux ownership metadata on generated build outputs.
The ownership fixes allowed restore to reach private-feed authentication.

The November 29 private-feed restore was blocked by rejected Microsoft sign-in;
the original account/application/policy cause remains undiagnosed. Subsequent
restores using the environment's configured sources pass, including the
Milestone 9 dependency update. This does not establish access to every private
feed or complete the outstanding environment lifecycle acceptance.

Milestone 9 implementation is in progress: renewable PostgreSQL Entra access,
identity-based Blob/Queue clients, delegation read URLs, signed-token validation,
all frontend scopes, safe operational telemetry, dependency readiness and
per-caller limits are implemented. Dedicated Azure identity/resource, telemetry
delivery and alert acceptance remain open.

Native Windows tools are available for the application stack, but that
alternative has not been implemented or validated. It would require a
Windows-compatible PostgreSQL service or external database and Azurite
running on Windows, rather than the existing Linux service containers.

The environment changes remain a work-in-progress checkpoint, not environment
milestone completion. See the [latest environment status](docs/history/milestone-status.md#current-revision-status-november-29-2026)
for implementation evidence and remaining gates.

Detailed specifications live in `docs/design`; dated progress, revisions
and validation evidence live in `docs/history`, not in the designs.

| Milestone | Outcome | Status | Detailed plan |
|---|---|---|---|
| 0 | Product, ownership and safety decisions | Approved and complete | [Product decisions](docs/design/milestone-0-decisions.md) |
| 1 | Reproducible development environment | Windows host approach under review; full lifecycle acceptance pending | [Environment](docs/design/milestone-1-environment.md) |
| 2 | Domain model and persistence | Historically verified; reopened persistence scope | [Persistence](docs/design/milestone-2-persistence.md) |
| 3 | Read API and authorization | Implemented and verified | [Read API](docs/design/milestone-3-read-api.md) |
| 4 | Manual inventory and assignments | Complete and verified | [Inventory](docs/design/milestone-4-inventory.md) |
| 5 | Private photo ingestion and storage | Complete and verified | [Photos](docs/design/milestone-5-photos.md) |
| 6 | Deterministic asynchronous analysis | Reopened for revised structured-output/bounding-box gate | [Analysis pipeline](docs/design/milestone-6-analysis-pipeline.md) |
| 7 | Explicit review and private crops | Complete, including reopened scope; October 7 validation | [Review workflow](docs/design/milestone-7-review.md) |
| 8 | Live AI identification with Chinese item names and descriptions | Complete and verified; recognition benchmark remains waived | [Live AI](docs/design/milestone-8-live-ai.md) |
| 9 | Remaining Azure integrations and observability | In progress; local foundations verified, live Azure acceptance pending | [Azure integrations](docs/design/milestone-9-azure-integrations.md) |
| 10 | Infrastructure, CI/CD and production readiness | Planned | [Production](docs/design/milestone-10-production.md) |
| 11 | Hybrid semantic inventory search | Planned; not implemented | [Semantic search](docs/design/milestone-11-semantic-search.md) |

## Shared designs and evidence

- [WSL 2/native Ubuntu setup and native source configuration](docs/design/development-environment.md):
  proposed container-host replacement, installer responsibilities, external
  NuGet/npm configurations, credential-helper provisioning, lifecycle and
  command examples.
- [API contract](docs/design/api-contract.md): routes, representations,
  authorization, concurrency and errors.
- [Milestone status and revision records](docs/history/milestone-status.md).
- [Historical environment recipes](docs/history/environment-revisions.md).
- [Environment findings and Windows alternatives](docs/history/environment-revisions.md#november-29-2026---findings-and-windows-alternatives).
- [Historical validation records](docs/history/validation-history.md):
  evidence at the time of each run, not validation of subsequent revisions.
- [Development guide](docs/DEVELOPMENT.md): current usage and diagnostics.
  Approved designs and current implementation may differ until validated.

## Delivery sequence and quality gates

### Windows launcher usability gate

`scripts\start-environment.ps1` must be the supported Windows entry point for
building and starting the application. Users must not need to replace it with
hand-written `wsl --exec bash` commands, Linux checkout paths, or a separate
WSL terminal to make the documented startup work.

- The prerequisite installer and launcher must agree on the WSL execution
  account and Docker access policy. Do not assume the distribution's default
  user is root or already has Docker access.
- Windows entry points explicitly use the built-in WSL root account for host
  inspection, path conversion and script execution. They must not depend on a
  personal Linux account or require one to be created. Application processes
  run as the image-defined workspace development user, not a host personal user.
- Resolve required account/access setup through the explicit prerequisite
  workflow. Keep ordinary startup free of silent privilege escalation,
  automatic group membership changes, and Docker socket permission changes.
  Any supported root execution must be an explicit, documented launcher policy,
  not an ad hoc command-line workaround.
- If Docker access fails, diagnose engine availability separately from user
  permissions and direct recovery through the project scripts. Fix missing
  script capabilities rather than treating manual WSL commands as the solution.
- Validate the documented PowerShell startup after prerequisite installation,
  including a non-root default WSL user without pre-existing Docker access.
  Verify application readiness, foreground Ctrl+C cleanup, detached startup,
  and restart from a stopped distribution. Installer success alone does not
  establish that the development workflow is ready.

Select the Windows host approach and resolve approved private-feed access
before completing environment implementation and end-to-end validation.
Resolve Milestone 6's remaining gate. Milestone 8's Chinese item names and
descriptions are verified; continue with Milestones 9 and 10. Semantic search is
deferred to Milestone 11, after production readiness, and does not block
Milestones 9 or 10. Milestone 8's waived feasibility gate remains waived;
it does not waive the Chinese-output acceptance criteria.

- A milestone is complete only after its documented end-to-end exit criteria
  pass. Otherwise report code-complete, blocked or unvalidated work explicitly.
- Preserve owner/scope authorization, private storage, explicit review,
  atomic changes, safe errors, retry safety and accessibility.
- Keep credentials and sensitive photo/provider content out of source,
  ordinary logs and test artifacts.
- Update API contracts and relevant tests with behavioral changes. Keep
  deterministic local tests separate from explicitly invoked live Azure tests.
- Historical results and mocked regressions do not validate a revised runtime.
