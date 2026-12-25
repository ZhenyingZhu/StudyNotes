#!/usr/bin/env bash

set -euo pipefail
project="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
temporary="$(mktemp -d)"
export COMPOSE_FILE="$temporary/compose.yml"
export COMPOSE_PROJECT_NAME="itemorganizer-backup-test-$(date +%s)-$$"
cleanup() {
  docker compose down --volumes > /dev/null
  rm -rf -- "$temporary"
}
trap cleanup EXIT

cat > "$COMPOSE_FILE" <<'COMPOSE'
services:
  postgres:
    image: itemorganizer-postgres:local
    pull_policy: never
    network_mode: none
    environment:
      POSTGRES_USER: backup_test
      POSTGRES_PASSWORD: disposable-test-only
      POSTGRES_DB: backup_test
    tmpfs:
      - /var/lib/postgresql
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "backup_test", "-d", "backup_test"]
      interval: 1s
      timeout: 5s
      retries: 30
COMPOSE

docker compose up -d --wait --wait-timeout 60 --no-build postgres
sql() {
  docker compose exec -T postgres psql -U backup_test -d backup_test -v ON_ERROR_STOP=1 -Atc "$1"
}
sql "CREATE TABLE backup_probe (id integer PRIMARY KEY, value text NOT NULL);
INSERT INTO backup_probe VALUES (1, 'original');"
bash "$project/scripts/linux_containers/backup-db.sh" --directory "$temporary"
backup="$(find "$temporary" -name '*.dump')"
sql "UPDATE backup_probe SET value = 'changed';"
bash "$project/scripts/linux_containers/restore-db.sh" --file "$backup" --confirm
[[ "$(sql 'SELECT value FROM backup_probe WHERE id = 1;')" == original ]]
echo "PASS: Real PostgreSQL backup restores schema and data"

sql "UPDATE backup_probe SET value = 'preserve on failure';
CREATE VIEW extra_dependency AS SELECT * FROM backup_probe;"
if bash "$project/scripts/linux_containers/restore-db.sh" --file "$backup" --confirm > "$temporary/failure.log" 2>&1; then
  echo "Restore unexpectedly ignored a dependent object outside the archive." >&2
  exit 1
fi
grep -q 'restore transaction was rolled back' "$temporary/failure.log"
[[ "$(sql 'SELECT value FROM backup_probe WHERE id = 1;')" == 'preserve on failure' ]]
[[ "$(sql 'SELECT value FROM extra_dependency WHERE id = 1;')" == 'preserve on failure' ]]
echo "PASS: Real PostgreSQL restore failure preserves existing data and extra objects"
echo "2 isolated PostgreSQL integration tests passed."
