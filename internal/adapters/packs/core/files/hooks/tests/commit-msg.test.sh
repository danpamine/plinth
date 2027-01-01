#!/bin/sh
# Self-tests for hooks/commit-msg.
set -u
LC_ALL=C
export LC_ALL

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd) || exit 1
hook=$root/hooks/commit-msg
cd "$root" || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/project-commit-msg.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

failures=0
total=0

check_in() {
  dir=$1
  expected=$2
  name=$3
  message=$4
  total=$((total + 1))
  printf '%s\n' "$message" > "$tmp/message"
  if (cd "$dir" && "$hook" "$tmp/message") >/dev/null 2>&1; then
    actual=accept
  else
    actual=reject
  fi
  if [ "$actual" = "$expected" ]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: expected %s, got %s\n' "$name" "$expected" "$actual"
    failures=$((failures + 1))
  fi
}

check() {
  check_in "$root" "$1" "$2" "$3"
}

repeat() {
  awk -v count="$1" -v char="$2" 'BEGIN {
    for (i = 0; i < count; i++) printf "%s", char
  }'
}

check accept "accepts contracts scope" "feat(contracts): add interface schema"
check accept "accepts infra scope" "feat(infra): add container config"
check accept "accepts docs scope" "feat(docs): add architecture note"
check accept "accepts specs scope" "feat(specs): add feature outline"
check reject "rejects a body" "feat(docs): add note

Explain the change."
check reject "rejects a Co-Authored-By trailer" "feat(docs): add note

Co-Authored-By: Someone <someone@example.invalid>"
check reject "rejects a Claude-Session trailer" "feat(docs): add note

Claude-Session: abc123"
check reject "rejects a summary over 72 characters" \
  "feat(docs): $(repeat 61 a)"
check accept "accepts a summary of exactly 72 characters" \
  "feat(docs): $(repeat 60 a)"
check reject "rejects an unknown type" "wip(docs): add note"
check reject "rejects a non-ASCII summary" "feat(docs): café note"
check reject "rejects an unknown scope" "feat(unknown): add note"
check reject "rejects an unconfigured scope" "feat(cli): add command"
check reject "rejects a prefixed apps scope" "feat(apps/api): add endpoint"

apps_repo=$tmp/apps-repo
mkdir -p "$apps_repo/config" "$apps_repo/apps/api/sub" "$apps_repo/apps/my-web" ||
  exit 1
: > "$apps_repo/apps/notadir" || exit 1
cp "$root/config/commit-scopes.txt" "$apps_repo/config/commit-scopes.txt" ||
  exit 1
git init -q "$apps_repo" || exit 1

check_in "$apps_repo" accept "accepts apps/api folder scope" \
  "feat(api): add endpoint"
check_in "$apps_repo" accept "accepts apps/my-web folder scope" \
  "feat(my-web): add page"
check_in "$apps_repo" reject "rejects missing apps folder scope" \
  "feat(worker): add job"
check_in "$apps_repo" reject "rejects nested apps subfolder scope" \
  "feat(api/sub): add helper"
check_in "$apps_repo" reject "rejects apps/api path as scope" \
  "feat(apps/api): add endpoint"
check_in "$apps_repo" reject "rejects regular file under apps" \
  "feat(notadir): add file"

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
