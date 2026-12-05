#!/bin/sh
# Self-tests for hooks/post-commit. The hook must report a guard failure for
# the commit just created, but must never block the commit (Git ignores its
# exit status). Fixture keys are generated locally; no owner key is read.
set -u
LC_ALL=C
export LC_ALL

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd) || exit 1
hook=$root/hooks/post-commit
step=$root/.devsecops/steps/guard.sh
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
      printf '%s\n' "$haystack" | sed 's/^/    /' >&2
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

check 'post-commit hook exists' \
  "$([ -f "$hook" ] && printf yes || printf no)" yes
check 'post-commit hook is executable' \
  "$([ -x "$hook" ] && printf yes || printf no)" yes

key=$tmp/signer
ssh-keygen -q -t ed25519 -N '' -C 'signer@example.com' -f "$key" \
  >/dev/null 2>&1 || exit 1

make_repo() {
  dir=$1
  mkdir -p "$dir/hooks" "$dir/.devsecops/steps" || exit 1
  git init -q "$dir" || exit 1
  git -C "$dir" config user.email test@example.com || exit 1
  git -C "$dir" config user.name Test || exit 1
  printf '# Fixture\n\nBase.\n' > "$dir/README.md" || exit 1
  bash "$step" --signer-key "$key.pub" > "$dir/allowed_signers" || exit 1
  git -C "$dir" add README.md allowed_signers || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q -m 'chore(repo): base' \
    || exit 1
  cp "$hook" "$dir/hooks/" || exit 1
  cp "$step" "$dir/.devsecops/steps/" || exit 1
}

commit_protected() {
  dir=$1
  kind=$2
  printf 'changed\n' > "$dir/AGENTS.md" || exit 1
  git -C "$dir" add AGENTS.md || exit 1
  case $kind in
    unsigned)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c commit.gpgsign=false \
        commit -q -m 'docs(agents): change rules'
      ;;
    signed)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
        -c user.signingkey="$key.pub" commit -q -S \
        -m 'docs(agents): signed change'
      ;;
  esac
}

run_hook() {
  dir=$1
  (cd "$dir" && ./hooks/post-commit) 2>&1
}

unsigned=$tmp/unsigned
make_repo "$unsigned"
commit_protected "$unsigned" unsigned
output=$(run_hook "$unsigned")
rc=$?
check 'post-commit exits 0 for an unsigned protected commit' "$rc" 0
assert_contains 'post-commit reports the guard failure' "$output" \
  'unsigned or untrusted'
assert_contains 'post-commit names the protected file' "$output" 'AGENTS.md'

signed=$tmp/signed
make_repo "$signed"
commit_protected "$signed" signed
output=$(run_hook "$signed")
rc=$?
check 'post-commit exits 0 for a signed protected commit' "$rc" 0
assert_not_contains 'post-commit does not warn on a signed commit' "$output" \
  'unsigned or untrusted'

clean=$tmp/clean
make_repo "$clean"
printf 'docs\n' > "$clean/README.md" || exit 1
git -C "$clean" add README.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$clean" commit -q -m 'docs(repo): note' \
  || exit 1
output=$(run_hook "$clean")
rc=$?
check 'post-commit exits 0 for an unprotected commit' "$rc" 0
assert_not_contains 'post-commit is quiet for an unprotected commit' \
  "$output" 'unsigned or untrusted'

initial=$tmp/initial
mkdir -p "$initial/hooks" "$initial/.devsecops/steps" || exit 1
git init -q "$initial" || exit 1
git -C "$initial" config user.email test@example.com || exit 1
git -C "$initial" config user.name Test || exit 1
cp "$hook" "$initial/hooks/" || exit 1
cp "$step" "$initial/.devsecops/steps/" || exit 1
printf '# Fixture\n' > "$initial/README.md" || exit 1
git -C "$initial" add README.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$initial" commit -q -m 'chore(repo): init' \
  || exit 1
output=$(run_hook "$initial")
rc=$?
check 'post-commit exits 0 for the initial commit' "$rc" 0

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
