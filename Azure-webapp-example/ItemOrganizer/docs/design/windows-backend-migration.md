# Windows backend migration: native development with Azure data services

[Roadmap](../../PLAN.md) | [Environment](milestone-1-environment.md) | [Azure resource contracts](milestone-9-azure-integrations.md)

**Status: proposed.** Replace the Windows development host, not the production
backend. Keep the existing Ubuntu workflow. Do not provision Azure resources,
move existing data or change Windows virtualization settings as part of startup.

## Target experience

After explicit setup and sign-in, double-click **Start Item Organizer**.
The shortcut runs `scripts\windows_native\start-environment.ps1` through PowerShell 7,
shows progress and opens `http://localhost:5173` only when the app is ready.
No separate terminals, administrator prompt or manual service startup.
If authorization expires, show the specific sign-in step instead of silently
switching accounts. This is an online workflow, not an offline replacement.

| Location | Responsibilities |
|---|---|
| Windows 10 | React/Vite frontend, ASP.NET Core API on `localhost:5000`, analysis worker and outbox processing |
| Azure Database for PostgreSQL Flexible Server | Inventory, owners, review drafts, operation state and outbox |
| Azure Storage | Private photos and crops, analysis queue and dead-letter queue |
| Optional Azure OpenAI | Explicit live analysis only; deterministic mock remains the default |

Windows requires no WSL, Hyper-V, Docker, local PostgreSQL or Azurite.
Do not disable existing Windows security features or change VMware settings.
Mock analysis avoids inference charges, **not** cloud storage or database use.
Uploaded photos leave the PC even in mock mode. Use approved development data.

## 1. Establish the Azure development boundary

- Choose an approved subscription, region, network path, cost owner and
  budget before provisioning. Use a dedicated non-production resource group.
  Estimate database compute, retained storage, backups, transactions and
  egress. Configure budget alerts; they are not spending caps.
- Provision a development server and storage account separately from launch.
  Use private connectivity where available, otherwise approved restricted
  network rules. Verify DNS, PostgreSQL TLS and HTTPS from the Windows PC,
  including browser access to signed photo URLs. Disable anonymous blob access.
- Allocate a database, private container and **both** queues per developer
  or isolated workspace. Scope grants accordingly. Never share a work queue
  between independent databases: a worker could consume another developer's
  job. Pre-create storage resources; cloud clients must not create them.
- Start with empty development data. Do not automatically import local
  databases or photos. Any later import needs separate approval, consistent
  database/blob mapping and a plan for pending jobs. Preserve local volumes.
- Document backup retention, cleanup ownership and any scheduled database
  downtime. Stopping the launcher does not stop Azure billing.

**Exit:** an authorized developer can reach only the intended development
resources with the required permissions. Verify denial outside that boundary.

## 2. Connect the native backend

Keep package authorization, Azure resource access and application user
authentication separate. None substitutes for another.

1. Use explicit Azure CLI sign-in for the development tenant. Verify the
   expected account and subscription. Constrain the local SDK credential
   selection so another cached identity cannot silently take precedence.
   Keep deployed managed identity behavior unchanged.
2. Supply a local, ignored development profile with non-secret identifiers,
   approved endpoints, database principal, container and queue names.
   Validate the resource set before connecting. Reject missing, mixed or
   production targets. Do not fall back to localhost, passwords or storage keys.
3. Reuse the API's `Database:UseManagedIdentity` Entra token renewal path
   with `SSL Mode=VerifyFull`. Grant runtime DML only. Extend
   `ItemOrganizer.Database` to support Entra authentication for migrations
   under a separate schema principal. Apply migrations during setup and
   explicitly on schema changes. Daily startup checks compatibility and
   stops with upgrade instructions rather than elevating the runtime.
4. Set `PhotoStorage:ServiceUri` and `Analysis:QueueServiceUri` to HTTPS
   service roots. Grant Blob Data Contributor on the container, Blob Delegator
   on the account and Queue Data Contributor on both queues. Verify private
   upload, short-lived read-only delegation URLs and queue processing.
5. Configure SPA and API Entra registrations for localhost, the approved
   tenant, audience and Read/Write/Analyze scopes. Disable fixed development
   authentication for this profile. Preserve owner checks. Bind local
   servers to loopback and allow only the expected frontend origin.

**Exit:** a signed-in developer can create inventory, upload a synthetic
photo, review mock results, confirm a crop and retrieve it after restart.
Verify token renewal, wrong-owner denial and expired photo links.

## 3. Package the Windows toolchain

- Require Git and PowerShell 7. Validate Windows 10 build and architecture
  against supported tool releases before committing to version pins.
- Make `install-prerequisites.ps1 --install` an explicit, repeatable setup.
  Prepare pinned .NET 10 SDK, Node.js/npm, pnpm, Azure CLI and required
  NuGet/npm credential providers. Use project-local tools and process-local
  PATH where supported. Identify any necessary system installer and obtain
  approval rather than silently changing the host.
- Keep EF tooling for schema work, Playwright browsers for end-to-end tests
  and Bicep for provisioning out of the daily launch path. Reuse compatible
  installations and caches. Keep generated files and credentials out of Git.
- Preserve `sources.conf`: only `NUGET_CONFIG` and `NPM_CONFIG` point to
  external source files. Put Windows download locations directly in the
  manifest, keep versions and integrity pins in the repository, and validate
  only inputs needed by the selected workflow. Never fall back to other feeds.
- Support explicit `--authenticate` for package sign-in and renewal.
  Protect user caches and temporary files, preserve original configurations
  and remove temporary credentials on failure as well as success.

**Exit:** repeat setup on a clean Windows machine without WSL or Docker.
Verify private-feed restore, denied access, TLS errors and interruption
recovery without logging credentials or overwriting user configuration.

## 4. Implement one-click startup and shutdown

Keep the PowerShell command usable directly and from a shortcut regardless
of working directory. Introduce the native profile explicitly during rollout;
never switch between cloud and local data automatically.

1. Validate tools, profile, sign-in, ports and selected AI mode. Require
   explicit live AI configuration, deployment checks and a cost/privacy warning.
2. Restore backend and frontend dependencies using pinned versions and
   existing caches. Check schema compatibility and required cloud access.
3. Start the API and its worker, then the frontend. Wait for bounded API
   dependency readiness and frontend availability before opening the browser.
   Repeated clicks must not start duplicate workers or kill port owners.
4. On failure, report the failed stage, return nonzero and clean up only
   processes started by this invocation. Keep errors free of tokens, signed
   URLs, connection strings and photo content.
5. Preserve foreground Ctrl+C and explicit `--detach`. Make
   `stop-environment.ps1` stop only verified project-owned local processes.
   Never shut down WSL, unrelated processes or cloud resources.

`smoke-test.ps1` checks existing tools and connectivity without starting
services or modifying data. Block `reset-and-seed`, local backup and restore
commands against Azure, including direct database-tool reset invocation.
The existing reset uses `EnsureDeletedAsync`; confirmation alone is not
adequate protection for a cloud target.

## Acceptance and cutover

- Verify clean setup and repeat launch on Windows 10 and a second supported
  machine. Record cold/warm startup time, idle memory and disk footprint.
  Confirm no virtualization feature changes or persistent local data services.
- Exercise the complete browser workflow, persistence, queue retries,
  dead-letter isolation, simultaneous developers, Ctrl+C, detached stop,
  duplicate launch and recovery from network loss or a stopped database.
- Keep default tests deterministic and free of live Azure dependencies.
  Run cloud checks explicitly with isolated fixtures and bounded cleanup.
  Verify Ubuntu startup and existing local tests independently.
- Before switching defaults, update README, development guide, environment
  designs and script help together. Record actual results in `docs/history`.
  Do not treat mocked launch tests as live Azure or production acceptance.
- Roll back by stopping native processes and explicitly selecting the prior
  workflow on a compatible host. Preserve both data sets; no automatic
  synchronization, deletion or re-enabling of Windows features.
