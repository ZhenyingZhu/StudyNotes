# Item Organizer

Item Organizer helps you remember what you own and where you put it. Place items into containers, record their locations, and search your inventory when you need something.

Add items manually or upload a photo for AI-assisted identification. Review and correct the suggestions before confirming them into inventory; confirmed items can include private photo crops to help you recognize them.

## How to use it

For example, record a tent and a headlamp in "Camping gear", with the
container's location set to "Garage, top shelf". Search for the headlamp later
to find its recorded container and location.

1. **Create containers.** Give each one a name and location; add descriptions
   and labels when useful.
2. **Add items.** Enter names, quantities, and categories manually, or use
   **Photo analysis** to upload a photo.
3. **Review photo suggestions.** Correct names, quantities, categories, and
   container assignments. Each item shows a labeled box on the source photo:
   drag the box to move it or its corner to resize it, rather than entering
   crop coordinates. You can also focus the box or corner and use arrow keys,
   or add or remove a crop. Then explicitly confirm the items.
4. **Find your belongings.** Search the inventory or browse a container's items.
   Keep records up to date when you move things.

AI suggestions are not guaranteed accurate and never become inventory items
automatically. The default development setup uses **mock detections**, not
actual photo recognition. Use live Azure OpenAI analysis to identify real
objects with Chinese item names and descriptions. Useful brand/model identifiers
are retained. Review and edit the suggestions in any language before confirmation;
existing inventory is not automatically translated.

## Quick start: try the workflow with mock analysis

### Requirements

The quick start uses `scripts\linux_containers` with Ubuntu in WSL 2 on
Windows. For [native Windows prerequisites](docs/DEVELOPMENT.md#native-windows-prerequisites)
without WSL or Docker, use `scripts\windows_native` instead. Native
application startup and Azure development resource setup are not yet provided.
Package-feed access and live Azure sign-in depend on your environment.
See [PLAN.md](PLAN.md) for broader milestone status.

**WARNING**: WSL 2 can largely slow down VMWare.

Use PowerShell 7 or later (`pwsh`) on Windows, or native Ubuntu, with Git.
Install PowerShell 7 separately before running the Windows scripts; Windows
PowerShell 5.1 (`powershell.exe`) is not supported. The opt-in prerequisite
installer provisions WSL 2 Ubuntu when needed on Windows, standalone Docker
Engine, Compose v2, Buildx and the workspace tools. VS Code with Dev Containers
is optional.
Docker Desktop is not used. The existing containers remain Debian-based and
support x64 and ARM64. Project SDKs, builds, and servers run in the workspace
container; normal startup never installs or reconfigures host tooling.

See the [environment design](docs/design/development-environment.md) for
installation and authentication boundaries, and [PLAN.md](PLAN.md) for
validation status.

**Configure download access before starting.** The checked-in
[sources.conf](sources.conf) is the active manifest. It references external
native NuGet/npm configurations by absolute path. All other source values,
including apt, signing keys, registries, installers and archives, are stored
directly in the manifest. Public NuGet/npm examples are in
[docs/source-examples](docs/source-examples/README.md); copy and configure
them outside the checkout without overwriting your existing files.
Keep private feed details and credentials out of Git. Examples are never
loaded automatically.

If these sources are unavailable or prohibited in your environment, read
[package-source setup](docs/DEVELOPMENT.md#choose-the-package-sources-for-your-environment)
first. Missing/unavailable sources are errors; there is no automatic fallback
to a public or internal feed. No fully offline bootstrap is supported.

### Start and explore

Choose the photo-analysis mode:

| Mode | Behavior |
|---|---|
| `--mode mock` (default) | Runs the local app with deterministic suggestions; no paid AI calls. |
| `--mode live` | Uses Azure OpenAI for real photo analysis; requires Azure access and incurs usage charges. See [live-mode setup and commands](#enable-real-photo-identification). |

Run from the Item Organizer directory. Provision prerequisites only with
administrator approval; normal startup does not install host tooling.

PowerShell 7 on Windows (elevate only for installation):

```powershell
pwsh -NoProfile -File .\scripts\linux_containers\install-prerequisites.ps1 --install --sources .\sources.conf
pwsh -NoProfile -File .\scripts\linux_containers\start-environment.ps1 --sources .\sources.conf --mode mock --authenticate
```

For real photo identification instead of mock suggestions, configure
[ai.conf](#enable-real-photo-identification), then run:

```powershell
.\scripts\linux_containers\start-environment.ps1 --sources .\sources.conf --mode live --ai-config D:\ItemOrganizerConfig\ai.conf
```

`--sources` selects package/download sources; `--ai-config` selects Azure AI
resource settings. Neither file replaces the other.

Windows entry points run host commands as root inside WSL; no personal Linux
account or Docker-group setup is required. Application processes run as the
workspace container's development user. The installer never restarts Windows.

Native Ubuntu:

```bash
sudo bash scripts/linux_containers/install-prerequisites.sh --install --sources ./sources.conf
bash scripts/linux_containers/start-environment.sh --sources ./sources.conf --mode mock --authenticate
```

The bootstrap creates missing local configuration files without overwriting
existing ones, starts the Docker services, restores dependencies, applies
database migrations, and starts the API and frontend. Backend and frontend
restores are integrated into this command. `--authenticate` allows the
workspace NuGet/npm credential providers to sign in; omit it when valid
credentials are already available. Credentials come from native configuration
or providers, not a custom `--credentials` file. See the development guide for
other download/registry authentication files. Keep tokens out of source control,
`.env`, command arguments, logs, images, and screenshots.

Explicit mock mode returns predictable suggestions and makes no paid AI calls,
even if an existing `.env` selects a live provider. Existing files are preserved.

Open **http://localhost:5173**. Create a container and add an item, then search
for it. To explore photo review, open **Photo analysis**, choose a photo, and
select **Upload and analyze**. Review the suggestions, assign containers, and
confirm. In mock mode, the suggestions do not describe the actual photo.

Photos must be JPEG, PNG, or WebP, no larger than 10 MiB, and 512-8000 pixels
on each side.

### Stop and restart

Startup stays in the foreground. **Ctrl+C** stops the API/frontend while
database/storage containers remain running. Use `--detach` to leave servers
running after the startup command exits. Stop all local services without
deleting stored data:

On Windows, use **elevated PowerShell 7** for the default stop:

```powershell
.\scripts\linux_containers\stop-environment.ps1
```

This also runs `wsl --shutdown` by default, stopping **all WSL distributions
and their processes**, including unrelated WSL workloads. It then disables
Windows hypervisor launch for the current boot entry on the next manual
restart. This prevents WSL 2 and Hyper-V from running and can disable
virtualization-based security. To restore them, run
`bcdedit.exe /set '{current}' hypervisorlaunchtype auto` as administrator
and restart Windows.

Use `--keep-hyperv` to shut down WSL without changing boot settings.
To stop only the project containers and leave WSL running:

```powershell
.\scripts\linux_containers\stop-environment.ps1 --keep-wsl
```

Use `--distribution NAME` when selecting a non-default eligible
Ubuntu distribution for either startup or shutdown.

On native Ubuntu:

```bash
bash scripts/linux_containers/stop-environment.sh
```

Use this README for everyday install/start/stop commands.
The [development guide](docs/DEVELOPMENT.md#start-the-application) explains
configuration, authentication, script options, logs and troubleshooting.

To start again with the existing workspace image:

```powershell
.\scripts\linux_containers\start-environment.ps1 --sources .\sources.conf --mode mock --no-build
```

Or on native Ubuntu:

```bash
bash scripts/linux_containers/start-environment.sh --sources ./sources.conf --mode mock --no-build
```

If startup fails, use the [troubleshooting guide](docs/DEVELOPMENT.md#troubleshooting-identify-the-failing-step-first)
to identify the failing step before changing credentials or configuration.

### Back up and restore the local database

These scripts target the **local Compose PostgreSQL database**, in either mock
or live AI mode; they do not back up or restore Azure Database for PostgreSQL.
Run them from the Item Organizer directory with the local `postgres` service
running. Neither script starts services, builds images, installs dependencies,
or needs `--sources` or `--ai-config`.

**Create a backup** from PowerShell 7 on Windows:

```powershell
.\scripts\linux_containers\backup-db.ps1

# Optional: save to an existing directory instead.
.\scripts\linux_containers\backup-db.ps1 --directory "D:\ItemOrganizerBackups"
```

On native Ubuntu:

```bash
bash scripts/linux_containers/backup-db.sh

# Optional: save to an existing directory instead.
bash scripts/linux_containers/backup-db.sh --directory "/path/to/existing/backups"
```

The script prints the saved archive path. By default it creates the Git-ignored
`backups` directory and writes a timestamped `itemorganizer-*.dump` PostgreSQL
custom-format archive. Failed dumps are not published as backups; existing
archives are not overwritten. The dump excludes database ownership and grants.
Windows wrappers translate Windows file/directory paths for WSL and also accept
`--distribution NAME`; use the same distribution as startup.

**Restore replaces backed-up database objects and data, not a merge.**

1. Stop API/frontend and any other database writers. For foreground startup,
   press **Ctrl+C**; for detached startup, run `docker compose stop workspace`
   from the project directory in the same Ubuntu environment. Leave `postgres`
   running: do not use `stop-environment` before restoring.
2. Take a fresh backup if you might need to undo the restore. Select a trusted
   archive and replace `BACKUP_NAME.dump` below with its actual filename.
3. Run the restore with explicit confirmation.

PowerShell 7 on Windows:

```powershell
.\scripts\linux_containers\restore-db.ps1 --file ".\backups\BACKUP_NAME.dump" --confirm
```

Native Ubuntu:

```bash
bash scripts/linux_containers/restore-db.sh --file "./backups/BACKUP_NAME.dump" --confirm
```

The script checks that the archive is readable and lists successfully before
changing the database, then restores in one transaction, rolling back on
restore errors. Objects absent from the archive are not removed, so this is not
a guaranteed exact reset of an arbitrary database. Archive validation is not a
security check: **only restore trusted archives, because they can execute SQL**.
After success, restart using your usual mock/live startup command; startup
applies pending migrations. Check the restored inventory in the UI.

**Scope and protection:** archives contain database data only, not Azurite
photos/crops, queued messages, configuration, or credentials. Restoring SQL
alone does not rewind Blob/Queue state, so photo references or in-flight
analyses may be inconsistent. Keep a coordinated storage recovery plan for
full recovery. Treat archives as private data: Git-ignore is not encryption,
off-machine backup, or retention management. Protect the destination's Windows
ACLs when using WSL; Linux file modes alone do not secure Windows-mounted files.

**Milestone placement:** this is local recovery tooling supporting
[Milestone 10's backup validation and recovery procedures](docs/design/milestone-10-production.md),
not Milestone 8's live AI provider or Milestone 9's Azure identity and
observability integration. It does not satisfy production Azure backup/restore
acceptance on its own.

## Enable real photo identification

Complete the quick-start setup and package restore first. Before switching
from mock to live mode, stop the existing services:

```powershell
.\scripts\linux_containers\stop-environment.ps1 --keep-wsl
```

On native Ubuntu, use `bash scripts/linux_containers/stop-environment.sh`.

You need access to an Azure OpenAI resource and a ready vision-capable model
deployment. Copy [ai.conf.example](ai.conf.example) to your environment's
`ai.conf`, for example `D:\ItemOrganizerConfig\ai.conf`, and fill in:

```ini
ENDPOINT=https://your-resource.openai.azure.com/
DEPLOYMENT_NAME=your-deployment
RESOURCE_NAME=your-resource
RESOURCE_GROUP=your-resource-group
# Optional:
# TENANT_ID=your-tenant-id
```

If you already have a configured `ai.conf`, reuse it rather than overwriting it
with the example.

This uses the same unquoted `KEY=value` format as `sources.conf`, but is a
separate file: `sources.conf` selects package/download sources; `ai.conf` selects
Azure AI resources. Do not put credentials in `ai.conf`. Local files named
`ai.conf` are ignored by Git.

From PowerShell 7 on Windows:

```powershell
.\scripts\linux_containers\start-environment.ps1 --sources .\sources.conf --mode live `
    --ai-config D:\ItemOrganizerConfig\ai.conf
```

Add `--no-build` to reuse an already prepared workspace image.

Add `--detach` to leave live mode running after startup exits. Without it,
keep the launching terminal open; no separate WSL terminal is required.

Or from native Ubuntu:

```bash
bash scripts/linux_containers/start-environment.sh \
    --sources ./sources.conf --mode live --no-build \
    --ai-config /path/to/ai.conf
```

Explicit `--endpoint`, `--deployment-name`, `--resource-name`, `--resource-group`
and `--tenant-id` options override the corresponding file values. Flag-only
live startup remains supported. `--ai-config` requires `--mode live`; no AI
configuration is loaded implicitly.

Use the deployment name assigned in Azure, not just the model family. If the
workspace container needs an Azure session, the script starts device-code
login: follow the displayed URL and enter the code in your browser. This
authenticates the container, separately from host login and package-feed access.

The script checks the deployment, restores backend packages, applies migrations,
and starts the application at **http://localhost:5173**. Use the same photo
upload and review workflow described above.

**Live analysis sends uploaded photos to Azure OpenAI and incurs Azure usage
charges.** Photos and crops remain private within the application's storage
and access controls; review the contents before sending them to the AI service.

Press **Ctrl+C** in the live-startup terminal to stop its API and frontend.
Run `.\scripts\linux_containers\stop-environment.ps1 --keep-hyperv` to stop project services
and all WSL distributions without changing boot settings. On native Ubuntu, use
`bash scripts/linux_containers/stop-environment.sh` to stop project services.
See [live startup details](docs/DEVELOPMENT.md#start-with-real-photo-identification)
for validation-only mode and credential handling. Azure login may survive
stop/start of the same container, but is not included in images or persisted
across container recreation.

## Development and reference

The frontend is React with TypeScript; the API is ASP.NET Core with PostgreSQL.
Local photo and queue storage uses Azurite. The example configuration enables a
local development identity; it is not suitable for a deployed environment.
Microsoft Entra sign-in requires additional configuration.

| Need | Documentation |
|---|---|
| Package sources, feed credentials, and container setup | [Environment setup](docs/DEVELOPMENT.md#before-you-start) |
| Startup options and certificate configuration | [Startup details](docs/DEVELOPMENT.md#start-the-application) |
| Diagnose Docker, restore, TLS, or Azure failures | [Troubleshooting](docs/DEVELOPMENT.md#troubleshooting-identify-the-failing-step-first) |
| Restore packages, run servers, manage migrations, or run tests | [Everyday development](docs/DEVELOPMENT.md#everyday-development) |
| Service addresses and environment settings | [Configuration](docs/DEVELOPMENT.md#configuration) |
| Photo-analysis endpoints | [Photo-analysis API](docs/DEVELOPMENT.md#photo-analysis-api); full development OpenAPI at http://localhost:5000/openapi/v1.json |
| Find source code and scripts | [Repository map](docs/DEVELOPMENT.md#repository-map) |
| High-level roadmap and links to milestone designs and validation evidence | [PLAN.md](PLAN.md) |
