#!/bin/sh
# Self-tests for hooks/post-commit, through real commits in throw-away
# repositories: a failing commit, a passing one, a missing guard step and a
# root commit.
set -u
LC_ALL=C
export LC_ALL
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GUARD_BASE

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd) || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-post-commit.XXXXXX") || exit 1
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

# Only this configuration applies inside the fixtures.
printf '[core]\n\thooksPath = hooks\n[user]\n\tname = Test\n%s\n' \
  '	email = test@example.com' > "$tmp/gitconfig" || exit 1
GIT_CONFIG_GLOBAL=$tmp/gitconfig
GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM

ssh-keygen -q -t ed25519 -N '' -C 'signer@example.com' -f "$tmp/key" \
  >/dev/null 2>&1 || exit 1

# new_repo <dir>: a repository with the real hook and no commit.
new_repo() {
  mkdir -p "$1/hooks" "$1/.devsecops/steps" "$1/config" || exit 1
  git init -q "$1" || exit 1
  install -m 755 "$root/hooks/post-commit" "$1/hooks/post-commit" || exit 1
}

# commit <repo> <path> <log>: commit one new file, keeping the hook output.
commit() {
  printf 'content\n' > "$1/$2" || exit 1
  git -C "$1" add -- "$2" || exit 1
  git -C "$1" commit -q -m 'chore: change' >"$3" 2>&1
}

fix='post-commit: fix: do not rewrite history; send the protected paths'
fix="$fix as a proposal for the owner to commit signed"

# A commit that fails the real guard step.
work=$tmp/failing
new_repo "$work"
install -m 644 "$root/.devsecops/steps/guard.sh" \
  "$work/.devsecops/steps/guard.sh" || exit 1
awk '{ print "signer@example.com", $1, $2 }' "$tmp/key.pub" \
  > "$work/allowed_signers" || exit 1
git -C "$work" add allowed_signers || exit 1
git -C "$work" -c core.hooksPath=/dev/null commit -q -m 'chore: base' ||
  exit 1

commit "$work" plain.txt "$tmp/passing.log"
check 'commit passing the guard succeeds' "$?" '0'
assert_not_contains 'passing commit reports no failure' \
  "$(cat "$tmp/passing.log")" '[FAIL]'

commit "$work" config/protected.txt "$tmp/failing.log"
check 'the hook does not block a failing commit' "$?" '0'
short=$(git -C "$work" rev-parse --short HEAD) || exit 1
log=$(cat "$tmp/failing.log")
assert_contains 'failure names the commit' \
  "$log" "[FAIL] post-commit: commit $short failed the guard"
assert_contains 'failure lists the protected path' \
  "$log" 'config/protected.txt'
assert_contains 'failure says how to fix it' "$log" "$fix"
(cd "$work" && ./hooks/post-commit) >/dev/null 2>&1
check 'the hook exits 0 after a guard failure' "$?" '0'

# A repository without the guard step.
work=$tmp/missing
new_repo "$work"
commit "$work" plain.txt "$tmp/missing.log"
check 'commit without a guard step succeeds' "$?" '0'
assert_contains 'missing guard step prints a warning' \
  "$(cat "$tmp/missing.log")" 'post-commit: guard step not found'
(cd "$work" && ./hooks/post-commit) >/dev/null 2>&1
check 'the hook exits 0 without a guard step' "$?" '0'

# A root commit: a stand-in guard records the tree of the base it receives.
work=$tmp/root-base
new_repo "$work"
printf '%s\n' 'git rev-parse --verify "$GUARD_BASE^{commit}^{tree}"' \
  > "$work/.devsecops/steps/guard.sh" || exit 1
commit "$work" plain.txt "$tmp/root-base.log"
check 'root commit succeeds' "$?" '0'
empty_tree=$(git -C "$work" hash-object -t tree /dev/null) || exit 1
check 'root commit is checked against the empty tree' \
  "$(cat "$tmp/root-base.log")" "$empty_tree"

# A root commit with the real guard step: the empty base has no
# allowed_signers, so the guard fails closed.
work=$tmp/root-guard
new_repo "$work"
install -m 644 "$root/.devsecops/steps/guard.sh" \
  "$work/.devsecops/steps/guard.sh" || exit 1
commit "$work" plain.txt "$tmp/root-guard.log"
check 'the hook does not block a root commit' "$?" '0'
short=$(git -C "$work" rev-parse --short HEAD) || exit 1
log=$(cat "$tmp/root-guard.log")
assert_contains 'root commit reaches the guard with a usable base' \
  "$log" 'guard: missing allowed_signers at the guard base'
assert_contains 'root commit failure names the commit' \
  "$log" "[FAIL] post-commit: commit $short failed the guard"

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
