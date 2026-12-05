#!/usr/bin/env bash

set -euo pipefail

project="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
temporary="$(mktemp -d)"
trap 'rm -rf -- "$temporary"' EXIT
mkdir -p "$temporary/project/scripts" "$temporary/project/web" "$temporary/project/.git" "$temporary/bin" "$temporary/external"
cp "$project/scripts/start-environment.sh" "$temporary/project/scripts/"
cp "$project/.env.example" "$temporary/project/.env"
cp "$project/web/.env.example" "$temporary/project/web/.env.local"
printf '<configuration><packageSources><clear/><add key="private" value="https://feed.example/nuget/v3/index.json"/></packageSources></configuration>\n' > "$temporary/external/NuGet.Config"
printf 'registry=https://feed.example/npm/registry/\nstrict-ssl=true\n' > "$temporary/external/.npmrc"
chmod 600 "$temporary/external/NuGet.Config" "$temporary/external/.npmrc"
cat > "$temporary/external/sources.conf" <<SOURCES
NUGET_CONFIG=$temporary/external/NuGet.Config
NPM_CONFIG=$temporary/external/.npmrc
WORKSPACE_REGISTRY=mcr.microsoft.com
POSTGRES_REGISTRY=docker.io
AZURITE_REGISTRY=mcr.microsoft.com
UBUNTU_WSL_BASE_URI=https://ubuntu.example/releases
UBUNTU_WSL_ARM64_BASE_URI=https://ubuntu.example/arm64
WORKSPACE_APT_URI=https://apt.example/debian
WORKSPACE_APT_SECURITY_URI=https://apt.example/debian-security
AZURE_CLI_APT_URI=https://apt.example/azure-cli/
AZURE_CLI_SIGNING_KEY_URI=https://keys.example/microsoft.asc
DOTNET_INSTALL_SCRIPT_URI=https://sdk.example/dotnet-install.sh
DOTNET_INSTALL_FEED_URI=https://sdk.example/dotnet
BICEP_RELEASE_BASE_URI=https://tools.example/bicep
PLAYWRIGHT_DOWNLOAD_HOST=https://browser.example/
NUGET_CREDENTIAL_PROVIDER_BASE_URI=https://tools.example/nuget-provider
NPM_CREDENTIAL_PROVIDER_REGISTRY_URI=https://tools.example/npm/
SOURCES
export TEST_CALLS="$temporary/calls" TEST_STATE="$temporary/state"
export PATH="$temporary/bin:$PATH"

cat > "$temporary/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_CALLS"
if [[ "${1:-}" == --config ]]; then shift 2; fi
case "$*" in
  'info --format '*)
    case "${TEST_SCENARIO:-}" in
      engine) echo "Simulated engine diagnostic." >&2; exit 17 ;;
      desktop) echo 'Docker Desktop|linux' ;;
      windows) echo 'Windows|windows' ;;
      *) echo 'Ubuntu|linux' ;;
    esac
    exit 0 ;;
  'compose version') [[ "${TEST_SCENARIO:-}" != compose ]] || exit 17 ;;
  'buildx version') [[ "${TEST_SCENARIO:-}" != buildx ]] || exit 17 ;;
  'image inspect itemorganizer-workspace:local') [[ "${TEST_SCENARIO:-}" != missing-image ]] || exit 17 ;;
  'image inspect '*) exit 1 ;;
  'pull '*) [[ "${TEST_SCENARIO:-}" != pull ]] || { echo 'Simulated pull diagnostic.' >&2; exit 17; } ;;
  'build '*) [[ "${TEST_SCENARIO:-}" != build ]] || exit 17 ;;
  'compose config --quiet') [[ "${TEST_SCENARIO:-}" != config ]] || exit 17 ;;
  'compose stop') [[ "${TEST_SCENARIO:-}" != stop-failure ]] || exit 17 ;;
  'compose ps --quiet workspace')
    if [[ "${TEST_SCENARIO:-}" != missing-workspace ]]; then printf '%064d\n' 1; fi
    exit 0 ;;
  'wait '*) [[ "${TEST_SCENARIO:-}" != keepalive-failure ]] || exit 17 ;;
  'compose up '*) [[ "${TEST_SCENARIO:-}" != up ]] || exit 17 ;;
  'compose exec -T workspace mktemp '*) echo '/tmp/itemorganizer-config.test'; exit 0 ;;
  *' az account show '*)
    if [[ "${TEST_SCENARIO:-}" == login-recheck ||
          ( ( "${TEST_SCENARIO:-}" == login || "${TEST_SCENARIO:-}" == login-failure ) && ! -f "$TEST_STATE" ) ||
          "${TEST_SCENARIO:-}" == no-session ]]; then exit 17; fi ;;
  *' az login --use-device-code '*)
    [[ "${TEST_SCENARIO:-}" != login-failure ]] || exit 17
    touch "$TEST_STATE" ;;
  *' az cognitiveservices '*)
    case "${TEST_SCENARIO:-}" in
      deployment) exit 17 ;; not-ready) echo Failed ;; *) echo Succeeded ;;
    esac
    exit 0 ;;
  *'--internal-restore '*)
    cat > /dev/null
    [[ "${TEST_SCENARIO:-}" != restore ]] || exit 17 ;;
  *'--internal-launch '*)
    cat > /dev/null
    if [[ "${TEST_SCENARIO:-}" == hold-launch ]]; then
      printf '%s\n' "$PPID" > "$TEST_STATE"
      while true; do sleep 0.1; done
    fi
    [[ "${TEST_SCENARIO:-}" != launch ]] || exit 17 ;;
  *'--internal-stop '*) cat > /dev/null ;;
  *'cat > '*) cat > /dev/null ;;
  *'-- migrate') [[ "${TEST_SCENARIO:-}" != migrate ]] || exit 17 ;;
esac
MOCK
chmod +x "$temporary/bin/docker"
if [[ "$(uname -s)" != Linux ]]; then
  cat > "$temporary/bin/stat" <<'MOCK'
#!/usr/bin/env bash
if [[ "$1" == -c && "$2" == %a ]]; then
  printf '%s\n' "${TEST_FILE_MODE:-600}"
else
  /usr/bin/stat "$@"
fi
MOCK
  chmod +x "$temporary/bin/stat"
  echo "NTFS mode checks are simulated; real Unix permission validation requires Ubuntu."
fi

passed=0
pass() { passed=$((passed + 1)); echo "PASS: $1"; }
assert_contains() { grep -Fq -- "$2" "$1" || { echo "Missing expected diagnostic: $2" >&2; cat "$1" >&2; exit 1; }; }
assert_absent() { if grep -Fq -- "$2" "$1"; then echo "Unexpected operation: $2" >&2; cat "$1" >&2; exit 1; fi; }

invoke() {
  : > "$TEST_CALLS"
  rm -f "$TEST_STATE"
  bash -c 'source "$1"; shift; require_ubuntu() { :; }; main "$@"' \
    bash "$temporary/project/scripts/start-environment.sh" "$@"
}

run_failure() {
  local scenario="$1" expected="$2"
  shift 2
  export TEST_SCENARIO="$scenario"
  if invoke "$@" > "$temporary/output" 2>&1; then
    echo "Unexpected success: $scenario" >&2
    exit 1
  fi
  assert_contains "$temporary/output" "$expected"
  pass "$scenario"
}

source_file="$temporary/external/sources.conf"
run_failure no-source '--sources is required' --no-build
cp "$source_file" "$temporary/project/inside.conf"
export TEST_SCENARIO=success
invoke --sources "$temporary/project/inside.conf" --no-build --validate-only > "$temporary/output" 2>&1
pass 'Project-local manifest is accepted without loading examples'
cp "$source_file" "$temporary/external/duplicate.conf"
printf 'NPM_CONFIG=unused\n' >> "$temporary/external/duplicate.conf"
run_failure duplicate 'duplicate configuration key' --sources "$temporary/external/duplicate.conf" --no-build
sed '/^NPM_CONFIG=/d' "$source_file" > "$temporary/external/missing.conf"
run_failure missing-source 'Missing source key NPM_CONFIG' --sources "$temporary/external/missing.conf" --no-build
assert_absent "$TEST_CALLS" 'pull '
for value in 'https://registry.npmjs.org/' 'mirror.example/feed' 'user:password@mirror.example' \
  'mirror.example?token=value' 'mirror.example#fragment' 'mirror.example:0' 'mirror.example:65536' \
  '-mirror.example' 'mirror..example' 'mirror.example/$(touch marker)'; do
  sed "s|^POSTGRES_REGISTRY=.*|POSTGRES_REGISTRY=$value|" "$source_file" > "$temporary/external/unsafe.conf"
  run_failure "invalid-host: $value" 'Registry POSTGRES_REGISTRY' --sources "$temporary/external/unsafe.conf"
  assert_absent "$TEST_CALLS" 'pull '
done
source "$project/scripts/start-environment.sh"
(
  external_file() { printf '%s\n' '/mnt/c/external/native config'; }
  wslpath() { printf '%s\n' "$2"; }
  pwsh.exe() { printf '%s\n' "$*" > "$temporary/acl-call"; }
  [[ "$(protected_file ignored)" == '/mnt/c/external/native config' ]]
  assert_contains "$temporary/acl-call" '-NoProfile -NonInteractive -File'
  assert_contains "$temporary/acl-call" 'check-file-access.ps1 -Path /mnt/c/external/native config'
  pwsh.exe() { return 1; }
  if protected_file ignored > "$temporary/acl-output" 2>&1; then
    echo 'Windows ACL check failure was ignored.' >&2
    exit 1
  fi
  assert_contains "$temporary/acl-output" 'Windows credential-file access is not protected'
  command() {
    if [[ "$*" == '-v pwsh.exe' ]]; then return 1; fi
    builtin command "$@"
  }
  if protected_file ignored > "$temporary/acl-output" 2>&1; then
    echo 'Missing PowerShell 7 was ignored.' >&2
    exit 1
  fi
  assert_contains "$temporary/acl-output" 'require PowerShell 7 (pwsh.exe) on the WSL PATH'
)
pass 'Windows ACL checks use PowerShell 7 and reject missing or failing hosts'
load_sources "$source_file"
assert_address() {
  local expected="$1" actual
  shift
  actual="$(source_address "$@")"
  [[ "$actual" == "$expected" ]] ||
    { printf 'Expected %s, got %s\n' "$expected" "$actual" >&2; exit 1; }
}
assert_address https://apt.example/debian WORKSPACE_APT_URI
assert_address https://apt.example/debian-security WORKSPACE_APT_SECURITY_URI
assert_address https://apt.example/azure-cli/ AZURE_CLI_APT_URI
assert_address https://keys.example/microsoft.asc AZURE_CLI_SIGNING_KEY_URI
assert_address https://sdk.example/dotnet-install.sh DOTNET_INSTALL_SCRIPT_URI
assert_address https://sdk.example/dotnet DOTNET_INSTALL_FEED_URI
assert_address https://tools.example/bicep/v0.37.4/bicep-linux-x64 BICEP_RELEASE_BASE_URI v0.37.4 amd64
assert_address https://tools.example/bicep/v0.37.4/bicep-linux-arm64 BICEP_RELEASE_BASE_URI v0.37.4 arm64
assert_address https://browser.example/ PLAYWRIGHT_DOWNLOAD_HOST
assert_address docker.io/library/postgres:18.0-bookworm POSTGRES_REGISTRY
assert_address mcr.microsoft.com/azure-storage/azurite:3.35.0 AZURITE_REGISTRY
assert_address mcr.microsoft.com/devcontainers/javascript-node:1-22-bookworm@sha256:0d29e5fdc64f8397cd502223e0c4679f1e60877ca0fd2db4f2e2e0028e4271af WORKSPACE_REGISTRY
pass 'Native source URIs are preserved and image/artifact versions remain repository-owned'
sed 's|^WORKSPACE_APT_URI=.*|WORKSPACE_APT_URI=https://mirror.example:8443/custom/path|; s|^POSTGRES_REGISTRY=.*|POSTGRES_REGISTRY=registry.example:5000|' \
  "$source_file" > "$temporary/external/mirrors.conf"
load_sources "$temporary/external/mirrors.conf"
assert_address https://mirror.example:8443/custom/path WORKSPACE_APT_URI
assert_address registry.example:5000/library/postgres:18.0-bookworm POSTGRES_REGISTRY
pass 'Custom repository paths and pinned image identifiers are preserved'
unset 'sources[WORKSPACE_APT_URI]'
if source_address WORKSPACE_APT_URI > "$temporary/output" 2>&1; then exit 1; fi
assert_contains "$temporary/output" 'no fallback'
load_sources "$source_file"
if source_address BICEP_RELEASE_BASE_URI > "$temporary/output" 2>&1; then exit 1; fi
assert_contains "$temporary/output" 'artifact version'
if source_address BICEP_RELEASE_BASE_URI 0.37.4 unsupported > "$temporary/output" 2>&1; then exit 1; fi
assert_contains "$temporary/output" 'Unsupported artifact architecture'
pass 'Resolution rejects missing sources, missing versions and unsupported architectures'
(
  source "$project/scripts/tool-versions.conf"
  assert_address "https://tools.example/nuget-provider/v$NUGET_CREDENTIAL_PROVIDER_VERSION/Microsoft.linux-x64.Brokerless.NuGet.CredentialProvider.tar.gz" \
    NUGET_CREDENTIAL_PROVIDER_BASE_URI "$NUGET_CREDENTIAL_PROVIDER_VERSION" amd64
)
pass 'Checked-in provider pins can be sourced and resolved by the Docker build shell'
curl() { printf '%s\n' "$*" > "$TEST_CALLS"; }
download BICEP_RELEASE_BASE_URI "$temporary/bicep" "" 0.37.4 arm64
assert_contains "$TEST_CALLS" 'https://tools.example/bicep/v0.37.4/bicep-linux-arm64'
unset -f curl
pass 'Downloads use the resolved host and requested version'
curl() { return 56; }
sleep() { :; }
if download BICEP_RELEASE_BASE_URI "$temporary/bicep" "" 0.37.4 arm64; then exit 1; else status=$?; fi
[[ "$status" == 56 ]] || exit 1
unset -f curl
unset -f sleep
pass 'Exhausted download failures propagate instead of reporting success'
curl() {
  local output="${@: -1}"
  if [[ ! -s "$output" ]]; then
    printf 'first-' > "$output"
    return 18
  fi
  [[ "$*" == *'--continue-at -'* && "$(cat "$output")" == first- ]] || return 33
  printf complete >> "$output"
}
sleep() { :; }
download BICEP_RELEASE_BASE_URI "$temporary/bicep" "" 0.37.4 arm64
[[ "$(cat "$temporary/bicep")" == first-complete ]] || exit 1
unset -f curl sleep
pass 'Interrupted downloads resume their partial file before replacing the destination'
printf 'NPM_PASSWORD=synthetic-test-token\n' > "$temporary/external/credentials.conf"
chmod 644 "$temporary/external/credentials.conf"
export TEST_FILE_MODE=644
chmod 644 "$temporary/external/NuGet.Config"
run_failure permissions 'chmod 600' --sources "$source_file"
chmod 600 "$temporary/external/credentials.conf"
chmod 600 "$temporary/external/NuGet.Config"
export TEST_FILE_MODE=600
run_failure obsolete-credentials 'not --credentials' --sources "$source_file" --credentials "$temporary/external/credentials.conf"
run_failure invalid-mode 'mock or live' --sources "$source_file" --mode invalid
run_failure conflicting-ca 'do not combine' --sources "$source_file" --no-build --custom-ca "$source_file"

for entry in \
  'engine|Cannot connect to Docker Engine' \
  'desktop|standalone Linux Docker Engine' \
  'windows|standalone Linux Docker Engine' \
  'compose|Checking Compose v2 failed' \
  'buildx|Checking Buildx failed' \
  'pull|Pulling configured POSTGRES_REGISTRY failed' \
  'missing-image|Run startup without --no-build' \
  'config|Validating Compose configuration failed' \
  'up|Starting Docker services failed' \
  'restore|' \
  'migrate|Applying database migrations failed' \
  'launch|'; do
  scenario="${entry%%|*}"
  expected="${entry#*|}"
  run_failure "$scenario" "$expected" --sources "$source_file" --no-build --detach
  if [[ "$scenario" == restore ]]; then
    assert_absent "$TEST_CALLS" '-- migrate'
    assert_contains "$TEST_CALLS" 'rmdir'
  fi
done
run_failure build 'Building the local workspace image failed' --sources "$source_file" --detach
assert_absent "$TEST_CALLS" '--internal-restore'

live=(--sources "$source_file" --no-build --mode live --endpoint https://resource.example.invalid/
  --resource-name resource --resource-group group --deployment-name deployment)
run_failure missing-live 'Live mode requires' --sources "$source_file" --mode live
ai_config="$temporary/external/ai settings.conf"
printf 'ENDPOINT=https://configured.example.invalid/\r\nDEPLOYMENT_NAME=configured-deployment\r\nRESOURCE_NAME=configured-resource\r\nRESOURCE_GROUP=configured-group\r\nTENANT_ID=configured-tenant\r\n' > "$ai_config"
configured_live=(--sources "$source_file" --no-build --mode live --ai-config "$ai_config")
run_failure ai-config-mock 'requires --mode live' --sources "$source_file" --ai-config "$ai_config"
[[ ! -s "$TEST_CALLS" ]]
run_failure ai-config-missing 'unreadable' --sources "$source_file" --mode live --ai-config "$temporary/missing.conf"
[[ ! -s "$TEST_CALLS" ]]
for entry in \
  'unknown|OTHER=value|Unknown AI configuration key' \
  'duplicate|RESOURCE_NAME=duplicate|Empty or duplicate' \
  'empty|OPTIONAL=|Empty or duplicate'; do
  IFS='|' read -r scenario extra expected <<< "$entry"
  cat "$ai_config" > "$temporary/external/invalid-ai.conf"
  printf '%s\n' "$extra" >> "$temporary/external/invalid-ai.conf"
  run_failure "ai-$scenario" "$expected" --sources "$source_file" --mode live --ai-config "$temporary/external/invalid-ai.conf"
  [[ ! -s "$TEST_CALLS" ]]
done
for endpoint in 'http://insecure.example/' 'https://resource.example/?key=value' 'https://resource.example/#fragment' '$(touch marker)'; do
  printf 'ENDPOINT=%s\nDEPLOYMENT_NAME=deployment\nRESOURCE_NAME=resource\nRESOURCE_GROUP=group\n' "$endpoint" > "$temporary/external/invalid-ai.conf"
  run_failure ai-invalid-endpoint 'AI ENDPOINT requires' --sources "$source_file" --mode live --ai-config "$temporary/external/invalid-ai.conf"
  [[ ! -s "$TEST_CALLS" && ! -f marker ]]
done
printf 'ENDPOINT=https://resource.example/\n' > "$temporary/external/invalid-ai.conf"
run_failure ai-incomplete 'Live mode requires' --sources "$source_file" --mode live --ai-config "$temporary/external/invalid-ai.conf"
[[ ! -s "$TEST_CALLS" ]]
export TEST_SCENARIO=login
invoke "${configured_live[@]}" --detach > "$temporary/output" 2>&1
assert_contains "$TEST_CALLS" '--tenant configured-tenant'
assert_contains "$TEST_CALLS" '--name configured-resource --resource-group configured-group --deployment-name configured-deployment'
assert_contains "$TEST_CALLS" 'https://configured.example.invalid/ configured-deployment'
pass 'CRLF AI configuration with spaces in its path supplies all live settings'
export TEST_SCENARIO=login
invoke "${configured_live[@]}" --endpoint https://override.example.invalid/ --deployment-name override-deployment \
  --resource-name override-resource --resource-group override-group --tenant-id override-tenant --detach > "$temporary/output" 2>&1
assert_contains "$TEST_CALLS" '--tenant override-tenant'
assert_contains "$TEST_CALLS" '--name override-resource --resource-group override-group --deployment-name override-deployment'
assert_contains "$TEST_CALLS" 'https://override.example.invalid/ override-deployment'
assert_absent "$TEST_CALLS" 'configured-'
pass 'Explicit CLI values override AI configuration independent of option order'
printf 'ENDPOINT=https://resource.example/\nDEPLOYMENT_NAME=deployment\nRESOURCE_NAME=resource\nRESOURCE_GROUP=group\n' > "$temporary/external/invalid-ai.conf"
export TEST_SCENARIO=success
invoke --sources "$source_file" --no-build --mode live --ai-config "$temporary/external/invalid-ai.conf" --validate-only > "$temporary/output" 2>&1
assert_absent "$TEST_CALLS" ' az login '
assert_absent "$TEST_CALLS" '--internal-launch'
pass 'AI configuration requires no tenant and supports validation without app launch'
run_failure no-session 'validation does not sign in' "${live[@]}" --validate-only
assert_absent "$TEST_CALLS" ' az login '
assert_absent "$TEST_CALLS" '--internal-stop'
run_failure deployment 'Cannot read the live deployment' "${live[@]}" --validate-only
run_failure not-ready 'Live deployment is not ready' "${live[@]}" --validate-only
run_failure login-recheck 'Checking Azure login result failed' "${live[@]}" --detach
run_failure login-failure 'Container Azure device-code login failed' "${live[@]}" --detach

export TEST_SCENARIO=login
invoke "${live[@]}" --tenant-id selected-tenant --detach > "$temporary/output" 2>&1
assert_contains "$TEST_CALLS" '--tenant selected-tenant'
[[ "$(grep -c ' az account show ' "$TEST_CALLS")" == 2 ]]
assert_contains "$TEST_CALLS" '--internal-launch live true'
assert_absent "$TEST_CALLS" '--internal-stop'
pass 'Live login is rechecked and tenant is forwarded'

export TEST_SCENARIO=success
invoke --sources "$source_file" --no-build > "$temporary/output" 2>&1
assert_contains "$TEST_CALLS" '--internal-launch mock false'
assert_contains "$TEST_CALLS" '--internal-stop'
assert_absent "$TEST_CALLS" 'reset-and-seed'
assert_absent "$TEST_CALLS" 'push '
pass 'Foreground default owns cleanup and never resets or publishes'
invoke --sources "$source_file" --no-build --detach > "$temporary/output" 2>&1
assert_contains "$TEST_CALLS" '--internal-launch mock true'
assert_absent "$TEST_CALLS" '--internal-stop'
pass 'Detached success leaves servers running'
export TEST_SCENARIO=hold-launch
invoke --sources "$source_file" --no-build > "$temporary/output" 2>&1 &
driver=$!
for attempt in {1..100}; do
  [[ ! -f "$TEST_STATE" ]] || break
  sleep 0.1
done
[[ -f "$TEST_STATE" ]] || { kill -TERM "$driver"; echo "Mock launcher did not start." >&2; exit 1; }
kill -TERM "$(cat "$TEST_STATE")"
status=0
wait "$driver" || status=$?
[[ "$status" != 0 ]]
assert_contains "$TEST_CALLS" '--internal-stop'
assert_contains "$TEST_CALLS" 'rmdir'
pass 'Foreground interruption stops the Docker client and cleans temporary configuration'
export TEST_SCENARIO=success
invoke "${live[@]}" --validate-only > "$temporary/output" 2>&1
assert_absent "$TEST_CALLS" '--internal-restore'
assert_absent "$TEST_CALLS" '-- migrate'
assert_absent "$TEST_CALLS" '--internal-launch'
pass 'Validation is non-interactive and does not restore, migrate or launch'

for scenario in success stop-failure; do
  : > "$TEST_CALLS"
  export TEST_SCENARIO="$scenario"
  status=0
  (cd "$temporary"; bash "$project/scripts/stop-environment.sh") > "$temporary/output" 2>&1 || status=$?
  if [[ "$scenario" == success ]]; then [[ "$status" == 0 ]]; else [[ "$status" == 17 ]]; fi
  [[ "$(cat "$TEST_CALLS")" == 'compose stop' ]]
  pass "Shutdown stops only project containers without removing data: $scenario"
done
for option in --help --unknown; do
  : > "$TEST_CALLS"
  status=0
  bash "$project/scripts/stop-environment.sh" "$option" > "$temporary/output" 2>&1 || status=$?
  if [[ "$option" == --help ]]; then [[ "$status" == 0 ]]; else [[ "$status" != 0 ]]; fi
  [[ ! -s "$TEST_CALLS" ]]
  pass "Shutdown does not touch Docker for $option"
done

for scenario in success missing-workspace keepalive-failure; do
  : > "$TEST_CALLS"
  export TEST_SCENARIO="$scenario"
  status=0
  bash "$project/scripts/start-environment.sh" --internal-keepalive > "$temporary/output" 2>&1 || status=$?
  if [[ "$scenario" == success ]]; then
    [[ "$status" == 0 ]]
    assert_contains "$TEST_CALLS" 'wait '
  elif [[ "$scenario" == missing-workspace ]]; then
    [[ "$status" != 0 ]]
    assert_absent "$TEST_CALLS" 'wait '
    assert_contains "$temporary/output" 'without a running workspace'
  else
    [[ "$status" == 17 ]]
  fi
  pass "WSL keepalive follows workspace lifetime: $scenario"
done

cat > "$temporary/bin/dotnet" <<'MOCK'
#!/usr/bin/env bash
printf 'dotnet %s\n' "$*" >> "$TEST_CALLS"
while (($#)); do
  if [[ "$1" == --configfile ]]; then cp "$2" "$TEST_SNAPSHOT/NuGet.Config"; break; fi
  shift
done
[[ "${TEST_SCENARIO:-}" != backend-failure ]]
MOCK
cat > "$temporary/bin/pnpm" <<'MOCK'
#!/usr/bin/env bash
printf 'pnpm %s\n' "$*" >> "$TEST_CALLS"
[[ "$npm_config_strict_ssl" == true ]] || exit 1
[[ "$*" != *--strict-ssl* ]] || exit 1
cp "$NPM_CONFIG_USERCONFIG" "$TEST_SNAPSHOT/npmrc"
[[ "${TEST_SCENARIO:-}" != frontend-failure ]]
MOCK
cat > "$temporary/bin/artifacts-npm-credprovider" <<'MOCK'
#!/usr/bin/env bash
printf 'npm-provider %s\n' "$*" >> "$TEST_CALLS"
[[ "${TEST_SCENARIO:-}" != npm-auth-failure ]]
MOCK
cat > "$temporary/bin/npm" <<'MOCK'
#!/usr/bin/env bash
if [[ "${TEST_SCENARIO:-}" == public-npm ]]; then
  printf '{"registry":"https://registry.npmjs.org/"}\n'
elif [[ "${TEST_SCENARIO:-}" == npm-config-failure ]]; then
  exit 19
else
  printf '{"registry":"https://registry.npmjs.org/","@private:registry":"https://pkgs.dev.azure.com/example/_packaging/feed/npm/registry/"}\n'
fi
MOCK
chmod +x "$temporary/bin/dotnet" "$temporary/bin/pnpm" "$temporary/bin/artifacts-npm-credprovider" "$temporary/bin/npm"
mkdir -p "$temporary/home" "$temporary/snapshot"
export TEST_SNAPSHOT="$temporary/snapshot"
printf '<configuration><packageSources><clear/><add key="private" value="https://feed.example/nuget/v3/index.json"/></packageSources><packageSourceCredentials><private><add key="Username" value="test"/><add key="ClearTextPassword" value="synthetic&lt;&amp;token"/></private></packageSourceCredentials></configuration>\n' > "$temporary/external/NuGet.Config"
printf 'registry=https://feed.example/npm/registry/\n//feed.example/npm/registry/:_authToken=synthetic-test-token\n' > "$temporary/external/.npmrc"
before="$(sha256sum "$temporary/external/NuGet.Config" "$temporary/external/.npmrc")"
export DOTNET_EF_VERSION=10.0.1
for scenario in success backend-failure frontend-failure npm-auth-failure public-npm npm-config-failure; do
  : > "$TEST_CALLS"
  export TEST_SCENARIO="$scenario"
  status=0
  HOME="$temporary/home" NPM_CONFIG_REGISTRY=https://ignored.example.invalid/ \
    bash -c 'source "$1"; cd "$2"; restore_packages "$3" "$4" "$5" false' \
    bash "$project/scripts/start-environment.sh" "$temporary/project" "$source_file" \
    "$temporary/external/NuGet.Config" "$temporary/external/.npmrc" > "$temporary/output" 2>&1 || status=$?
  if [[ "$scenario" == success || "$scenario" == public-npm ]]; then [[ "$status" == 0 ]]; else [[ "$status" != 0 ]]; fi
  [[ ! -f "$temporary/home/.npmrc" && ! -f "$temporary/home/.nuget/NuGet/NuGet.Config" ]]
  [[ "$(sha256sum "$temporary/external/NuGet.Config" "$temporary/external/.npmrc")" == "$before" ]]
  assert_absent "$TEST_CALLS" 'synthetic'
  assert_absent "$TEST_CALLS" 'ignored.example'
  if [[ "$scenario" == backend-failure || "$scenario" == npm-auth-failure ]]; then assert_absent "$TEST_CALLS" 'pnpm install'; fi
  if [[ "$scenario" == public-npm ]]; then
    assert_absent "$TEST_CALLS" 'npm-provider'
    assert_contains "$TEST_CALLS" 'pnpm install'
  fi
  if [[ "$scenario" == npm-config-failure ]]; then
    assert_absent "$TEST_CALLS" 'npm-provider'
    assert_absent "$TEST_CALLS" 'pnpm install'
    assert_contains "$temporary/output" 'Could not inspect'
  fi
  if [[ "$scenario" == success ]]; then
    assert_contains "$TEST_CALLS" 'tool install'
    assert_contains "$TEST_CALLS" 'npm-provider --config-file'
    assert_contains "$TEST_CALLS" '--validate-only'
    assert_contains "$TEST_CALLS" '--ignore-scripts'
    provider_line="$(grep -n 'npm-provider' "$TEST_CALLS" | cut -d: -f1)"
    install_line="$(grep -n 'pnpm install' "$TEST_CALLS" | cut -d: -f1)"
    (( provider_line < install_line ))
  fi
  pass "Native file preservation and authentication before restore: $scenario"
done
assert_contains "$TEST_SNAPSHOT/NuGet.Config" 'synthetic&lt;&amp;token'
assert_contains "$TEST_SNAPSHOT/NuGet.Config" 'https://feed.example/nuget/v3/index.json'
assert_contains "$TEST_SNAPSHOT/npmrc" 'registry=https://feed.example/npm/registry/'
assert_absent "$TEST_CALLS" '--registry'
export TEST_SCENARIO=success
(
  cd "$temporary/project"
  HOME="$temporary/home" bash -s -- --internal-restore "$source_file" \
    "$temporary/external/NuGet.Config" "$temporary/external/.npmrc" false true < "$project/scripts/start-environment.sh"
) > "$temporary/output" 2>&1
[[ ! -f "$temporary/home/.npmrc" ]]
assert_contains "$TEST_CALLS" '--interactive'
pass 'The same startup file dispatches container commands from stdin'

source "$project/scripts/start-environment.sh"
log="$temporary/server.log"
echo 'Synthetic server failure' > "$log"
curl() { return 1; }
kill() { return 1; }
if wait_for_url API unused 999999 "$log" > "$temporary/output" 2>&1; then exit 1; fi
assert_contains "$temporary/output" 'exited before becoming ready'
assert_contains "$temporary/output" 'Synthetic server failure'
pass 'Readiness failure retains server diagnostics'
unset -f curl kill
mkdir -p "$temporary/servers"
echo another-owner > "$temporary/servers/owner"
stop_owned_servers our-owner "$temporary/servers"
[[ -f "$temporary/servers/owner" ]]
pass 'Cleanup does not stop servers owned by another startup'

if bash "$project/scripts/install-prerequisites.sh" > "$temporary/output" 2>&1; then exit 1; fi
assert_contains "$temporary/output" 'Host installation is opt-in'
pass 'Installer never changes the host without explicit approval'
if bash "$project/scripts/reset-and-seed.sh" > "$temporary/output" 2>&1; then exit 1; fi
assert_contains "$temporary/output" 'explicit --confirm'
pass 'Reset requires explicit confirmation'

for script in "$project"/scripts/*.sh; do bash -n "$script"; done
awk '{sub(/\r$/, "")} /bash -euo pipefail -c / {body=1; next} body && /^    \047$/ {exit} body {print}' "$project/.devcontainer/Dockerfile" | bash -n
pass 'All scripts and the Dockerfile build shell parse'
echo "${passed} script regression cases passed; Docker and Azure were mocked."
