#!/usr/bin/env bash

set -euo pipefail
source "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")/start-environment.sh"

restore_db() (
  local project_root file="" confirmed=false
  while (($#)); do
    case "$1" in
      --file)
        [[ $# -ge 2 && -n "$2" && "$2" != --* ]] ||
          { fail "--file requires a database backup file."; exit 1; }
        file="$2"; shift 2 ;;
      --confirm) confirmed=true; shift ;;
      --help)
        echo "Usage: bash scripts/linux_containers/restore-db.sh --file /path/backup.dump --confirm"
        echo "Replaces backed-up objects in the running local Compose PostgreSQL database."
        echo "Stop application writers first. Restore only trusted archives; they can execute SQL."
        exit 0 ;;
      *) fail "Unknown restore option $1."; exit 1 ;;
    esac
  done
  [[ "$confirmed" == true ]] || { fail "Database restore requires explicit --confirm."; exit 1; }
  [[ -n "$file" && -f "$file" && -r "$file" && -s "$file" ]] ||
    { fail "A nonempty readable backup is required via --file."; exit 1; }
  file="$(realpath -- "$file")"
  require_ubuntu
  project_root="$(dirname "$(dirname "$(dirname "$(realpath -- "${BASH_SOURCE[0]}")")")")"
  cd "$project_root"
  if ! compose exec -T postgres pg_restore --list < "$file" > /dev/null; then
    fail "Backup archive validation failed; the database was not changed."
    exit 1
  fi
  if ! compose exec -T postgres sh -c '
    export PGPASSWORD="$POSTGRES_PASSWORD"
    exec pg_restore --host=127.0.0.1 --port=5432 --username="$POSTGRES_USER" \
      --dbname="$POSTGRES_DB" --clean --if-exists --no-owner --no-privileges \
      --exit-on-error --single-transaction
  ' < "$file"; then
    fail "Database restore failed; the restore transaction was rolled back. Inspect the PostgreSQL error."
    exit 1
  fi
  echo "Local database restored successfully."
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  restore_db "$@"
fi
