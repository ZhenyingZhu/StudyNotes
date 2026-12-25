#!/usr/bin/env bash

set -euo pipefail
project="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
temporary="$(mktemp -d)"
trap 'rm -rf -- "$temporary"' EXIT
mkdir -p "$temporary/backups with spaces"
export TEST_CALLS="$temporary/calls" TEST_INPUT="$temporary/input"
passed=0

invoke() {
  local name="$1"
  shift
  : > "$TEST_CALLS"
  bash -c '
    source "$1"; shift
    require_ubuntu() { :; }
    compose() {
      printf "%s\n" "$*" >> "$TEST_CALLS"
      if [[ "$*" == *pg_dump* ]]; then
        printf "PGDMP\000\377synthetic archive"
        [[ "${TEST_SCENARIO:-}" != dump-failure ]]
      elif [[ "$*" == *--list* ]]; then
        cat > /dev/null
        [[ "${TEST_SCENARIO:-}" != invalid ]]
      else
        cat > "$TEST_INPUT"
        [[ "${TEST_SCENARIO:-}" != restore-failure ]]
      fi
    }
    "$@"
  ' bash "$project/scripts/linux_containers/$name.sh" "${name//-/_}" "$@" > "$temporary/output" 2>&1
}

pass() { passed=$((passed + 1)); echo "PASS: $1"; }
reject() {
  if invoke "$@"; then echo "Unexpected success: $*" >&2; exit 1; fi
}

invoke backup-db --directory "$temporary/backups with spaces"
backup="$(find "$temporary/backups with spaces" -name '*.dump')"
[[ -s "$backup" ]]
grep -q -- '--format=custom' "$TEST_CALLS"
[[ "$(stat -c %a "$backup")" == 600 ]]
pass "Backup publishes a private archive in a path containing spaces"

export TEST_SCENARIO=dump-failure
reject backup-db --directory "$temporary/backups with spaces"
[[ "$(find "$temporary/backups with spaces" -type f | wc -l)" == 1 ]]
grep -q 'no backup was published' "$temporary/output"
pass "Failed backup removes partial output and preserves existing backups"
unset TEST_SCENARIO

reject backup-db --directory "$temporary/missing"
[[ ! -s "$TEST_CALLS" ]]
reject backup-db --directory
reject backup-db --unknown
pass "Invalid backup options fail without database access"

reject restore-db --file "$backup"
[[ ! -s "$TEST_CALLS" ]]
pass "Restore refuses to run without explicit confirmation"

reject restore-db --file "$temporary/missing.dump" --confirm
[[ ! -s "$TEST_CALLS" ]]
touch "$temporary/empty.dump"
reject restore-db --file "$temporary/empty.dump" --confirm
[[ ! -s "$TEST_CALLS" ]]
reject restore-db --file
reject restore-db --confirm --unknown
pass "Restore rejects missing, empty and invalid inputs before database access"

export TEST_SCENARIO=invalid
reject restore-db --file "$backup" --confirm
[[ "$(wc -l < "$TEST_CALLS")" == 1 ]]
grep -q 'database was not changed' "$temporary/output"
pass "Invalid archives fail before the restore command"
unset TEST_SCENARIO

invoke restore-db --file "$backup" --confirm
cmp "$backup" "$TEST_INPUT"
grep -q -- '--clean --if-exists --no-owner --no-privileges' "$TEST_CALLS"
grep -q -- '--exit-on-error --single-transaction' "$TEST_CALLS"
grep -q -- '--host=127.0.0.1 --port=5432' "$TEST_CALLS"
pass "Restore streams archive bytes unchanged and requests a local atomic restore"

export TEST_SCENARIO=restore-failure
reject restore-db --file "$backup" --confirm
grep -q 'restore transaction was rolled back' "$temporary/output"
if grep -q 'restored successfully' "$temporary/output"; then exit 1; fi
pass "Restore failures are reported without success output"
unset TEST_SCENARIO

invoke backup-db --help
[[ ! -s "$TEST_CALLS" ]]
invoke restore-db --help
[[ ! -s "$TEST_CALLS" ]]
pass "Help performs no database operations"
echo "$passed database backup/restore tests passed."
