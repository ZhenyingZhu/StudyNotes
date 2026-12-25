# Development guide

For the product overview, see [README](../README.md). The high-level roadmap
and milestone design links are in [PLAN.md](../PLAN.md). Technical
specifications are in `docs/design`; dated progress and validation records
are in `docs/history`.

This guide describes the PowerShell 7 on Windows and native Ubuntu interfaces.
See the [environment design](design/development-environment.md) for contracts
and [PLAN.md](../PLAN.md) for implementation and validation status.

## Contents

- [Environment setup](#before-you-start)
- [Startup details](#start-the-application)
- [Troubleshooting](#troubleshooting-identify-the-failing-step-first)
- [Everyday development](#everyday-development)
- [Configuration](#configuration)
- [Photo-analysis API](#photo-analysis-api)
- [Repository map](#repository-map)

## Before you start

### Native Windows prerequisites

Use a normal PowerShell 7 session on x64 or ARM64 Windows with Git and a
stable .NET 10 SDK. Configure the external NuGet and npm files in
`sources.conf` as described [below](#choose-the-package-sources-for-your-environment).
The npm feed must already allow downloading pnpm. The npm credential helper
uses the separate bootstrap registry, not the application feed.

```powershell
pwsh -NoProfile -File .\scripts\windows_native\install-prerequisites.ps1 --install
. .\scripts\windows_native\use-tools.ps1
```

The installer reads the project manifest by default (`--sources` overrides
it). It stages verified Windows Node.js ZIPs from `NODE_WINDOWS_BASE_URI`,
bundled npm, pnpm and both Azure Artifacts credential helpers under `.tools`.
Reruns reuse the matching toolchain. If damaged, remove only its versioned
directory and rerun. `use-tools.ps1` activates the tools and project caches
only in the current shell; close the shell to discard those settings.
Use the selected external `NuGet.Config` and `.npmrc` explicitly for restores.
Install Azure CLI separately for Azure access. This setup does not sign in,
provision Azure resources, change Windows features or launch the application.

### Linux containers

The remaining Windows commands document the existing Ubuntu/WSL prototype.
See [PLAN.md](../PLAN.md) and the
[environment design](design/development-environment.md).

Use PowerShell 7 or later (`pwsh`) on Windows, or native Ubuntu, with Git.
Install PowerShell 7 separately before running these scripts; Windows
PowerShell 5.1 (`powershell.exe`) is not supported.
Docker runs on native Ubuntu
or Ubuntu inside WSL 2 with systemd. VS Code and Dev Containers are optional;
on Windows, the launchers invoke WSL without a separate Ubuntu terminal.
The workspace and PostgreSQL images remain Debian-based. Application SDKs and
tools run in the workspace, not on the host.

Normal startup never installs software, uses sudo, or grants Docker permissions.
For explicitly authorized machine provisioning only:

PowerShell 7 on Windows, elevated:

```powershell
pwsh -NoProfile -File .\scripts\linux_containers\install-prerequisites.ps1 --install --sources .\sources.conf
```

Native Ubuntu:

```bash
sudo bash scripts/linux_containers/install-prerequisites.sh --install --sources ./sources.conf
```

The installer targets Ubuntu, requires systemd, uses only the configured signed
repositories, and refuses conflicting packages instead of uninstalling them.
It installs/starts Docker Engine, CLI, containerd, Compose and Buildx, then
prepares the workspace with npm, .NET SDK and both Azure Artifacts credential
providers. Windows additionally provisions missing WSL/Ubuntu and protects the
referenced Windows NuGet/npm files with user/SYSTEM/Administrators ACLs.
It does not install Docker Desktop, Git, editors or host application SDKs,
or add users to the docker group. Windows entry points use root inside Ubuntu
and do not require a personal Linux account; Windows restarts are always manual.
Future Docker upgrades also need approved
source configuration; this installer does not persist its temporary apt lists.

Docker daemon access is root-equivalent on the Linux host, not limited to this
project's bind mount. Native Ubuntu users need administrator-approved access;
Windows entry points explicitly use root inside WSL. Do not make the
socket world-writable or expose an unauthenticated daemon TCP endpoint.
Published development ports retain their existing all-interface bindings;
firewall/network policy determines access. No project image is published.

### Choose the package sources for your environment

The checked-in [sources.conf](../sources.conf) is the actual source manifest.
Native configuration examples live in
[source-examples](source-examples/README.md), not in a second manifest.

Copy missing NuGet/npm example files outside the checkout, configure your approved
feeds and set their absolute paths in `sources.conf`. The checked-in Windows
paths point to `D:\ItemOrganizerConfig`; Ubuntu developers supply absolute
Linux paths. Do not overwrite native files you have already edited.
Only `NUGET_CONFIG` and `NPM_CONFIG` reference source configuration files.
Configure all other source values directly in the manifest.

The manifest uses unquoted `KEY=value` data. Native configuration paths,
registry hosts and explicit installer/archive URIs are different input types;
there is no universal hostname-to-endpoint mapper. Examples contain public
sources only and are not runtime defaults or fallbacks.

| Input | Manifest keys |
|---|---|
| NuGet packages and EF tool | `NUGET_CONFIG` |
| npm/pnpm packages | `NPM_CONFIG` |
| Ubuntu host apt | `UBUNTU_APT_ARCHIVE_URI`, `UBUNTU_APT_SECURITY_URI`, `UBUNTU_APT_PORTS_URI` |
| Debian workspace apt | `WORKSPACE_APT_URI`, `WORKSPACE_APT_SECURITY_URI` |
| Docker/Azure CLI apt and signing keys | `DOCKER_APT_URI`, `AZURE_CLI_APT_URI`, `DOCKER_SIGNING_KEY_URI`, `AZURE_CLI_SIGNING_KEY_URI` |
| Image registries | `WORKSPACE_REGISTRY`, `POSTGRES_REGISTRY`, `AZURITE_REGISTRY` |
| Windows/Ubuntu setup | `WSL_RELEASE_BASE_URI`, `UBUNTU_WSL_BASE_URI` (amd64 releases), `UBUNTU_WSL_ARM64_BASE_URI` (arm64 releases) |
| .NET installer | `DOTNET_INSTALL_SCRIPT_URI`, `DOTNET_INSTALL_FEED_URI` |
| Bicep/browser | `BICEP_RELEASE_BASE_URI`, `PLAYWRIGHT_DOWNLOAD_HOST` |
| Credential-provider bootstrap | `NUGET_CREDENTIAL_PROVIDER_BASE_URI`, `NPM_CREDENTIAL_PROVIDER_REGISTRY_URI` |

NuGet/npm read the external native files. The installer/build generates native
apt configuration from the manifest's explicit URIs, using suites, components,
architectures and signing-key paths appropriate to the host or pinned image.
Only configured repositories are enabled for project installation; inherited
apt feeds are not fallbacks. apt handles metadata, dependencies and downloads.
Artifact versions stay pinned in the repository; feed changes must
not silently change versions. Missing inputs and source/authentication failure
are errors, not a reason to use an unconfigured source.

Keep actual native files, private endpoints and credentials outside Git.
Protect credential-bearing files and transfer them using file-based build/
container secrets rather than image layers, build arguments or `.env`.
Native feed metadata/redirects still require approved proxy and network policy.

### Credential files and certificate trust

NuGet uses the workspace credential provider and the native `NuGet.Config`.
npm/pnpm uses `@microsoft/artifacts-npm-credprovider`, invoked before package
installation with the selected `.npmrc`. Both providers are installed inside
workspace, not on Windows or the WSL host.

Use `--authenticate` for first sign-in or expired-token refresh. Ordinary
startup validates npm credentials without initiating sign-in. Native
configuration files may also contain feed credentials; keep them external
and protected. `--credentials` is obsolete and rejected.
Linux files require `chmod 600`. Startup checks Windows-mounted files for
existence and readability, not Windows ACL restrictions; protect any stored
credentials using permissions appropriate to your environment.

| Authentication need | Optional external file/directory |
|---|---|
| Archive/signing-key downloads via curl | `--download-auth /external/download.netrc` in curl netrc format |
| Authenticated apt repositories | `--apt-auth /external/apt-auth.conf` in apt auth.conf format |
| Authenticated image registries | `--docker-config /external/docker-client`, containing a protected `config.json` understood by Docker |
| Container certificate trust | `--custom-ca /external/approved-ca.crt`, a PEM CA supplied during image build |

Pass paths, never tokens as command arguments. Credential files must be outside
the Git checkout and inaccessible to group/others. Registry authentication is
separate from package authentication. Keep TLS verification enabled; a PAT does
not fix certificate trust. The Docker daemon's image-pull trust and Ubuntu's
installation trust remain administrator-managed.
Without `--docker-config`, startup uses an empty temporary Docker client
directory, not inherited registry credentials. Authenticated registries require
the explicit protected external `config.json` with file-based `auths`; Docker
credential-helper programs are not part of this workflow.

Startup transfers the original native files to private temporary workspace
paths without reconstructing feed URLs or authentication fields. NuGet
restores and EF-tool installation use the same config. npm authentication
and pnpm use the selected temporary user config; conflicting `web/.npmrc`
files are rejected instead of overriding the selected feed. The external
originals are not overwritten. Credential-provider caches are private to the
workspace user, and unprotected MSAL disk caching is disabled.
The npm Azure Artifacts provider runs only when npm's effective default or
scoped registry configuration includes an Azure Artifacts feed. Other registries
use their native npm credentials directly; public npm does not require Azure
sign-in. pnpm receives strict TLS verification through its npm configuration
environment, not an unsupported install-command flag.
Transferred credential inputs are deleted before server launch. Installation
lifecycle scripts are disabled during pnpm restore to avoid dependency-owned
downloads outside configured feeds.

Azure CLI device-code sign-in is different: live mode signs in **inside
workspace** when needed. Azure login may survive stop/start or pause/unpause of
the same container, subject to expiry/revocation. It is never baked into an
image and is lost when the container is removed/recreated. No Azure-auth volume
is added. Azure resource login does not authenticate package feeds.

## Start the application

Windows PowerShell entry points explicitly run their Linux host scripts as root
inside the selected Ubuntu WSL distribution. They do not change its default user,
Docker group membership, or socket permissions. This grants the host launcher
full Ubuntu privileges; application processes still run as the workspace
container's development user. No separate WSL terminal or user Docker setup is
required for these Windows entry points.

Run commands in the Item Organizer directory from PowerShell 7 on Windows or
native Ubuntu, not a Windows Docker Desktop context.

### Start with mock photo analysis

```powershell
.\scripts\linux_containers\start-environment.ps1 --sources .\sources.conf --mode mock
```

Or from native Ubuntu:

```bash
bash scripts/linux_containers/start-environment.sh --sources ./sources.conf --mode mock
```

Missing `.env` and `web/.env.local` are copied from examples without overwriting
existing files. Startup checks Docker/plugins, prepares images, starts healthy
dependencies, runs smoke checks, restores both package sets, applies migrations,
and launches API/frontend. Explicit mock mode overrides a previously selected
live provider. It does not make paid AI calls.

Open **http://localhost:5173**. Both modes run in the foreground by default.
Ctrl+C stops the managed API/frontend, not PostgreSQL/Azurite. `--detach` exits
after readiness while leaving the servers running. To stop project containers
while preserving data, use the shutdown entry point:

```powershell
.\scripts\linux_containers\stop-environment.ps1
```

Default stop requires elevated PowerShell 7. After containers stop, the
Windows script runs `wsl --shutdown` and, only on success, sets the current
boot entry's `hypervisorlaunchtype` to `off`. Restart manually to apply.
This prevents Hyper-V and WSL 2 from running and can disable virtualization-based
security. Before using WSL 2 again, run
`bcdedit.exe /set '{current}' hypervisorlaunchtype auto` as administrator
and restart Windows. No Windows features or distributions are removed.

Use `--keep-hyperv` to skip the boot change without requiring elevation.
WSL shutdown still applies:
This stops all WSL distributions and their processes, including unrelated
workloads. `--distribution NAME` selects where project containers are stopped,
not the shutdown scope. WSL shutdown is never attempted if stopping the containers fails.
Use `--keep-wsl` to stop only project containers without explicitly terminating
WSL or Docker or changing boot settings. The previous `--stop-wsl` option remains accepted for compatibility.
No source manifest, package restore, image build or account setup is needed.

On native Ubuntu, use `bash scripts/linux_containers/stop-environment.sh`. Both shutdown entry
points resolve the project directory themselves and accept `--help`.

On Windows, detached startup also creates a hidden WSL client waiting for the
workspace container to stop. This prevents WSL idle shutdown from killing the
application after the launcher exits. It exits when the workspace container
stops; it does not restart containers or prevent explicit WSL shutdown.
Keepalive launch failures are reported by the PowerShell launcher.

| Option | Effect |
|---|---|
| `--no-build` | Reuse an existing local workspace image; package restore still runs. |
| `--detach` | Leave servers running after startup exits. |
| `--validate-only` | Check existing workspace/tool/dependency and optional live prerequisites; no build, package restore, migration, server launch or Azure login. Configured missing dependency images may still be pulled and containers started. |
| `--skip-application-start` | Build/prepare/check the container environment without application restore/migration/startup. |
| `--prepare-browser` | Let the locked Playwright package install Chromium from `PLAYWRIGHT_DOWNLOAD_HOST`. |
| `--authenticate` | Allow workspace NuGet/npm provider sign-in and credential refresh before package restore. |
| `--ai-config` | Read live Azure AI settings from an explicitly selected `KEY=value` file; CLI live settings override it. |
| `--custom-ca` | Add an approved container CA during build; incompatible with `--no-build`. |

Logs are inside workspace at `/tmp/itemorganizer/api.log` and `frontend.log`.
Readiness failures include recent log output. An existing foreground launcher
owns the server lifecycle; concurrent startup fails. Stop containers before
switching mock/live configuration. A stopped existing container normally retains
its writable filesystem; Compose recreation does not.

### Start with real photo identification

Copy [ai.conf.example](../ai.conf.example) to an environment-specific `ai.conf`
and set `ENDPOINT`, `DEPLOYMENT_NAME`, `RESOURCE_NAME` and `RESOURCE_GROUP`.
`TENANT_ID` is optional and may be omitted. This file contains resource settings,
not credentials or package/download sources; keep those in their existing
authentication mechanisms and `sources.conf`, respectively.

```powershell
.\scripts\linux_containers\start-environment.ps1 --sources .\sources.conf --mode live --no-build `
  --ai-config D:\ItemOrganizerConfig\ai.conf
```

Or on native Ubuntu:

```bash
bash scripts/linux_containers/start-environment.sh --sources ./sources.conf --mode live --no-build \
  --ai-config /path/to/ai.conf
```

The existing `--endpoint`, `--deployment-name`, `--resource-name`,
`--resource-group` and `--tenant-id` options override file values regardless of
option order. Flag-only live commands remain valid. The existing `.conf` reader
accepts unique, nonempty, unquoted `KEY=value` entries and whole-line `#` comments,
including CRLF files. Unknown keys and invalid values are rejected before Docker
work. The file is never executed as code or loaded implicitly. `--ai-config`
with mock mode is an error. Local `ai.conf` files are ignored by Git.

Resource values have no personal/project-specific defaults. Live mode checks
the workspace Azure session, starts device-code login if missing, rechecks
login, and requires deployment provisioning state `Succeeded`. For a
non-interactive check, append `--validate-only`; missing login is an error.
Endpoint/model/provider overrides apply to the API process, not your `.env`.

**Live analysis sends uploaded photos to Azure OpenAI and incurs Azure usage
charges.** Upload JPEG, PNG or WebP up to 10 MiB, 512-8000 pixels per side.
Review/correct suggestions and bounding boxes before confirming inventory.
Invalid model geometry may be omitted with a warning; draw/correct it manually.

## Troubleshooting: identify the failing step first

| Symptom | Action |
|---|---|
| Missing/inaccessible Docker Engine | Ask the administrator to verify systemd Docker service and approved user access. Normal startup does not change host permissions. |
| Desktop or Windows container engine detected | Use standalone Docker Engine inside Ubuntu, not Desktop's context/distributions. |
| Missing/invalid source key | Correct the project manifest or external native config; no runtime default or environment override exists. |
| HTTP 401/403 | Run with `--authenticate` or check native credentials, token validity/read scope and account feed access. Azure resource login is separate. |
| TLS error | Check the actual requested endpoint and approved host/daemon/container CA trust. Never disable verification. |
| Local workspace image missing | Run startup without `--no-build`; the project image is never pulled from a registry. |
| Azure session/deployment check fails | Sign in inside workspace and verify tenant, subscription, resource identifiers and permissions. |
| Another configuration/server owns ports | Stop the existing launcher/containers before changing modes. |
| Browser download error | Check the manifest's Playwright download host and locked package version; rerun `--prepare-browser`. |
| Cleanup fails | Stop/remove workspace before sharing it; inspect the reported error and avoid leaving temporary credentials behind. |

```bash
docker compose ps
docker compose logs --tail 50 workspace postgres azurite
docker compose exec -T workspace az account show --output table
```

Windows browser access additionally requires working WSL localhost forwarding
and compatible firewall policy. Container readiness does not prove that host
forwarding works.

## Everyday development

### Restore dependencies

Rerun the unified startup with the external files and `--no-build`. Source-only
NuGet/npm user configuration remains available inside workspace; authenticated
restore requires supplying credential files again. Avoid implicit package
restores in ordinary commands by using `--no-restore`.

### Run the API or frontend separately

For debugging inside an already prepared workspace:

```bash
docker compose exec -T workspace dotnet run --project src/ItemOrganizer.Api --no-restore
docker compose exec workspace pnpm -C web dev
```

These are manual commands, not separate startup scripts. Stop the managed
launcher first to avoid port conflicts.

### Work with the database

```bash
docker compose exec -T workspace dotnet run --project src/ItemOrganizer.Database --no-restore -- migrate
bash scripts/linux_containers/reset-and-seed.sh --confirm
```

**Resetting removes database data.** It requires explicit confirmation and does
not pull/build images or restore packages. Run startup first. A smoke test never
resets data.

Open a PostgreSQL shell with
`docker compose exec postgres psql -U itemorganizer -d itemorganizer`.
After model changes, create migrations with the existing EF tooling; any
implicit authenticated restore still requires the configured source/credentials.

For local database backups and transactional restores, see
[backup and restore commands](../README.md#back-up-and-restore-the-local-database).
The scripts use the PostgreSQL tools already installed in the Compose
`postgres` container, so no host PostgreSQL client or package restore is needed.
They target that container's database, not an external application connection
string. Keep the container running and stop application writers before restore.

### Run tests

```bash
docker compose exec -T workspace dotnet test ItemOrganizer.sln --no-restore
docker compose exec -T workspace pnpm -C web test
bash tests/Scripts/start-environment.Tests.sh
bash tests/Scripts/database-backup.Tests.sh
```

For a real backup/restore round trip and rollback check, run
`bash tests/Scripts/database-roundtrip.Tests.sh` on Ubuntu with Docker available.
This uses the existing `itemorganizer-postgres:local` image in a separate,
temporary Compose project, without host ports or persistent volumes; it does
not use the application database.

For Windows script regressions, run:

```powershell
pwsh -NoProfile -File .\tests\Scripts\wsl-dispatch.Tests.ps1
```

The live Chinese-output test is skipped by default. To invoke it explicitly,
use an existing authorized non-production vision deployment and an authenticated
workspace Azure session (or an approved runtime secret for
`AzureOpenAI__ApiKey`). This sends only a generated English-labeled box image
to Azure and incurs usage charges; it does not provision resources or log
provider output. The fixture loads the workspace's DejaVu Sans font directly.

```bash
docker compose exec -T \
  -e ITEMORGANIZER_LIVE_AI_TESTS=1 \
  -e AzureOpenAI__Endpoint=https://YOUR-RESOURCE.openai.azure.com/ \
  -e Analysis__Model=YOUR-VISION-DEPLOYMENT \
  workspace dotnet test tests/ItemOrganizer.Api.Tests/ItemOrganizer.Api.Tests.csproj \
  --no-restore --filter Category=LiveAzure
```

Default tests verify the Chinese prompt/schema, rejection of missing or
non-Chinese output, PostgreSQL text persistence, review/confirmation round-trip,
and unrestricted user corrections. The live test checks Chinese output and
retention of a visible brand/model identifier, not measured recognition quality.

Run Docker commands on Windows through the same selected Ubuntu distribution,
for example `wsl --distribution Ubuntu-24.04 --cd "$($PWD.Path)" --exec docker compose ps`.

Prepare browser tests through unified startup with `--prepare-browser` and the
external source/credential files. Then stop its API/frontend (Ctrl+C, or
`docker compose stop` for detached startup and restart dependency containers):

```bash
docker compose up -d --wait --no-build workspace
docker compose exec -T workspace pnpm -C web test:e2e
```

The browser command resets/seeds the database and starts test servers. Prepare
the browser beforehand through the locked Playwright package and configured
download host; the test command does not install dependencies. Chromium
Linux libraries are installed during workspace build from configured Debian
sources. Test traces/reports remain ignored. Script regressions use mocked
Docker/Azure and do not establish native Ubuntu/WSL end-to-end validation.

## Configuration

### Milestone 9 cloud runtime

Local mock authentication, shared-key Azurite and password-based local
PostgreSQL remain supported. Cloud configuration is explicit; the launcher
does not provision an Entra application, assign roles or create Azure services.
Use approved runtime settings/secret injection, not checked-in credentials.

| Runtime setting | Cloud value or behavior |
|---|---|
| `Authentication__Authority` | `https://login.microsoftonline.com/TENANT-GUID/v2.0` |
| `Authentication__Audience` | API audience for issued v2.0 access tokens |
| `Authentication__AllowedTenantId` | Same tenant GUID |
| `DevelopmentAuthentication__Enabled` | `false`; mock authentication is Development-only |
| `Database__UseManagedIdentity` | `true` for runtime Entra database access |
| `ITEMORGANIZER_DATABASE_CONNECTION` | Host/database/Entra username and `SSL Mode=VerifyFull`; no password/passfile in identity mode |
| `AzureResources__ManagedIdentityClientId` | Optional user-assigned identity client ID |
| `PhotoStorage__ServiceUri` | `https://ACCOUNT.blob.core.windows.net/` |
| `Analysis__QueueServiceUri` | `https://ACCOUNT.queue.core.windows.net/` |
| `PhotoStorage__ContainerName` | Existing private photo container; default `photos` |
| `Analysis__QueueName`, `Analysis__DeadLetterQueueName` | Existing queues; default names unchanged |
| `Analysis__Provider`, `Analysis__Model`, `AzureOpenAI__Endpoint` | Explicit live vision settings from Milestone 8 |
| `Telemetry__Enabled` | `true` to export the safe telemetry allowlist |
| `APPLICATIONINSIGHTS_CONNECTION_STRING` | Workspace-backed Application Insights destination |
| `RateLimits__RequestsPerMinute`, `RateLimits__UploadsPerMinute` | Positive per-process limits; defaults 120 and 10 |

Managed Blob/Queue endpoints take precedence over the local storage connection;
configure both endpoints to avoid accidentally leaving one dependency on the
local connection. Identity failures are surfaced, not retried with shared keys.
Cloud containers/queues must already exist. Managed photo reads require user
delegation key permission at storage-account scope as well as blob data access.
See the [identity and resource design](design/milestone-9-azure-integrations.md)
for least-privilege roles and database grants. The database migration executable
still consumes its separately authorized connection string; runtime token
refresh does not grant schema-management access to that executable.

For Entra browser use, set `VITE_DEVELOPMENT_AUTHENTICATION=false`,
`VITE_ENTRA_CLIENT_ID`, `VITE_ENTRA_TENANT_ID` and space-separated
`VITE_API_SCOPES` containing the API's full Read, Write and Analyze scope URIs.
Register the SPA redirect URI, expose/consent all three delegated scopes, and
configure the API registration to issue v2.0 access tokens. The singular
`VITE_API_SCOPE` remains a compatibility fallback; a read-only scope does not
grant write/analyze access.

To run deployed Entra acceptance explicitly, inject
`ITEMORGANIZER_LIVE_API_BASE_URL` (HTTPS API root) and delegated tokens through
the approved environment secret mechanism:
`ITEMORGANIZER_LIVE_READ_TOKEN`, `ITEMORGANIZER_LIVE_WRITE_TOKEN`,
`ITEMORGANIZER_LIVE_ANALYZE_TOKEN`, `ITEMORGANIZER_LIVE_ALL_SCOPES_TOKEN` and
`ITEMORGANIZER_LIVE_OTHER_OWNER_TOKEN`. Use scope-isolated tokens and a second
owner in the approved tenant. Forward them into the workspace without printing
or placing values in command history, then run:

```bash
ITEMORGANIZER_LIVE_AZURE_TESTS=1 dotnet test tests/ItemOrganizer.Api.Tests/ItemOrganizer.Api.Tests.csproj \
  --no-restore --filter Category=LiveAzureIntegration
```

The suite creates one uniquely named container and deletes it in `finally`
using its ETag. Default runs skip this suite and the separate paid vision suite.
Successful local JWT/delegation tests do not establish live consent, managed
identity/RBAC, Azure telemetry delivery, alert rules or retention acceptance.

Operational telemetry deliberately excludes automatic request URLs, headers,
SQL and exception payloads. Application Insights `requests` contain route
templates; `dependencies` contain fixed operation names and safe result codes;
`customEvents` include `AuthorizationDenied`, `RequestThrottled` and
`AnalysisProcessing`. Use `operation_Id` for trace correlation and
`customDimensions.correlationId` for HTTP/worker correlation. For example:

```kusto
dependencies
| where timestamp > ago(15m) and success == false
| summarize failures=count() by name, resultCode
```

Before accepting the milestone, approve and configure Azure alert thresholds,
action groups and workspace retention for failed requests/dependencies,
provider `429`, analysis retry/dead-letter events and sustained latency.
Exercise failure and recovery in a dedicated non-production environment and
inspect representative telemetry to verify no query/photo/provider content,
SAS, token or SQL text is exported. Do not enable automatic App Service/agent
instrumentation that bypasses this application allowlist without a separate
privacy review. Edge limits are required for aggregate multi-replica quotas;
the built-in limiter is per-process and does not trust forwarded IP headers.

| Service | Purpose | Host address |
|---|---|---|
| `workspace` | Tools, API, frontend | API http://localhost:5000; frontend http://localhost:5173 |
| `postgres` | Local database | `localhost:54320` |
| `azurite` | Blob/Queue/Table emulator | Ports `10000`, `10001`, `10002` |

Inside Compose, use `postgres`/`azurite`, not `127.0.0.1`, for dependencies.
Named data/cache volumes preserve PostgreSQL/Azurite state and package caches.
`.env` contains application settings and pinned versions, not download sources.
Remove legacy image/registry variables from existing local `.env` files; they
are no longer used for source selection. `web/.env.local` configures frontend
authentication/API access. Local development identities must never be deployed.

Existing authentication, storage, queue, analysis, and Azure OpenAI application
settings remain supported. Production uses managed Azure application, database,
storage and AI services; Docker Engine is a local development prerequisite.

## Photo-analysis API

This workflow summary is not the full API contract. Use development OpenAPI
at `/openapi/v1.json`. API routes are under `/api/v1`. Outside development
authentication, reads require delegated `ItemOrganizer.Read`, the configured
tenant, and valid `tid`/`oid` claims.

| Operation | Endpoint and behavior |
|---|---|
| Upload photo | `POST /api/v1/photos`, multipart `file`; JPEG/PNG/WebP up to 10 MiB, 512-8000 pixels per side; optional `Idempotency-Key` |
| Delete photo | `DELETE /api/v1/photos/{photoId}`; retryable |
| Start analysis | `POST /api/v1/photos/{photoId}/analyses`; delegated analysis scope, optional idempotency key, returns `202`, `Location`, `ETag` |
| Poll analysis | `GET /api/v1/analyses/{analysisId}` |
| Cancel analysis | `POST /api/v1/analyses/{analysisId}/cancel`; analysis scope and current `If-Match` |
| Read item crop | `GET /api/v1/items/{itemId}/crop`; authorized, short-lived access streamed through the web client |

Photos/crops remain private. The SQL outbox and storage queue drive analysis;
explicit user review and confirmation are required before inventory creation.

## Repository map

| Path | Contents |
|---|---|
| `README.md` | Purpose, usage, quick start |
| `PLAN.md` | High-level roadmap and milestone design links |
| `docs/design/` | Technical milestone specifications and shared designs |
| `docs/history/` | Dated milestone status, revisions and validation evidence |
| `.devcontainer/`, `docker-compose.yml` | Workspace recipe and local-only service images |
| `sources.conf` | Checked-in active manifest and absolute native configuration paths |
| `docs/source-examples/` | Public native NuGet/npm configuration examples |
| `.env.example`, `web/.env.example` | Application/version configuration templates |
| `scripts/linux_containers/` | Installer, unified startup, explicit reset and smoke test |
| `scripts/windows_native/` | Native Windows prerequisite installer and session activation |
| `src/ItemOrganizer.Domain/` | Domain model/state transitions |
| `src/ItemOrganizer.Infrastructure/` | Persistence/migrations |
| `src/ItemOrganizer.Database/` | Migrate/reset/seed commands |
| `src/ItemOrganizer.Api/` | REST, auth, health, OpenAPI |
| `web/` | React/TypeScript app |
| `tests/` | Backend/integration/script regressions |
