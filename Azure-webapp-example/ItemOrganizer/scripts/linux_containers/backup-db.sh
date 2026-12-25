#!/usr/bin/env bash

set -euo pipefail
source "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")/start-environment.sh"

backup_db() (
  local project_root directory="" partial="" destination
  while (($#)); do
    case "$1" in
      --directory)
        [[ $# -ge 2 && -n "$2" && "$2" != --* ]] ||
          { fail "--directory requires an existing output directory."; exit 1; }
        directory="$2"; shift 2 ;;
      --help)
        echo "Usage: bash scripts/linux_containers/backup-db.sh [--directory /existing/backup-directory]"
        echo "Backs up the running local Compose PostgreSQL database; defaults to backups/."
        exit 0 ;;
      *) fail "Unknown backup option $1."; exit 1 ;;
    esac
  done
  require_ubuntu
  project_root="$(dirname "$(dirname "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")")")"
  umask 077
  if [[ -z "$directory" ]]; then
    directory="$project_root/backups"
    mkdir -p -- "$directory"
  fi
  [[ -d "$directory" && -w "$directory" ]] ||
    { fail "Backup directory must exist and be writable."; exit 1; }
  directory="$(realpath -- "$directory")"
  cd "$project_root"
  partial="$(mktemp "$directory/.itemorganizer-backup.XXXXXX")"
  trap 'rm -f -- "$partial"' EXIT
  destination="$directory/itemorganizer-$(date -u +%Y%m%dT%H%M%S%N)Z.dump"
  if ! compose exec -T postgres sh -c '
    export PGPASSWORD="$POSTGRES_PASSWORD"
    exec pg_dump --host=127.0.0.1 --port=5432 --username="$POSTGRES_USER" \
      --dbname="$POSTGRES_DB" --format=custom --no-owner --no-privileges
  ' > "$partial"; then
    fail "Database backup failed. Check that the local postgres service is running; no backup was published."
    exit 1
  fi
  [[ -s "$partial" ]] || { fail "Database backup was empty; no backup was published."; exit 1; }
  mv -n -- "$partial" "$destination"
  [[ ! -e "$partial" ]] || { fail "Backup destination already exists; it was not overwritten."; exit 1; }
  printf 'Database backup saved: %s\n' "$destination"
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  backup_db "$@"
fi
