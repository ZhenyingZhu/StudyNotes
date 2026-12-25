#!/usr/bin/env bash

set -euo pipefail
source "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")/start-environment.sh"

stop_environment() (
  while (($#)); do
    case "$1" in
      --help)
        echo "Usage: bash scripts/linux_containers/stop-environment.sh"
        echo "Stops project containers without deleting containers, images, volumes or stored data."
        echo "Windows: stop-environment.ps1 runs wsl --shutdown after stopping the project."
        echo "This stops all WSL distributions and disables hypervisor launch on the next manual restart (administrator required)."
        echo "Use --keep-hyperv to preserve boot settings, or --keep-wsl to also leave WSL running."
        echo "Use --distribution NAME to select Ubuntu. --stop-wsl remains accepted for compatibility."
        exit 0 ;;
      *) fail "Unknown shutdown option $1."; exit 1 ;;
    esac
  done
  require_ubuntu
  cd "$(dirname "$(dirname "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")")")"
  run "Stopping Item Organizer services" "Check Docker Engine access and docker compose status; stored data has not been deleted." \
    docker compose stop
  echo "Item Organizer services are stopped. Containers and stored data are preserved."
)

stop_environment "$@"
