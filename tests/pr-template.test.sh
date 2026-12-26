#!/usr/bin/env bash
# Self-tests for the pull request template: the file exists and keeps every
# section and checklist item that the engineering rules ask for.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
template=${PR_TEMPLATE:-$root/.github/PULL_REQUEST_TEMPLATE.md}

failures=0
total=0

assert_contains() {
  local name=$1 haystack=$2 needle=$3
  total=$((total + 1))
  if [[ $haystack == *"$needle"* ]]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: missing %s\n' "$name" "$needle"
    failures=$((failures + 1))
  fi
}

total=$((total + 1))
if [[ -f $template ]]; then
  printf '[ OK ] the template exists\n'
  text=$(cat "$template")
else
  printf '[FAIL] the template exists: missing %s\n' "$template"
  failures=$((failures + 1))
  text=''
fi

assert_contains 'section: Linked issue' "$text" '## Linked issue'
assert_contains 'Linked issue asks for Closes #' "$text" 'Closes #'
assert_contains 'section: What changed' "$text" '## What changed'
assert_contains 'section: How it was verified' "$text" \
  '## How it was verified'
assert_contains 'section: Co-authors' "$text" '## Co-authors'
assert_contains 'co-authors are credited in the text' "$text" \
  'commit trailers are not allowed'

# Each checklist item names its rule, so a reviewer can find it.
assert_contains 'item: one issue per pull request (ER-008)' "$text" \
  '- [ ] One issue per pull request (ER-008)'
assert_contains 'item: tests first (ER-004)' "$text" \
  '- [ ] Tests were written first (ER-004)'
assert_contains 'item: pre-push passes (ER-004)' "$text" \
  '- [ ] The `pre-push` pipeline passes (ER-004)'
assert_contains 'item: atomic commits, summary line only (ER-006)' "$text" \
  '- [ ] Atomic commits with a summary line only and no trailers (ER-006)'
assert_contains 'item: no secrets (ER-009)' "$text" \
  '- [ ] No secrets or personal data (ER-009)'
assert_contains 'item: reason for a new dependency (ER-003)' "$text" \
  '- [ ] A new dependency has a written reason (ER-003)'
assert_contains 'item: spec first (ER-001)' "$text" \
  '- [ ] A behavior change updated `docs/SPEC.md` first (ER-001)'
assert_contains 'item: protected files (ER-007)' "$text" \
  '- [ ] No protected file was committed by the agent (ER-007)'

# What an outside contributor needs to know. The text is joined into one line,
# so a sentence may wrap anywhere.
flat=${text//$'\n'/ }
assert_contains 'outside contributors: who they are' "$flat" \
  'An outside contributor takes an issue'
assert_contains 'outside contributors: help wanted label' "$flat" \
  '`help wanted`'
assert_contains 'outside contributors: good first issue label' "$flat" \
  '`good first issue`'
assert_contains 'outside contributors: claim in a comment' "$flat" \
  'after claiming it in a comment'
assert_contains 'section: Protected files' "$text" '## Protected files'
assert_contains 'a protected file is a proposal' "$flat" \
  'A protected file in this pull request is a proposal'
assert_contains 'the owner commits it signed' "$flat" \
  'the owner reviews it and commits it signed'

# The checks must fail on a template that lacks a part. The nested run sets
# PR_TEMPLATE, so it does not repeat this block.
if [[ -z ${PR_TEMPLATE:-} ]]; then
  broken=$(mktemp "${TMPDIR:-/tmp}/plinth-pr-template.XXXXXX") || exit 1
  trap 'rm -f "$broken"' EXIT HUP INT TERM
  printf '## Linked issue\n' >"$broken"
  total=$((total + 1))
  if PR_TEMPLATE=$broken bash "${BASH_SOURCE[0]}" >/dev/null 2>&1; then
    printf '[FAIL] a template that lacks parts is rejected\n'
    failures=$((failures + 1))
  else
    printf '[ OK ] a template that lacks parts is rejected\n'
  fi
fi

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
