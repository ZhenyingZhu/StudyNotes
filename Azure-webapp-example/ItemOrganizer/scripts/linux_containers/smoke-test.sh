#!/usr/bin/env bash

set -euo pipefail

if [[ "${1:-}" == --host ]]; then
  shift
  source "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")/start-environment.sh"
  smoke_host() (
    local docker_config="" project_root repository_root
    while (($#)); do
      case "$1" in
        --docker-config)
          [[ $# -ge 2 && -n "$2" && "$2" != --* ]] ||
            { fail "--docker-config requires an external directory."; exit 1; }
          docker_config="$2"; shift 2 ;;
        --help)
          echo "Usage: bash scripts/linux_containers/smoke-test.sh --host [--docker-config /external/docker-client]"
          echo "Checks the existing workspace; never starts services or resets data."
          exit 0 ;;
        *) fail "Unknown smoke-test option $1."; exit 1 ;;
      esac
    done
    require_ubuntu
    project_root="$(dirname "$(dirname "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")")")"
    repository_root="$(repository_root_for "$project_root")"
    if [[ -n "$docker_config" ]]; then
      docker_config="$(realpath -- "$docker_config")"
      protected_file "$docker_config/config.json" >/dev/null
      docker_command=(docker --config "$docker_config")
    fi
    check_engine
    cd "$project_root"
    run "Workspace smoke test" "Start the environment first and inspect workspace/dependency health." \
      compose exec -T workspace bash scripts/linux_containers/smoke-test.sh
  )
  smoke_host "$@"
  exit
fi

pre_restore=false
if [[ "${1:-}" == --pre-restore ]]; then pre_restore=true; shift; fi
[[ $# == 0 ]] || { echo "Run with --host from Ubuntu, or without arguments inside workspace." >&2; exit 1; }

required_tools=(
  "dotnet"
  "git"
  "node"
  "pnpm"
  "npm"
  "artifacts-npm-credprovider"
  "az"
  "bicep"
)

for tool in "${required_tools[@]}"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Missing required tool: ${tool}" >&2
    exit 1
  fi
done

assert_version() {
  local name="$1"
  local actual="$2"
  local expected="$3"

  if [[ "${actual}" != "${expected}" ]]; then
    echo "${name} version mismatch: expected ${expected}, found ${actual}" >&2
    exit 1
  fi
}

assert_version ".NET SDK" "$(dotnet --version)" "${DOTNET_SDK_VERSION}"
if [[ "$pre_restore" != true ]]; then
  assert_version "EF Core CLI" "$(dotnet ef --version | awk '{print $NF}' | tail -n 1)" "${DOTNET_EF_VERSION}"
fi
[[ -x "$HOME/.nuget/plugins/netcore/CredentialProvider.Microsoft/CredentialProvider.Microsoft" ]] ||
  { echo "Missing workspace Azure Artifacts Credential Provider; rerun the prerequisite installer." >&2; exit 1; }
assert_version "Node.js" "$(node --version)" "v${NODE_VERSION}"
assert_version "pnpm" "$(pnpm --version)" "${PNPM_VERSION}"
assert_version "Azure CLI" "$(az version --output json | jq -r '.["azure-cli"]')" "${AZURE_CLI_VERSION}"
assert_version "Bicep CLI" "$(bicep --version | awk '{print $4}')" "${BICEP_VERSION#v}"

for host_port in "postgres:5432" "azurite:10000" "azurite:10001" "azurite:10002"; do
  host="${host_port%%:*}"
  port="${host_port##*:}"

  if ! timeout 5 bash -lc "cat < /dev/null > /dev/tcp/${host}/${port}" 2>/dev/null; then
    echo "Unable to reach ${host} on port ${port}" >&2
    exit 1
  fi
done

if [[ "${ITEMORGANIZER_DATABASE_CONNECTION:-}" != *"Host=postgres"* ]]; then
  echo "ITEMORGANIZER_DATABASE_CONNECTION must use the postgres service name." >&2
  exit 1
fi

if [[ "${ITEMORGANIZER_STORAGE_CONNECTION:-}" != *"azurite"* ]]; then
  echo "ITEMORGANIZER_STORAGE_CONNECTION must use the azurite service name." >&2
  exit 1
fi

if [[ "${ITEMORGANIZER_DATABASE_CONNECTION:-}" == *"127.0.0.1"* ]] || [[ "${ITEMORGANIZER_STORAGE_CONNECTION:-}" == *"127.0.0.1"* ]]; then
  echo "Container-side dependencies must not use 127.0.0.1." >&2
  exit 1
fi

echo "Workspace toolchain and container-network smoke test passed."
