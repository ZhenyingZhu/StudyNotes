# Development environment

[High-level plan](../../PLAN.md) | [Milestone 1](milestone-1-environment.md)

**Status:** Proposed container-host replacement, not a completed or finally
selected Windows setup. A native Windows alternative is also under review.
See the [recorded findings](../history/environment-revisions.md#november-29-2026---findings-and-windows-alternatives).
The contracts below describe the container option, not a native Windows implementation.

## Scope

Provide the same containerized development workflow from PowerShell 7 on Windows
and native Ubuntu. Four commands cover prerequisite installation, application
startup, environment checks and explicit database reset. The project manifest
references external NuGet/npm files and directly selects other sources;
package managers perform their own downloads.

## Runtime architecture

| Concern | Windows | Native Ubuntu |
|---|---|---|
| User command entry | PowerShell 7 or later (`pwsh`) | Ubuntu terminal |
| Entry scripts | Thin `.ps1` launchers | Shared `.sh` scripts |
| Docker Engine host | Installer-managed minimal Linux runtime on WSL 2; no Ubuntu | Ubuntu directly |
| Linux container execution | Managed WSL runtime is invoked automatically | Direct Docker invocation |

```text
PowerShell 7 (Windows) -> .ps1 launcher -> managed WSL 2 runtime -> shared .sh script
Native Ubuntu terminal ----------------------------> shared .sh script
                                                           |
                                                     Docker Engine
                                                           |
                          +--------------------------------+-----------+
                          |                                |           |
                     Workspace                         PostgreSQL   Azurite
                 tools, API, frontend                   metadata   blobs/queue
```

The Windows launcher invokes WSL automatically. Windows setup does not install
Ubuntu, require a Linux username/password, or require an open Linux terminal.
WSL 2 supplies Microsoft's Linux kernel; Docker Engine still needs Linux
userspace, libraries and a filesystem. The installer packages and registers
that minimal runtime internally rather than using a user-managed Ubuntu
distribution. Docker Desktop and native Windows container images are outside
the design. This is not Docker execution in a bare kernel.

Both platforms share the Debian-based workspace, PostgreSQL and Azurite
containers. SDKs, restores, migrations, builds, tests, API and frontend servers
run inside workspace, not on the host. Windows launchers dispatch to the
shared Linux logic rather than duplicating it.

The managed WSL runtime is the Windows Docker host; native Ubuntu remains
the supported Linux host.
The workspace and PostgreSQL images provide Debian userspace and share the
Linux host kernel. Docker Engine is not installed inside workspace, and
container/host distributions do not need to match.

### Windows dispatch contract

PowerShell 7 or later is a separately installed host prerequisite. Every
Windows script declares `#requires -Version 7.0` and rejects Windows PowerShell
5.1 before doing work. Launch scripts with `pwsh`, not `powershell.exe`.
Startup does not require `pwsh.exe` on the WSL PATH to inspect file permissions
and does not reject Windows-mounted configuration files based on their ACLs.

Each `.ps1` entry addresses the project-managed WSL runtime, translates Windows paths,
and invokes the matching `.sh` command with the original arguments.
Linux absolute paths remain unchanged. Paths with spaces and argument values
must be forwarded as literal values, not interpolated into executable shell
text. The Linux command's output and exit status are returned to PowerShell.

Use a deterministic project-owned runtime registration and validate its
identity and compatibility. Do not discover, select, convert or reuse the
user's Ubuntu or other personal distributions. Do not choose another host
or Docker context silently.

Only the prerequisite installer may provision a missing WSL/managed-runtime
environment. Other commands reject missing prerequisites before performing
application work.
The prerequisite `.ps1` entry owns Windows platform provisioning;
the native Ubuntu installer retains its platform-specific Docker provisioning.
Both paths prepare the same workspace and credential providers.

## Prerequisite installation

Installation is a separate, explicit administrator-approved operation.
Normal startup never provisions prerequisites, changes host tooling, grants
Docker access, or escalates privileges.

On Windows, the opt-in installer:

- Sets up WSL 2 when missing and provisions the minimal managed Linux
  filesystem/runtime containing Docker Engine, CLI, containerd, Compose and
  Buildx. Runtime packaging, sources, versions and integrity must be verified
  before implementation; a kernel alone is not an installable Docker host.
- Reuses a compatible project-owned runtime and preserves its Docker data.
  It never installs Ubuntu or replaces/deletes personal WSL distributions.
  Runtime initialization is automatic, without normal-user account setup.
- Stops with restart instructions if Windows needs a restart. It never
  restarts Windows automatically; the user restarts and reruns the installer.
- Reports Windows elevation, managed-runtime provisioning, Docker
  service/access and source failures explicitly. It does not silently grant
  daemon access or make sockets world-writable. Windows setup does not depend
  on Ubuntu apt repositories or Ubuntu systemd services.
- Provisions a runtime controller that manages Docker's WSL connection and
  lifetime independently of application launchers. Docker must remain
  available after a Windows command exits; an open terminal, global WSL
  idle-timeout changes or manual keep-alive commands are not prerequisites.

On native Ubuntu, the opt-in installer installs Docker Engine directly.
Installing or reconfiguring project SDKs on the host is not part of setup.
On both platforms, it provisions the Azure Artifacts NuGet Credential Provider
and `@microsoft/artifacts-npm-credprovider` inside the Debian workspace.
NuGet restores, EF-tool installation and npm/pnpm restores run there.
Installing providers only on Windows or the WSL host is insufficient.
Neither platform needs a Windows-only npm helper or host application SDKs.
Normal startup uses the selected, already provisioned environment and reports
missing prerequisites without invoking the installer.

The installation flow is:

1. Require `--install`; validate the project manifest, referenced NuGet/npm
   files and administrative prerequisites before changing the host.
2. On Windows, inspect WSL and the project-owned runtime. Reuse a compatible
   runtime, or provision the missing platform/runtime from configured installation
   inputs. If a Windows restart is required, stop and report that installation
   must resume after the user restarts.
3. On Windows, validate managed-runtime identity, Docker compatibility and
   controller readiness. On native Ubuntu, check systemd and existing Docker
   packages. Report incompatible installations rather than uninstalling them.
4. Provision Docker using the selected platform's supported native mechanism
   and configured, pinned inputs. On native Ubuntu, generate apt configuration
   from the manifest and provision signing keys. Windows uses the managed
   runtime's verified packaging, not the Ubuntu installer.
5. Verify the Engine connection and plugins. Report any remaining
   administrator-managed Docker access requirements.
6. On both platforms, build or prepare the workspace tool environment with
   npm, the .NET SDK and both credential providers available before any
   authenticated application package installation. Verify provider discovery
   as the workspace development user.
7. Report helper installation and feed authorization separately. If sign-in
   or token refresh is required, report the explicit authentication steps;
   do not claim private feeds are accessible merely because tools exist.

Rerunning after a restart or partial installation inspects existing state and
continues without recreating distributions or deleting data. Installation
inputs are explicit; a native installer's unconfigured download defaults are
not a fallback.

### Credential-helper provisioning

| Component | Installation location | Responsibility |
|---|---|---|
| Azure Artifacts Credential Provider | Workspace development user's NuGet plugin/tool discovery location | Acquire/cache credentials for workspace NuGet operations |
| `@microsoft/artifacts-npm-credprovider` | Workspace global npm tool location | Acquire/refresh npm credentials before application package installation |

Helper versions and integrity checks are repository-owned pins. Bootstrap
download inputs belong directly in `sources.conf`, not another external
source file. Helper provisioning must work before private-feed authorization;
do not require an unauthenticated private feed to install its own
authentication helper or silently switch to an unconfigured public feed.
Validate installation inputs, expected executable packaging and runtime
requirements before provisioning.
The npm provider is installed from the explicitly configured
`NPM_CREDENTIAL_PROVIDER_REGISTRY_URI` AzureArtifacts bootstrap registry;
application packages continue using the registry in the external `.npmrc`.
The NuGet provider uses `NUGET_CREDENTIAL_PROVIDER_BASE_URI`.
The .NET SDK uses the latest approved stable .NET 10 version, pinned in the
repository rather than selected silently during every startup.

The installer prepares tools, not application startup or database changes.
Rerunning reuses compatible helper installations and preserves user-edited
NuGet/npm files and credential caches. Authentication runs as the normal
Windows/workspace development user, not the elevated installer account.

## Four script responsibilities

| Script pair | Responsibility |
|---|---|
| `install-prerequisites.ps1` / `.sh` | Explicit `--install` Docker and workspace tool/provider provisioning; Windows additionally provisions WSL and its minimal managed runtime/controller |
| `start-environment.ps1` / `.sh` | Complete non-destructive startup: check prerequisites, prepare configuration, build/reuse images, start services, restore packages, apply migrations, start API/frontend, verify readiness |
| `smoke-test.ps1` / `.sh` | Check existing workspace tools and dependency connectivity; no installation, service startup or database reset |
| `reset-and-seed.ps1` / `.sh` | Separate destructive database reset and representative seeding; requires `--confirm` |

All four have Windows entry points. The smoke-test entry must dispatch into
workspace; checking SDKs on Windows or the WSL host would test the wrong layer.

Startup runs in the foreground by default. Ctrl+C stops its API/frontend,
leaving database/storage containers and data intact. Explicit `--detach`
leaves application servers running after startup exits. Failures clean up
newly started servers without stopping unrelated processes. Routine startup
applies migrations; it never silently resets data.

## Application startup sequence

1. Load the project manifest and validate the inputs needed for the selected
   mode. On Windows, dispatch to the existing project-managed WSL 2 runtime.
2. Check the selected host runtime, Docker Engine, Compose and Buildx. Missing prerequisites
   produce an error directing the user to the separate installer.
3. Create missing local application configuration without overwriting
   existing files. Resolve repository-pinned image/tool versions and the
   manifest-selected sources.
4. Build or reuse the local workspace image and start workspace, PostgreSQL
   and Azurite. Wait for service health before continuing.
5. Run workspace smoke checks. Restore backend packages through NuGet and
   frontend packages through pnpm, using the referenced native configurations.
6. In live mode, verify container-side Azure sign-in and deployment readiness.
   Apply database migrations without resetting application data.
7. Start API/frontend, wait for their readiness endpoints, and return their
   addresses. Retain ownership information for cleanup.
8. Remain attached until interrupted, unless `--detach` was requested.

The workspace image is built and reused locally; no project-image publishing
or prebuilt project-image registry dependency is introduced. `--no-build`
requires an existing compatible workspace image and does not skip package
restore, migrations or readiness checks.

## Failure and lifecycle behavior

Any prerequisite, source, restore, migration or readiness failure returns a
nonzero exit status and identifies the failed step. Do not continue to the
next step or report success with missing dependencies.

Cleanup removes temporary credentials and only the servers started or owned
by that invocation. It does not reset data, remove distributions, or terminate
unrelated processes. A foreground interrupt propagates through the Windows
launcher to the shared Linux command so the same cleanup runs on both hosts.
Detached success releases the launcher while retaining the application
servers; detached startup failure still performs cleanup.

WSL runtime lifetime is separate from application-process ownership.
The controller must keep the Docker host available after foreground cleanup
or detached startup without keeping an Ubuntu terminal open. Runtime shutdown
must be explicit and must preserve Docker data. Merely importing a smaller
root filesystem does not solve WSL idle shutdown; real host-lifetime tests
are mandatory.

## Source configuration

The manifest selects configuration; the native tools interpret sources and
download packages. NuGet restores application packages and installs the pinned
EF tool through the same external `NuGet.Config`. pnpm reads the external
`.npmrc`. Scripts do not derive NuGet endpoints or retrieve EF packages
through a custom HTTP implementation.

The checked-in project `sources.conf` is the active manifest. It references
only external `NuGet.Config` and `.npmrc` files by absolute path. All other
source values are stored directly in the manifest. There are no required
separate `--nuget-config` or `--npm-config` parameters. The manifest is checked
into the repository;
actual native configuration files and credentials remain outside it.

Manifest entries for package managers and image registries:

```text
NUGET_CONFIG=D:\ItemOrganizerConfig\NuGet.Config
NPM_CONFIG=D:\ItemOrganizerConfig\.npmrc
UBUNTU_APT_ARCHIVE_URI=https://archive.ubuntu.com/ubuntu/
UBUNTU_APT_SECURITY_URI=https://security.ubuntu.com/ubuntu/
UBUNTU_APT_PORTS_URI=https://ports.ubuntu.com/ubuntu-ports/
WORKSPACE_APT_URI=https://deb.debian.org/debian
WORKSPACE_APT_SECURITY_URI=https://deb.debian.org/debian-security
DOCKER_APT_URI=https://download.docker.com/linux/ubuntu
AZURE_CLI_APT_URI=https://packages.microsoft.com/repos/azure-cli/
DOCKER_SIGNING_KEY_URI=https://download.docker.com/linux/ubuntu/gpg
AZURE_CLI_SIGNING_KEY_URI=https://packages.microsoft.com/keys/microsoft.asc
WORKSPACE_REGISTRY=mcr.microsoft.com
POSTGRES_REGISTRY=docker.io
AZURITE_REGISTRY=mcr.microsoft.com
```

This is an excerpt. Installation and standalone archive inputs are also
explicit entries in the project manifest. Each operation validates its
required inputs before performing downloads or host/application changes.

Native configuration references point to files, not endpoint names. Registry
entries identify Docker registry hosts; repository-owned image names and
versions determine which images Docker pulls. NuGet/npm feed URLs belong in
their external native files. apt repository URIs, signing-key URIs and all
installer/archive sources belong directly in the manifest. No other external
source configuration files are accepted.

The installer/build generates native apt configuration from the manifest.
Suites, components, architectures and local signing-key paths follow the
host release or pinned workspace image; source changes do not change these
platform selections. Use Ubuntu archive/security sources for amd64 and the
ports source for arm64. Provision Docker/Microsoft keys from their configured
URIs before apt uses the corresponding local `Signed-By` paths.
Only configured apt repositories participate in project installation; do not
fall back to inherited feeds. Generating apt configuration does not replace
apt's metadata, dependency, authentication or download handling.

| Input | Source/download mechanism |
|---|---|
| Application NuGet packages and EF tool | Native external `NuGet.Config`; `dotnet restore` and `dotnet tool install` select/download packages |
| Frontend packages | Native external `.npmrc`; pnpm handles registry metadata and packages |
| Ubuntu/Debian packages, Docker installation, Azure CLI | Manifest repository/key URIs generate native apt configuration; apt handles packages |
| Container images | Docker handles pulls from configured registries using repository-pinned image names/versions |
| WSL/minimal runtime setup | Supported WSL installation/import and managed-runtime packaging using explicit pinned manifest inputs |
| Standalone SDK/Bicep/browser inputs | Supported installers with configurable sources when available; otherwise a simple pinned-file download, not a custom package resolver |

For example, the external `NuGet.Config` could contain this public-only source:

```xml
<configuration>
  <packageSources>
    <clear />
    <add key="nuget.org" value="https://api.nuget.org/v3/index.json" />
  </packageSources>
</configuration>
```

The external `.npmrc` could contain:

```ini
registry=https://registry.npmjs.org/
strict-ssl=true
```

These examples contain no credentials. Developers configure their environment's
approved sources in the external files.

NuGet/npm examples in [docs/source-examples](../source-examples/README.md)
contain public sources only and must be explicitly copied and configured
outside the checkout. There is no separate manifest example. Runtime selection
never falls back to an example, hardcoded service, inherited environment override or
unconfigured source after a download/authentication failure.

Keep artifact versions pinned in the repository. Changing source configuration
must not silently change versions. Let package managers handle metadata,
dependencies, authentication and downloads. Native feed metadata and redirects
still require approved proxy/network policy; URL syntax alone is not source
allowlisting.

## Credentials and Azure authentication

Public feeds normally need no credentials. Private feeds may use credentials
in their native configuration or a supported external credential mechanism.
Any credential-bearing file must be protected and outside the repository.
The manifest contains source values and NuGet/npm paths, never passwords or
tokens. Credentials for other sources use supported external authentication
files, separate from source selection. Package-token prompts
and secret command arguments are not part of setup.

Use appropriate file-based secret handling for builds and containers.
Credentials must not enter `.env`, logs, image layers or build arguments.
Remove transferred temporary credential inputs on success and failure.
Windows source paths must be translated without weakening Linux credential
permission checks; Linux-native credential paths remain usable from Windows.

### Package-feed authentication

NuGet uses the workspace-installed Azure Artifacts Credential Provider.
Initial authorization is an explicit interactive NuGet operation using the
mounted external `NuGet.Config`. Browser/device-code sign-in must work with
the host browser and the account authorized for the feed; Windows sign-in
and Windows credential caches do not automatically authenticate Linux.
Subsequent operations use the provider's cache until authorization expires.
Protect caches under the workspace development user, outside image layers;
do not rely on an unprotected Linux MSAL cache fallback.

On both platforms, `artifacts-npm-credprovider` runs inside workspace before
pnpm installation. Pass the transferred `.npmrc` using `--config-file`;
set `NPM_CONFIG_USERCONFIG` to that same private temporary file so credentials
are not written into an unrelated user configuration. Original external
files remain unchanged. The project restore script invokes the provider
before installation, not as a preinstall lifecycle hook that runs too late.

Explicit `--authenticate` allows browser/device-code authorization and token
refresh. Ordinary startup validates existing npm authorization using
`--validate-only` and reports missing/expired authorization without sign-in.
NuGet also receives `--interactive` only for explicit authentication.
Both providers disable unprotected MSAL disk-cache fallback and Linux broker
authentication in the headless workspace; session caches use private
development-user permissions. Credential providers are package-specific:
NuGet's plugin alone does not configure npm.
Normal startup does not install helpers or prompt for package tokens.

Validate authentication with real native NuGet and npm/pnpm package metadata
requests or restores inside workspace. Check reported feed errors as well
as process exit status: a package search can exit zero while reporting a
source failure. HTTP 401/403, token expiry, insufficient feed permissions
and TLS/proxy failures must be distinguished. Neither login nor helper
installation bypasses certificate validation or grants feed permissions.

### Azure resource authentication

Azure resource sign-in is separate from package/download authentication.
Live startup may use container-side Azure device-code browser login.
Authentication may survive stop/start of the same container, subject to
expiry, but is not baked into an image or persisted across recreation.

Mock AI is the startup default. Live AI requires explicit mode selection,
Azure authentication and deployment-readiness checks, and a clear warning
that photos are sent to Azure OpenAI and usage charges apply. Explicit
review remains mandatory in either mode.

## Command interface

`sources.conf` contains package/download source inputs, not AI runtime settings.
Live startup accepts `--ai-config /path/to/ai.conf` using the shared `.conf`
reader and explicit path translation on Windows. The file supports `ENDPOINT`,
`DEPLOYMENT_NAME`, `RESOURCE_NAME`, `RESOURCE_GROUP` and optional `TENANT_ID`.
Corresponding CLI arguments override file values; flag-only live startup
remains supported. No AI config is loaded implicitly, and `--ai-config` is
rejected in mock mode. Unknown/duplicate keys, empty entries, invalid values and
missing required merged settings fail before Docker work. Configuration is data,
never executable shell code. Credentials do not belong in this file.

Check in `ai.conf.example`, not environment-specific `ai.conf` files.

From PowerShell 7 on Windows:

```powershell
pwsh -NoProfile -File .\scripts\linux_containers\install-prerequisites.ps1 --install --sources .\sources.conf
.\scripts\linux_containers\start-environment.ps1 --sources .\sources.conf --mode mock
.\scripts\linux_containers\smoke-test.ps1
.\scripts\linux_containers\reset-and-seed.ps1 --confirm
```

From native Ubuntu:

```bash
sudo bash scripts/linux_containers/install-prerequisites.sh --install --sources ./sources.conf
bash scripts/linux_containers/start-environment.sh --sources ./sources.conf --mode mock
bash scripts/linux_containers/smoke-test.sh --host
bash scripts/linux_containers/reset-and-seed.sh --confirm
```

The native Ubuntu installer requires appropriate administrator invocation,
such as `sudo`; normal startup does not. Windows installation may request
Windows elevation only during opt-in setup; it must not prompt for an Ubuntu
account or password. Application startup supports `--no-build` to reuse
the local workspace image and `--detach` for explicit background operation.

## Acceptance gates

- Test all four exact Windows commands and native Ubuntu counterparts, path
  translation, spaces/literal arguments, exit codes and prerequisite failures.
- Validate opt-in provisioning, compatible managed-runtime reuse, preservation
  of personal distributions, restart/resume, administrator boundaries and no silent
  host changes during normal startup.
- Verify native source configuration, credentials, pinned versions, missing
  inputs, unavailable sources and absence of unconfigured fallback.
- Verify pinned helper installation and rerun behavior, workspace npm/.NET
  and both provider discovery, without installing host SDKs or npm.
- Validate authorized private-feed access from workspace, first sign-in,
  expired-token refresh, Windows npm-file transfer and protected cache/file
  handling. Test denied permissions, HTTP 401/403 and TLS/proxy failures
  without exposing credentials or treating a zero exit code as sufficient.
- On both supported platforms, verify clean-checkout builds, healthy services,
  restores, migrations, non-destructive startup and browser access.
- Verify real Ctrl+C/process cleanup, detached operation, ownership and
  secret cleanup, including failure/interruption cases.
- On Windows with no Ubuntu installed and no Linux terminal open, verify
  Docker remains responsive after launchers exit and WSL's normal idle period
  passes. Verify runtime-controller reuse, recovery and explicit shutdown.
- Validate live Azure login/deployment checks and stop/restart versus
  recreation authentication separately with authorized Azure access.

Passing mocked dispatch or syntax checks does not satisfy runtime acceptance.
