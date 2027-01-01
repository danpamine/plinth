#!/usr/bin/env bash
# Self-tests for commit-messages.sh, the CI repeat of the commit-msg hook.
# Each case builds a fixture repository whose branch has the commits under test.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
script=$root/.devsecops/commit-messages.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-commit-messages.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

failures=0
total=0

ok() {
  total=$((total + 1))
  printf '[ OK ] %s\n' "$1"
}

bad() {
  total=$((total + 1))
  failures=$((failures + 1))
  printf '[FAIL] %s\n' "$1"
}

# new_fixture DIR: a repository with the hook, the scope list and one base
# commit. The hook runs from the fixture, so the script's root is the fixture.
new_fixture() {
  local dir=$1
  mkdir -p "$dir/hooks" "$dir/config" || exit 1
  cp "$root/hooks/commit-msg" "$dir/hooks/commit-msg" || exit 1
  cp "$root/config/commit-scopes.txt" "$dir/config/commit-scopes.txt" || exit 1
  git -C "$dir" init -q -b main || exit 1
  git -C "$dir" add . || exit 1
  commit "$dir" 'chore(config): add fixture files'
}

# commit DIR MESSAGE...: one empty commit; each message argument is a
# paragraph, so a second argument makes a body.
commit() {
  local dir=$1 args=() message
  shift
  for message in "$@"; do
    args+=(-m "$message")
  done
  git -C "$dir" -c user.name=fixture -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false commit -q --allow-empty --no-verify "${args[@]}" ||
    exit 1
}

run_range() {
  local dir=$1
  PROJECT_ROOT=$dir bash "$script" "$(git -C "$dir" rev-parse main)" \
    "$(git -C "$dir" rev-parse HEAD)" >"$tmp/out.log" 2>&1
}

expect_pass() {
  local name=$1 dir=$2
  if run_range "$dir"; then
    ok "$name"
  else
    bad "$name: expected a pass"
    sed 's/^/    /' "$tmp/out.log" >&2
  fi
}

expect_fail() {
  local name=$1 dir=$2 needle=$3
  if run_range "$dir"; then
    bad "$name: expected a failure"
  elif grep -Fq -- "$needle" "$tmp/out.log"; then
    ok "$name"
  else
    bad "$name: output does not name '$needle'"
    sed 's/^/    /' "$tmp/out.log" >&2
  fi
}

good=$tmp/good
new_fixture "$good"
git -C "$good" switch -q -c topic
commit "$good" 'feat(cli): add one thing'
commit "$good" 'fix(app): fix another thing'
expect_pass 'valid messages pass' "$good"

body=$tmp/body
new_fixture "$body"
git -C "$body" switch -q -c topic
commit "$body" 'feat(cli): add one thing'
commit "$body" 'fix(app): fix another thing' 'A body paragraph.'
expect_fail 'a commit with a body fails and is named' "$body" \
  'fix(app): fix another thing'

hash_body=$tmp/hash-body
new_fixture "$hash_body"
git -C "$hash_body" switch -q -c topic
commit "$hash_body" 'feat(cli): add one thing' '# hidden body'
expect_fail 'a commit with a # body fails and is named' "$hash_body" \
  'feat(cli): add one thing'

second_line=$tmp/second-line
new_fixture "$second_line"
git -C "$second_line" switch -q -c topic
commit "$second_line" $'feat(cli): add one thing\n# second line'
expect_fail 'a commit with a second non-empty # line fails' "$second_line" \
  'feat(cli): add one thing'

leading_hash=$tmp/leading-hash
new_fixture "$leading_hash"
git -C "$leading_hash" switch -q -c topic
commit "$leading_hash" $'# leading comment\nfeat(cli): add one thing'
expect_fail 'a commit with a leading # line fails' "$leading_hash" \
  '# leading comment'

whitespace_body=$tmp/whitespace-body
new_fixture "$whitespace_body"
git -C "$whitespace_body" switch -q -c topic
git -C "$whitespace_body" -c user.name=fixture \
  -c user.email=fixture@example.invalid -c commit.gpgsign=false \
  commit -q --allow-empty --no-verify --cleanup=verbatim \
  -m $'feat(cli): add one thing\n\n   ' || exit 1
expect_fail 'a commit with a whitespace-only body line fails' \
  "$whitespace_body" 'feat(cli): add one thing'

summary_blank=$tmp/summary-blank
new_fixture "$summary_blank"
git -C "$summary_blank" switch -q -c topic
git -C "$summary_blank" -c user.name=fixture \
  -c user.email=fixture@example.invalid -c commit.gpgsign=false \
  commit -q --allow-empty --no-verify --cleanup=verbatim \
  -m $'feat(cli): add one thing\n\n' || exit 1
expect_pass 'a summary-only commit with trailing blank lines passes' \
  "$summary_blank"

trailer=$tmp/trailer
new_fixture "$trailer"
git -C "$trailer" switch -q -c topic
commit "$trailer" 'feat(cli): add one thing' \
  'Co-Authored-By: Someone <someone@example.invalid>'
expect_fail 'a commit with a trailer fails and is named' "$trailer" \
  'feat(cli): add one thing'

format=$tmp/format
new_fixture "$format"
git -C "$format" switch -q -c topic
commit "$format" 'added a thing'
expect_fail 'a subject that is not type(scope): description fails' \
  "$format" 'added a thing'

scope=$tmp/scope
new_fixture "$scope"
git -C "$scope" switch -q -c topic
commit "$scope" 'feat(nowhere): add a thing'
expect_fail 'a scope outside the list fails' "$scope" 'feat(nowhere)'

first_bad=$tmp/first-bad
new_fixture "$first_bad"
git -C "$first_bad" switch -q -c topic
commit "$first_bad" 'bad subject'
commit "$first_bad" 'feat(cli): add one thing'
expect_fail 'an early bad commit is still found' "$first_bad" 'bad subject'

base_only=$tmp/base-only
new_fixture "$base_only"
git -C "$base_only" switch -q -c topic
expect_pass 'an empty range passes' "$base_only"

older=$tmp/older
new_fixture "$older"
commit "$older" 'old subject with no type'
git -C "$older" switch -q -c topic
commit "$older" 'feat(cli): add one thing'
expect_pass 'commits already on the base are not checked' "$older"

if PROJECT_ROOT=$good bash "$script" >"$tmp/out.log" 2>&1; then
  bad 'missing arguments fail'
else
  ok 'missing arguments fail'
fi

printf '%d checks, %d failed\n' "$total" "$failures"
((failures == 0))
