#!/usr/bin/env bash

set -euo pipefail
source "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")/start-environment.sh"

stop_environment() (
  while (($#)); do
    case "$1" in
      --help)
        echo "Usage: bash scripts/stop-environment.sh"
        echo "Stops project containers without deleting containers, images, volumes or stored data."
        echo "Windows: stop-environment.ps1 also accepts --distribution NAME and --stop-wsl."
        echo "--stop-wsl terminates every process in the selected WSL distribution after stopping the project."
        exit 0 ;;
      *) fail "Unknown shutdown option $1."; exit 1 ;;
    esac
  done
  require_ubuntu
  cd "$(dirname "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")")"
  run "Stopping Item Organizer services" "Check Docker Engine access and docker compose status; stored data has not been deleted." \
    docker compose stop
  echo "Item Organizer services are stopped. Containers and stored data are preserved."
)

stop_environment "$@"
