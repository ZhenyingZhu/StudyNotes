#!/usr/bin/env bash

set +x
set -euo pipefail

declare -A sources=()
docker_command=(docker)

fail() {
  printf 'Error: %s\n' "$*" >&2
  return 1
}

run() {
  local step="$1" recovery="$2"
  shift 2
  echo "> ${step}"
  if "$@"; then
    return 0
  else
    local status=$?
    printf '%s failed (exit %s).\nRecovery: %s\n' "$step" "$status" "$recovery" >&2
    return "$status"
  fi
}

read_settings() {
  local path="$1" name="$2" line key value number=0
  local -n settings="$name"
  settings=()
  [[ -r "$path" && -f "$path" ]] || { fail "Configuration file is unreadable."; return 1; }
  while IFS= read -r line || [[ -n "$line" ]]; do
    number=$((number + 1))
    line="${line%$'\r'}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" =~ ^[A-Z][A-Z0-9_]*= ]] ||
      { fail "Invalid configuration entry at line ${number}; use unquoted KEY=value."; return 1; }
    key="${line%%=*}"
    value="${line#*=}"
    [[ -n "$value" && ! -v "settings[$key]" ]] ||
      { fail "Empty or duplicate configuration key at line ${number}."; return 1; }
    settings["$key"]="$value"
  done < "$path"
}

validate_ai_value() {
  local key="$1" value="$2"
  case "$key" in
    ENDPOINT)
      [[ "$value" =~ ^https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?(/[^[:space:]@\?\#\\]*)?$ ]] ||
        { fail "AI ENDPOINT requires an HTTPS URI without credentials, query or fragment."; return 1; } ;;
    DEPLOYMENT_NAME|RESOURCE_NAME|RESOURCE_GROUP|TENANT_ID)
      [[ -n "$value" && "$value" != -* && "$value" != *[[:space:]]* ]] ||
        { fail "AI ${key} requires a nonempty identifier without whitespace or a leading hyphen."; return 1; } ;;
    *) fail "Unknown AI configuration key ${key}."; return 1 ;;
  esac
}

load_sources() {
  local key value port
  read_settings "$1" sources || return 1
  for key in "${!sources[@]}"; do
    case "$key" in
      NUGET_CONFIG|NPM_CONFIG)
        value="${sources[$key]}"
        if [[ "$value" =~ ^[A-Za-z]:\\ ]]; then
          command -v wslpath >/dev/null ||
            { fail "Windows configuration paths require WSL; use absolute Linux paths on native Ubuntu."; return 1; }
          value="$(wslpath -a -u "$value")" || return 1
        fi
        [[ "$value" == /* ]] || { fail "${key} requires an absolute file path."; return 1; }
        sources["$key"]="$value"
        continue ;;
      WORKSPACE_REGISTRY|POSTGRES_REGISTRY|AZURITE_REGISTRY) ;;
      UBUNTU_APT_ARCHIVE_URI|UBUNTU_APT_SECURITY_URI|UBUNTU_APT_PORTS_URI|WORKSPACE_APT_URI|WORKSPACE_APT_SECURITY_URI|DOCKER_APT_URI|AZURE_CLI_APT_URI|DOCKER_SIGNING_KEY_URI|AZURE_CLI_SIGNING_KEY_URI|WSL_RELEASE_BASE_URI|UBUNTU_WSL_BASE_URI|UBUNTU_WSL_ARM64_BASE_URI|DOTNET_INSTALL_SCRIPT_URI|DOTNET_INSTALL_FEED_URI|BICEP_RELEASE_BASE_URI|PLAYWRIGHT_DOWNLOAD_HOST|NUGET_CREDENTIAL_PROVIDER_BASE_URI|NPM_CREDENTIAL_PROVIDER_REGISTRY_URI)
        value="${sources[$key]}"
        [[ "$value" =~ ^https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?(/[^[:space:]@\?\#\\]*)?$ ]] ||
          { fail "${key} requires an HTTPS URI without credentials, query or fragment."; return 1; }
        continue ;;
      *) fail "Unknown source key ${key}."; return 1 ;;
    esac
    value="${sources[$key],,}"
    [[ "$value" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*(:[0-9]{1,5})?$ ]] ||
      { fail "Registry ${key} requires a host only."; return 1; }
    if [[ "$value" == *:* ]]; then
      port="${value##*:}"
      (( 10#$port > 0 && 10#$port <= 65535 )) ||
        { fail "Registry ${key} has an invalid port."; return 1; }
    fi
    sources["$key"]="$value"
  done
}

source_address() {
  local key="$1" version="${2:-}" architecture="${3:-}" host path
  require_sources "$key" || return 1
  host="${sources[$key]}"
  case "$key" in
    WORKSPACE_REGISTRY)
      printf '%s/devcontainers/javascript-node:1-22-bookworm@sha256:0d29e5fdc64f8397cd502223e0c4679f1e60877ca0fd2db4f2e2e0028e4271af\n' "$host"; return ;;
    POSTGRES_REGISTRY) printf '%s/library/postgres:18.0-bookworm\n' "$host"; return ;;
    AZURITE_REGISTRY) printf '%s/azure-storage/azurite:3.35.0\n' "$host"; return ;;
    BICEP_RELEASE_BASE_URI|NUGET_CREDENTIAL_PROVIDER_BASE_URI)
      [[ "$version" =~ ^v?[0-9]+(\.[0-9]+)+$ ]] ||
        { fail "Missing or invalid artifact version for ${key}."; return 1; }
      case "$architecture" in
        amd64) architecture=x64 ;;
        arm64) ;;
        *) fail "Unsupported artifact architecture."; return 1 ;;
      esac
      case "$key" in
        BICEP_RELEASE_BASE_URI) path="v${version#v}/bicep-linux-$architecture" ;;
        NUGET_CREDENTIAL_PROVIDER_BASE_URI)
          path="v${version#v}/Microsoft.linux-$architecture.Brokerless.NuGet.CredentialProvider.tar.gz" ;;
      esac
      printf '%s/%s\n' "${host%/}" "$path"; return ;;
    NUGET_CONFIG|NPM_CONFIG) fail "Native package configuration is a file, not a download address."; return 1 ;;
    *) printf '%s\n' "$host"; return ;;
  esac
  printf '%s/%s\n' "${host%/}" "$path"
}

require_sources() {
  local key
  for key in "$@"; do
    [[ -n "${sources[$key]:-}" ]] ||
      { fail "Missing source key ${key}; no fallback is configured."; return 1; }
  done
}

external_file() {
  local path
  path="$(realpath -- "$1")"
  [[ -f "$path" && -r "$path" ]] || { fail "External file is missing or unreadable."; return 1; }
  [[ "$path" != "$repository_root" && "$path" != "$repository_root/"* ]] ||
    { fail "Source and credential files must be outside the Git repository."; return 1; }
  printf '%s\n' "$path"
}

protected_file() {
  local path mode
  path="$(external_file "$1")"
  if [[ "$path" == /mnt/[a-z]/* ]]; then
    command -v pwsh.exe >/dev/null ||
      { fail "Windows file access checks require PowerShell 7 (pwsh.exe) on the WSL PATH."; return 1; }
    local checker
    checker="$(wslpath -w "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")/check-file-access.ps1")"
    pwsh.exe -NoProfile -NonInteractive -File "$checker" -Path "$(wslpath -w "$path")" >/dev/null ||
      { fail "Windows credential-file access is not protected; run the opt-in installer or correct its ACL."; return 1; }
    printf '%s\n' "$path"
    return 0
  fi
  mode="$(stat -c '%a' -- "$path")"
  (( (8#$mode & 077) == 0 )) ||
    { fail "Credential files must not be readable or writable by group/others; use chmod 600."; return 1; }
  printf '%s\n' "$path"
}

repository_root_for() {
  local directory="$1"
  while [[ "$directory" != / ]]; do
    if [[ -e "$directory/.git" ]]; then printf '%s\n' "$directory"; return 0; fi
    directory="$(dirname "$directory")"
  done
  fail "Run from a Git checkout so external-file boundaries can be verified."
}

require_ubuntu() {
  [[ "$(uname -s)" == Linux ]] ||
    { fail "Run this script in native Ubuntu or Ubuntu inside WSL 2, not Windows PowerShell."; return 1; }
  grep -qx 'ID=ubuntu' /etc/os-release ||
    { fail "The supported development host is Ubuntu."; return 1; }
}

docker_cmd() { "${docker_command[@]}" "$@"; }
compose() { docker_cmd compose "$@"; }

check_engine() {
  local server
  command -v docker >/dev/null || { fail "Docker CLI is missing; request administrator setup."; return 1; }
  server="$(docker_cmd info --format '{{.OperatingSystem}}|{{.OSType}}')" ||
    { fail "Cannot connect to Docker Engine; ask the administrator to start it and approve your access."; return 1; }
  [[ "$server" == *'|linux' && "$server" != *'Docker Desktop'* ]] ||
    { fail "Use standalone Linux Docker Engine, not Docker Desktop or Windows containers."; return 1; }
  run "Checking Compose v2" "Install the Compose v2 plugin through approved administrator setup." compose version
  run "Checking Buildx" "Install the Buildx plugin through approved administrator setup." docker_cmd buildx version
}

download() (
  local key="$1" output="$2" auth="${3:-}" address partial attempt status
  local -a arguments=(--fail --silent --show-error --location --proto '=https' --proto-redir '=https'
    --connect-timeout 30 --retry 3 --retry-delay 2 --continue-at -)
  address="$(source_address "$key" "${4:-}" "${5:-}")" || return 1
  [[ -z "$auth" ]] || arguments+=(--netrc-file "$auth")
  partial="$(mktemp "${output}.XXXXXX")" || return 1
  trap 'rm -f -- "$partial"' EXIT
  printf 'Downloading %s\n' "$key" >&2
  for attempt in {1..4}; do
    if curl "${arguments[@]}" "$address" --output "$partial"; then
      chmod 644 "$partial" || return 1
      mv -f -- "$partial" "$output" || return 1
      return 0
    else
      status=$?
    fi
    case "$status" in
      18|52|56)
        (( attempt < 4 )) || return "$status"
        printf 'Resuming interrupted download of %s (attempt %s/4)\n' "$key" "$((attempt + 1))" >&2
        sleep 2 ;;
      *) return "$status" ;;
    esac
  done
)

prepare_browser() (
  require_sources PLAYWRIGHT_DOWNLOAD_HOST
  PLAYWRIGHT_DOWNLOAD_HOST="${sources[PLAYWRIGHT_DOWNLOAD_HOST]}" \
    pnpm exec playwright install chromium
)

restore_packages() (
  local source_path="$1" nuget_config="$2" npm_config="$3" browser="$4" interactive="${5:-false}"
  umask 077
  load_sources "$source_path"
  [[ -r "$nuget_config" && -r "$npm_config" ]] ||
    { fail "Transferred native NuGet/npm configuration files are unreadable."; exit 1; }
  unset NPM_CONFIG_REGISTRY npm_config_registry NPM_CONFIG_USERCONFIG npm_config_userconfig
  unset NPM_CONFIG_STRICT_SSL npm_config_strict_ssl
  unset RestoreSources RestoreAdditionalProjectSources NODE_TLS_REJECT_UNAUTHORIZED
  local -a login=()
  [[ "$interactive" != true ]] || login=(--interactive)
  run "Backend package restore" "Authenticate with the workspace NuGet provider or fix the external NuGet.Config and TLS trust." \
    dotnet restore ItemOrganizer.sln --configfile "$nuget_config" --nologo "${login[@]}"
  local tools="$HOME/.dotnet/tools"
  if [[ -x "$tools/dotnet-ef" ]]; then
    run "Updating pinned EF tool" "Check NuGet authorization and tool version." \
      dotnet tool update --tool-path "$tools" dotnet-ef --version "$DOTNET_EF_VERSION" --configfile "$nuget_config" "${login[@]}"
  else
    run "Installing pinned EF tool" "Check NuGet authorization and tool version." \
      dotnet tool install --tool-path "$tools" dotnet-ef --version "$DOTNET_EF_VERSION" --configfile "$nuget_config" "${login[@]}"
  fi
  (
    cd web
    [[ ! -f .npmrc ]] || { fail "web/.npmrc conflicts with the explicitly selected external npm configuration."; exit 1; }
    export NPM_CONFIG_USERCONFIG="$npm_config"
    export npm_config_strict_ssl=true
    local -a authentication=()
    [[ "$interactive" == true ]] || authentication=(--validate-only)
    local azure_feed
    azure_feed="$(npm config list --json | python3 -c '
import json, sys
from urllib.parse import urlparse
settings = json.load(sys.stdin)
hosts = [urlparse(value).hostname or "" for key, value in settings.items()
         if (key == "registry" or key.endswith(":registry")) and isinstance(value, str)]
print("true" if any(host == "pkgs.dev.azure.com" or host.endswith(".pkgs.visualstudio.com")
                    for host in hosts) else "false")
')" || { fail "Could not inspect the effective npm registry configuration."; exit 1; }
    if [[ "$azure_feed" == true ]]; then
      run "Authenticating the configured Azure Artifacts npm feed" "Run startup with --authenticate to sign in, or refresh the protected npm credentials." \
        artifacts-npm-credprovider --config-file "$npm_config" "${authentication[@]}"
    fi
    run "Frontend package restore" "Check the configured npm source, credential file and container certificate trust." \
      pnpm install \
        --frozen-lockfile --ignore-scripts --store-dir "$HOME/.local/share/pnpm/store"
    [[ "$browser" == false ]] || prepare_browser
  )
)

stop_owned_servers() {
  local token="$1" directory="${2:-/tmp/itemorganizer}" name pid ticks current attempt
  [[ -f "$directory/owner" && "$(cat "$directory/owner")" == "$token" ]] || return 0
  for name in frontend api; do
    [[ -f "$directory/$name.pid" ]] || continue
    read -r pid ticks < "$directory/$name.pid"
    [[ "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 && "$ticks" =~ ^[0-9]+$ ]] ||
      { fail "Invalid managed server PID record."; return 1; }
    if [[ -r "/proc/$pid/stat" ]]; then
      current="$(awk '{print $22}' "/proc/$pid/stat")"
      if [[ "$current" == "$ticks" ]] && kill -0 -- "-$pid" 2>/dev/null; then
        kill -TERM -- "-$pid"
        for attempt in {1..50}; do
          kill -0 -- "-$pid" 2>/dev/null || break
          sleep 0.1
        done
        if kill -0 -- "-$pid" 2>/dev/null; then kill -KILL -- "-$pid"; fi
      fi
    fi
    rm -f -- "$directory/$name.pid"
  done
  rm -f -- "$directory/owner" "$directory/signature"
}

stop_launcher() {
  local token="$1" directory="/tmp/$1" pid ticks current attempt
  [[ "$token" == itemorganizer-config.* && "$token" != */* ]] ||
    { fail "Invalid launcher ownership token."; return 1; }
  if [[ -d "$directory" ]]; then
    touch "$directory/cancelled"
    if [[ -f "$directory/launcher.pid" ]]; then
      read -r pid ticks < "$directory/launcher.pid"
      [[ "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 && "$ticks" =~ ^[0-9]+$ ]] ||
        { fail "Invalid launcher PID record."; return 1; }
      if [[ -r "/proc/$pid/stat" ]]; then
        current="$(awk '{print $22}' "/proc/$pid/stat")"
        if [[ "$current" == "$ticks" ]] && kill -0 "$pid" 2>/dev/null; then
          kill -TERM "$pid"
          for attempt in {1..50}; do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.1
          done
        fi
      fi
    fi
  fi
  stop_owned_servers "$token"
}

wait_for_url() {
  local name="$1" url="$2" pid="$3" log="$4" deadline=$((SECONDS + 120))
  while ((SECONDS < deadline)); do
    if curl --fail --silent --show-error --max-time 2 "$url" >/dev/null 2>&1; then
      echo "${name} is ready."
      return 0
    fi
    if ! kill -0 "$pid" 2>/dev/null; then
      tail -n 50 "$log" >&2
      fail "${name} exited before becoming ready."
      return 1
    fi
    sleep 1
  done
  tail -n 50 "$log" >&2
  fail "${name} did not become ready within 120 seconds."
}

launch_applications() (
  local mode="$1" detached="$2" token="$3" endpoint="$4" deployment="$5"
  local directory="/tmp/itemorganizer" control="/tmp/$token" signature api_pid frontend_pid keep_running=false
  [[ -d "$control" && ! -f "$control/cancelled" ]] || { fail "Startup was cancelled."; exit 1; }
  local launcher_pid="$BASHPID"
  printf '%s %s\n' "$launcher_pid" "$(awk '{print $22}' "/proc/$launcher_pid/stat")" > "$control/launcher.pid"
  cleanup_launch() {
    if [[ "$keep_running" == false ]]; then stop_owned_servers "$token"; fi
    rm -f -- "$control/launcher.pid"
  }
  trap cleanup_launch EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  [[ ! -f "$control/cancelled" ]] || { fail "Startup was cancelled."; exit 1; }
  mkdir -p "$directory"
  exec 9>"$directory/start.lock"
  flock -n 9 || { fail "Another foreground startup owns the application servers."; exit 1; }
  signature="$(printf '%s\n' "$mode" "$endpoint" "$deployment" | sha256sum | cut -d ' ' -f 1)"
  if curl --fail --silent --max-time 2 http://localhost:5000/api/v1/health/ready >/dev/null 2>&1 ||
     curl --fail --silent --max-time 2 http://localhost:5173/ >/dev/null 2>&1; then
    [[ -f "$directory/signature" && "$(cat "$directory/signature")" == "$signature" &&
       -f "$directory/api.pid" && -f "$directory/frontend.pid" ]] ||
      { fail "Servers already run with another configuration; use docker compose stop before switching."; exit 1; }
    read -r api_pid _ < "$directory/api.pid"
    read -r frontend_pid _ < "$directory/frontend.pid"
  else
    printf '%s\n' "$token" > "$directory/owner"
    printf '%s\n' "$signature" > "$directory/signature"
    local provider=deterministic model=deterministic-mock
    if [[ "$mode" == live ]]; then provider=azure-openai; model="$deployment"; fi
    nohup setsid env "ASPNETCORE_URLS=http://0.0.0.0:5000" \
      "Analysis__Provider=$provider" "Analysis__Model=$model" "AzureOpenAI__Endpoint=$endpoint" \
      dotnet run --project src/ItemOrganizer.Api --no-restore > "$directory/api.log" 2>&1 </dev/null 9>&- &
    api_pid=$!
    printf '%s %s\n' "$api_pid" "$(awk '{print $22}' "/proc/$api_pid/stat")" > "$directory/api.pid"
    nohup setsid pnpm -C web dev > "$directory/frontend.log" 2>&1 </dev/null 9>&- &
    frontend_pid=$!
    printf '%s %s\n' "$frontend_pid" "$(awk '{print $22}' "/proc/$frontend_pid/stat")" > "$directory/frontend.pid"
  fi
  printf '%s\n' "$token" > "$directory/owner"
  wait_for_url API http://localhost:5000/api/v1/health/ready "$api_pid" "$directory/api.log"
  wait_for_url Frontend http://localhost:5173/ "$frontend_pid" "$directory/frontend.log"
  echo "Item Organizer (${mode}) is ready at http://localhost:5173."
  if [[ "$detached" == true ]]; then
    keep_running=true
    echo "Servers remain running. Use docker compose stop to stop the local services."
    exit 0
  fi
  echo "Press Ctrl+C to stop the API and frontend; database/storage containers remain running."
  while kill -0 "$api_pid" 2>/dev/null && kill -0 "$frontend_pid" 2>/dev/null; do sleep 1 9>&-; done
  fail "A development server exited unexpectedly; inspect /tmp/itemorganizer/*.log in workspace."
)

check_live() {
  local validate="$1" tenant="$2" resource="$3" group="$4" deployment="$5" state
  if ! compose exec -T workspace az account show --only-show-errors --output none; then
    [[ "$validate" == false ]] ||
      { fail "Workspace Azure CLI session is missing; validation does not sign in. Use normal live startup."; return 1; }
    local -a login=(compose exec -T -e AZURE_CORE_LOGIN_EXPERIENCE_V2=off workspace az login --use-device-code --output none)
    [[ -z "$tenant" ]] || login+=(--tenant "$tenant")
    run "Container Azure device-code login" "Complete browser sign-in with access to the configured Azure resource." "${login[@]}"
    run "Checking Azure login result" "Sign in inside workspace, not on the host." \
      compose exec -T workspace az account show --only-show-errors --output none
  fi
  state="$(compose exec -T workspace az cognitiveservices account deployment show \
    --name "$resource" --resource-group "$group" --deployment-name "$deployment" \
    --only-show-errors --query properties.provisioningState --output tsv)" ||
    { fail "Cannot read the live deployment; check resource names, Azure subscription and permissions."; return 1; }
  [[ "${state%$'\r'}" == Succeeded ]] ||
    { fail "Live deployment is not ready; resolve its provisioning state before startup."; return 1; }
}

copy_configuration() {
  local local_path="$1" remote_path="$2"
  compose exec -T workspace sh -c 'umask 077; cat > "$1"' sh "$remote_path" < "$local_path"
}

main() (
  local script_path project_root repository_root source_path="" credential_path="" download_auth="" apt_auth=""
  local docker_config="" client_directory="" custom_ca="" mode=mock detached=false no_build=false validate=false browser=false skip_start=false prepare_workspace=false authenticate=false
  local nuget_config="" npm_config="" ai_config=""
  local tenant="" endpoint="" deployment="" resource="" group="" remote_directory="" token="" stop_on_exit=false launch_pid=""
  script_path="$(realpath -- "${BASH_SOURCE[0]}")"
  project_root="$(dirname "$(dirname "$script_path")")"
  while (($#)); do
    case "$1" in
      --sources|--ai-config|--credentials|--download-auth|--apt-auth|--docker-config|--custom-ca|--mode|--tenant-id|--endpoint|--deployment-name|--resource-name|--resource-group)
        [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || { fail "Option $1 requires a value."; exit 1; }
        case "$1" in
          --sources) source_path="$2" ;; --ai-config) ai_config="$2" ;; --credentials) credential_path="$2" ;;
          --download-auth) download_auth="$2" ;; --apt-auth) apt_auth="$2" ;;
          --docker-config) docker_config="$2" ;; --custom-ca) custom_ca="$2" ;;
          --mode) mode="$2" ;; --tenant-id) tenant="$2" ;; --endpoint) endpoint="$2" ;;
          --deployment-name) deployment="$2" ;; --resource-name) resource="$2" ;; --resource-group) group="$2" ;;
        esac
        shift 2 ;;
      --detach) detached=true; shift ;; --no-build) no_build=true; shift ;;
      --validate-only) validate=true; shift ;; --prepare-browser) browser=true; shift ;;
      --skip-application-start) skip_start=true; shift ;;
      --prepare-workspace) prepare_workspace=true; shift ;;
      --authenticate) authenticate=true; shift ;;
      --help)
        echo "Usage: bash scripts/start-environment.sh --sources ./sources.conf [--mode mock|live] [--no-build] [--detach]"
        echo "Native NuGet/npm files are selected by the manifest; --credentials is no longer supported."
        echo "Optional files: --download-auth (netrc), --apt-auth, --docker-config, --custom-ca."
        echo "Live options: --endpoint, --deployment-name, --resource-name, --resource-group, --tenant-id."
        echo "Use --ai-config /path/to/ai.conf for live settings; explicit live options override its values."
        echo "Other options: --validate-only, --prepare-browser, --skip-application-start, --authenticate."
        exit 0 ;;
      *) fail "Unknown startup option $1."; exit 1 ;;
    esac
  done
  [[ -n "$source_path" ]] || { fail "--sources is required; no default sources are used."; exit 1; }
  [[ "$mode" == mock || "$mode" == live ]] || { fail "--mode must be mock or live."; exit 1; }
  if [[ -n "$ai_config" ]]; then
    [[ "$mode" == live ]] || { fail "--ai-config requires --mode live."; exit 1; }
    local -A ai_settings=()
    local ai_key
    read_settings "$ai_config" ai_settings
    for ai_key in "${!ai_settings[@]}"; do
      validate_ai_value "$ai_key" "${ai_settings[$ai_key]}"
    done
    endpoint="${endpoint:-${ai_settings[ENDPOINT]:-}}"
    deployment="${deployment:-${ai_settings[DEPLOYMENT_NAME]:-}}"
    resource="${resource:-${ai_settings[RESOURCE_NAME]:-}}"
    group="${group:-${ai_settings[RESOURCE_GROUP]:-}}"
    tenant="${tenant:-${ai_settings[TENANT_ID]:-}}"
  fi
  if [[ "$mode" == live ]]; then
    [[ -n "$endpoint" && -n "$deployment" && -n "$resource" && -n "$group" ]] ||
      { fail "Live mode requires ENDPOINT, DEPLOYMENT_NAME, RESOURCE_NAME and RESOURCE_GROUP through --ai-config or the corresponding CLI options."; exit 1; }
    validate_ai_value ENDPOINT "$endpoint"
    validate_ai_value DEPLOYMENT_NAME "$deployment"
    validate_ai_value RESOURCE_NAME "$resource"
    validate_ai_value RESOURCE_GROUP "$group"
    [[ -z "$tenant" ]] || validate_ai_value TENANT_ID "$tenant"
  fi
  [[ -z "$custom_ca" || "$no_build" == false ]] ||
    { fail "--custom-ca requires an image build; do not combine it with --no-build."; exit 1; }
  require_ubuntu
  repository_root="$(repository_root_for "$project_root")"
  source_path="$(realpath -- "$source_path")"
  load_sources "$source_path"
  require_sources WORKSPACE_REGISTRY POSTGRES_REGISTRY AZURITE_REGISTRY NUGET_CONFIG NPM_CONFIG
  [[ -z "$credential_path" ]] || { fail "Use native NuGet.Config and .npmrc credentials or credential providers, not --credentials."; exit 1; }
  nuget_config="$(protected_file "${sources[NUGET_CONFIG]}")"
  npm_config="$(protected_file "${sources[NPM_CONFIG]}")"
  [[ -z "$download_auth" ]] || download_auth="$(protected_file "$download_auth")"
  [[ -z "$apt_auth" ]] || apt_auth="$(protected_file "$apt_auth")"
  [[ -z "$custom_ca" ]] || custom_ca="$(external_file "$custom_ca")"
  client_directory="$(mktemp -d /tmp/itemorganizer-client.XXXXXX)"
  trap 'rm -rf -- "$client_directory"' EXIT
  if [[ -n "$docker_config" ]]; then
    docker_config="$(realpath -- "$docker_config")"
    protected_file "$docker_config/config.json" >/dev/null
    if grep -Eq '"(credsStore|credHelpers)"[[:space:]]*:' "$docker_config/config.json"; then
      fail "Use protected file-based Docker auths, not credential-helper programs."
      exit 1
    fi
    docker_command=(docker --config "$docker_config")
  else
    docker_command=(docker --config "$client_directory")
  fi
  check_engine
  cd "$project_root"
  if [[ ! -f .env ]]; then cp .env.example .env; echo "Created .env without modifying existing configuration."; fi
  if [[ ! -f web/.env.local ]]; then cp web/.env.example web/.env.local; fi
  local key image alias
  for key in POSTGRES_REGISTRY AZURITE_REGISTRY; do
    [[ "$prepare_workspace" != true ]] || break
    image="$(source_address "$key")"
    if ! docker_cmd image inspect "$image" >/dev/null 2>&1; then
      run "Pulling configured ${key}" "Check the external image source, registry credentials and Docker certificate trust." docker_cmd pull "$image"
    fi
    case "$key" in POSTGRES_REGISTRY) alias=itemorganizer-postgres:local ;; AZURITE_REGISTRY) alias=itemorganizer-azurite:local ;; esac
    docker_cmd tag "$image" "$alias"
  done
  if [[ "$no_build" == false && "$validate" == false ]]; then
    require_sources WORKSPACE_APT_URI WORKSPACE_APT_SECURITY_URI AZURE_CLI_APT_URI AZURE_CLI_SIGNING_KEY_URI DOTNET_INSTALL_SCRIPT_URI DOTNET_INSTALL_FEED_URI BICEP_RELEASE_BASE_URI NUGET_CREDENTIAL_PROVIDER_BASE_URI NPM_CREDENTIAL_PROVIDER_REGISTRY_URI
    local build_manifest="$client_directory/build-sources.conf"
    for key in "${!sources[@]}"; do
      case "$key" in
        NUGET_CONFIG) printf 'NUGET_CONFIG=/run/secrets/NuGet.Config\n' ;;
        NPM_CONFIG) printf 'NPM_CONFIG=/run/secrets/.npmrc\n' ;;
        *) printf '%s=%s\n' "$key" "${sources[$key]}" ;;
      esac
    done > "$build_manifest"
    local -a build=(docker_cmd build --file .devcontainer/Dockerfile --tag itemorganizer-workspace:local
      --build-arg "WORKSPACE_BASE_IMAGE=$(source_address WORKSPACE_REGISTRY)"
      --build-arg "DOWNLOAD_SOURCES_HASH=$(sha256sum "$build_manifest" | cut -d ' ' -f 1)"
      --secret "id=download_sources,src=$build_manifest")
    [[ -z "$download_auth" ]] || build+=(--secret "id=download_auth,src=$download_auth")
    [[ -z "$apt_auth" ]] || build+=(--secret "id=apt_auth,src=$apt_auth")
    [[ -z "$custom_ca" ]] || build+=(--secret "id=custom_ca,src=$custom_ca")
    local line value
    for key in DOTNET_SDK_VERSION DOTNET_EF_VERSION NODE_VERSION PNPM_VERSION AZURE_CLI_VERSION BICEP_VERSION; do
      value=""
      while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        [[ "$line" != "$key="* ]] || value="${line#*=}"
      done < .env
      if [[ "$value" == \"*\" || "$value" == \'*\' ]]; then value="${value:1:${#value}-2}"; fi
      [[ "$value" =~ ^v?[0-9]+(\.[0-9]+)+$ ]] ||
        { fail "Missing or invalid pinned tool version ${key} in .env."; exit 1; }
      build+=(--build-arg "$key=$value")
    done
    build+=(.)
    run "Building the local workspace image" "Check configured build sources and certificate trust; no source fallback is attempted." "${build[@]}"
  fi
  run "Checking local workspace image" "Run startup without --no-build to build the workspace from configured sources." \
    docker_cmd image inspect itemorganizer-workspace:local >/dev/null
  if [[ "$prepare_workspace" == true ]]; then
    echo "Workspace image and NuGet credential provider are prepared; no applications or database changes were started."
    exit 0
  fi
  run "Validating Compose configuration" "Correct .env and the Compose configuration." compose config --quiet
  run "Starting Docker services" "Inspect docker compose ps and docker compose logs --tail 50." compose up -d --wait --no-build workspace
  run "Workspace smoke test" "Inspect tool versions and PostgreSQL/Azurite container connectivity." \
    compose exec -T workspace bash scripts/smoke-test.sh --pre-restore
  if [[ "$mode" == live ]]; then check_live "$validate" "$tenant" "$resource" "$group" "$deployment"; fi
  if [[ "$validate" == true || "$skip_start" == true ]]; then
    echo "Container prerequisites are valid; no package restore, migration or server startup was performed."
    exit 0
  fi
  remote_directory="$(compose exec -T workspace mktemp -d /tmp/itemorganizer-config.XXXXXX)"
  [[ "$remote_directory" == /tmp/itemorganizer-config.* && "$remote_directory" != *[$'\r\n ']* ]] ||
    { fail "Could not allocate a private container configuration directory."; exit 1; }
  token="${remote_directory##*/}"
  cleanup() {
    local status=$?
    trap - EXIT
    if [[ "$stop_on_exit" == true ]]; then
      if ! compose exec -T workspace bash -s -- --internal-stop "$token" < "$script_path"; then
        echo "Server cleanup failed; use docker compose stop." >&2
        status=1
      fi
    fi
    if [[ -n "$launch_pid" ]] && kill -0 "$launch_pid" 2>/dev/null; then
      kill -TERM "$launch_pid"
      if wait "$launch_pid"; then :; else echo "Stopped the startup Docker client."; fi
    fi
    if ! compose exec -T workspace sh -c 'rm -f -- "$1/sources.conf" "$1/NuGet.Config" "$1/.npmrc" "$1/download.netrc" "$1/launcher.pid" "$1/cancelled"; rmdir -- "$1"' sh "$remote_directory"; then
      echo "Temporary configuration cleanup failed; stop/remove workspace before sharing it." >&2
      status=1
    fi
    if [[ -n "$client_directory" ]]; then rm -rf -- "$client_directory"; fi
    exit "$status"
  }
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  # Container config paths differ from the host paths and must never reference Windows files.
  {
    for key in "${!sources[@]}"; do
      case "$key" in NUGET_CONFIG|NPM_CONFIG) continue ;; esac
      printf '%s=%s\n' "$key" "${sources[$key]}"
    done
    printf 'NUGET_CONFIG=%s/NuGet.Config\nNPM_CONFIG=%s/.npmrc\n' "$remote_directory" "$remote_directory"
  } | compose exec -T workspace sh -c 'umask 077; cat > "$1/sources.conf"' sh "$remote_directory"
  copy_configuration "$nuget_config" "$remote_directory/NuGet.Config"
  copy_configuration "$npm_config" "$remote_directory/.npmrc"
  compose exec -T workspace bash -s -- --internal-restore \
    "$remote_directory/sources.conf" "$remote_directory/NuGet.Config" "$remote_directory/.npmrc" "$browser" "$authenticate" < "$script_path"
  compose exec -T workspace sh -c 'rm -f -- "$1/sources.conf" "$1/NuGet.Config" "$1/.npmrc"' sh "$remote_directory"
  run "Authenticated workspace smoke test" "Inspect the pinned EF tool and workspace dependencies." \
    compose exec -T workspace bash scripts/smoke-test.sh
  run "Applying database migrations" "Check the database connection and migration error; startup does not reset data." \
    compose exec -T workspace dotnet run --project src/ItemOrganizer.Database --no-restore -- migrate
  stop_on_exit=true
  "${docker_command[@]}" compose exec -T workspace bash -s -- --internal-launch \
    "$mode" "$detached" "$token" "$endpoint" "$deployment" < "$script_path" &
  launch_pid=$!
  wait "$launch_pid"
  launch_pid=""
  if [[ "$detached" == true ]]; then stop_on_exit=false; fi
)

keep_workspace_alive() {
  cd "$(dirname "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")")"
  local container
  container="$(docker compose ps --quiet workspace)"
  [[ "$container" =~ ^[a-f0-9]{64}$ ]] ||
    { fail "Cannot keep WSL running without a running workspace container."; return 1; }
  exec docker wait "$container" >/dev/null
}

if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then
  case "${1:-}" in
    --internal-restore) shift; restore_packages "$@" ;;
    --internal-launch) shift; launch_applications "$@" ;;
    --internal-stop) shift; stop_launcher "$@" ;;
    --internal-keepalive) keep_workspace_alive ;;
    *) main "$@" ;;
  esac
fi
