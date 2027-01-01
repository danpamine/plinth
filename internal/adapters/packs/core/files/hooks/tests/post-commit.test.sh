#!/bin/sh
# Self-tests for hooks/post-commit, through real commits in throw-away
# repositories: a passing guard, a failing guard, a missing guard step and a
# root commit.
set -u
LC_ALL=C
export LC_ALL
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GUARD_BASE

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd) || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/project-post-commit.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

failures=0
total=0

check() {
  name=$1
  actual=$2
  expected=$3
  total=$((total + 1))
  if [ "$actual" = "$expected" ]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: expected %s, got %s\n' "$name" "$expected" "$actual"
    failures=$((failures + 1))
  fi
}

assert_contains() {
  name=$1
  haystack=$2
  needle=$3
  total=$((total + 1))
  case $haystack in
    *"$needle"*)
      printf '[ OK ] %s\n' "$name"
      ;;
    *)
      printf '[FAIL] %s: missing %s\n' "$name" "$needle"
      failures=$((failures + 1))
      ;;
  esac
}

assert_not_contains() {
  name=$1
  haystack=$2
  needle=$3
  total=$((total + 1))
  case $haystack in
    *"$needle"*)
      printf '[FAIL] %s: unexpected %s\n' "$name" "$needle"
      failures=$((failures + 1))
      ;;
    *)
      printf '[ OK ] %s\n' "$name"
      ;;
  esac
}

printf '[core]\n\thooksPath = hooks\n[user]\n\tname = Test\n%s\n' \
  '	email = test@example.invalid' > "$tmp/gitconfig" || exit 1
GIT_CONFIG_GLOBAL=$tmp/gitconfig
GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM

new_repo() {
  mkdir -p "$1/hooks" "$1/.devsecops/steps" "$1/config" || exit 1
  git init -q "$1" || exit 1
  install -m 755 "$root/hooks/post-commit" "$1/hooks/post-commit" || exit 1
}

commit() {
  printf 'content\n' > "$1/$2" || exit 1
  git -C "$1" add -- "$2" || exit 1
  git -C "$1" commit -q -m 'chore(docs): change' >"$3" 2>&1
}

fix='post-commit: fix: do not rewrite history; send the protected paths'
fix="$fix as a proposal for the owner to commit signed"

work=$tmp/guard-fixture
new_repo "$work"
cat > "$work/.devsecops/steps/guard.sh" <<'GUARD'
#!/usr/bin/env bash
set -u -o pipefail
if [[ -n ${TEST_BASE_FILE:-} ]]; then
  printf '%s\n' "$GUARD_BASE" > "$TEST_BASE_FILE"
fi
if [[ -n ${TEST_ROOT_FILE:-} ]]; then
  printf '%s\n' "$PROJECT_ROOT" > "$TEST_ROOT_FILE"
fi
if [[ ${TEST_GUARD_RESULT:-pass} == fail ]]; then
  printf 'guard: unsigned commit touches protected files\n' >&2
  printf '  config/protected.txt\n' >&2
  exit 1
fi
exit 0
GUARD
git -C "$work" -c core.hooksPath=/dev/null commit --allow-empty -q \
  -m 'chore(docs): base' || exit 1
base_sha=$(git -C "$work" rev-parse HEAD) || exit 1

TEST_GUARD_RESULT=pass TEST_BASE_FILE="$tmp/pass.base" \
  TEST_ROOT_FILE="$tmp/pass.root" \
  commit "$work" plain.txt "$tmp/passing.log"
check 'commit passing the guard succeeds' "$?" '0'
assert_not_contains 'passing commit reports no failure' \
  "$(cat "$tmp/passing.log")" '[FAIL]'
check 'guard received parent as GUARD_BASE' \
  "$(cat "$tmp/pass.base")" "$base_sha"
check 'guard received repo root as PROJECT_ROOT' \
  "$(cat "$tmp/pass.root")" "$work"

TEST_GUARD_RESULT=fail commit "$work" config/protected.txt "$tmp/failing.log"
check 'the hook does not block a failing commit' "$?" '0'
short=$(git -C "$work" rev-parse --short HEAD) || exit 1
log=$(cat "$tmp/failing.log")
assert_contains 'failure names the commit' \
  "$log" "[FAIL] post-commit: commit $short failed the guard"
assert_contains 'failure lists the protected path' \
  "$log" 'config/protected.txt'
assert_contains 'failure says how to fix it' "$log" "$fix"
(cd "$work" && TEST_GUARD_RESULT=fail ./hooks/post-commit) >/dev/null 2>&1
check 'the hook exits 0 after a guard failure' "$?" '0'

work=$tmp/missing
new_repo "$work"
commit "$work" plain.txt "$tmp/missing.log"
check 'commit without a guard step succeeds' "$?" '0'
assert_contains 'missing guard step prints a warning' \
  "$(cat "$tmp/missing.log")" 'post-commit: guard step not found'
(cd "$work" && ./hooks/post-commit) >/dev/null 2>&1
check 'the hook exits 0 without a guard step' "$?" '0'

work=$tmp/root-base
new_repo "$work"
printf '%s\n' 'git rev-parse --verify "$GUARD_BASE^{commit}^{tree}"' \
  > "$work/.devsecops/steps/guard.sh" || exit 1
commit "$work" plain.txt "$tmp/root-base.log"
check 'root commit succeeds' "$?" '0'
empty_tree=$(git -C "$work" hash-object -t tree /dev/null) || exit 1
check 'root commit is checked against the empty tree' \
  "$(cat "$tmp/root-base.log")" "$empty_tree"

work=$tmp/root-fail
new_repo "$work"
printf '%s\n' 'printf "  config/protected.txt\n" >&2; exit 1' \
  > "$work/.devsecops/steps/guard.sh" || exit 1
commit "$work" config/protected.txt "$tmp/root-fail.log"
check 'the hook does not block a failing root commit' "$?" '0'
short=$(git -C "$work" rev-parse --short HEAD) || exit 1
log=$(cat "$tmp/root-fail.log")
assert_contains 'root commit failure names the commit' \
  "$log" "[FAIL] post-commit: commit $short failed the guard"
assert_contains 'root commit failure lists the protected path' \
  "$log" 'config/protected.txt'
assert_contains 'root commit failure says how to fix it' "$log" "$fix"

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
