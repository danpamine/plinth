#!/usr/bin/env bash
# Self-test for docs/reviews/v0.0.3.md: every finding has a severity, the
# owner's verdict and either the commit that fixes it or a follow-up issue
# with its milestone. A high-severity follow-up goes to the patch milestone.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
doc=${REVIEW_DOC:-$root/docs/reviews/v0.0.3.md}

failures=0
total=0

check() {
  local name=$1
  shift
  total=$((total + 1))
  if "$@"; then
    printf '[ OK ] %s\n' "$name"
  else
    failures=$((failures + 1))
    printf '[FAIL] %s\n' "$name"
  fi
}

has_line() { grep -qE -- "$2" <<<"$1"; }

text=''
[[ -f $doc ]] && text=$(<"$doc")
check 'the review file exists' test -f "$doc"
for heading in Method Findings 'Community profile'; do
  check "section $heading" has_line "$text" "^## $heading\$"
done
for milestone in v0.0.2 v0.0.3; do
  check "covers $milestone" has_line "$text" "^- Scope: .*$milestone"
done

finding=''
block=''
count=0

check_finding() {
  [[ -n $finding ]] || return 0
  count=$((count + 1))
  check "$finding: severity" has_line "$block" \
    '^- Severity: (high|medium|low)$'
  check "$finding: owner verdict" has_line "$block" \
    '^- Owner verdict: (must-fix|should-fix|note)\.?$'
  if has_line "$block" "^- Fix: commit \`[0-9a-f]{7,40}\`"; then
    return 0
  fi
  check "$finding: follow-up issue" has_line "$block" '^- Follow-up: #[0-9]+'
  if has_line "$block" '^- Severity: high$'; then
    check "$finding: patch milestone" has_line "$block" \
      '^- Milestone: v0\.0\.5$'
  else
    check "$finding: release milestone" has_line "$block" \
      '^- Milestone: v[0-9]+\.[0-9]+\.[0-9]+$'
  fi
}

while IFS= read -r line; do
  case $line in
    '### F-'*)
      check_finding
      finding=${line#'### '}
      finding=${finding%% *}
      block=''
      ;;
    '## '*)
      check_finding
      finding=''
      ;;
    *) block+=$line$'\n' ;;
  esac
done <<<"$text"
check_finding

check 'at least one finding' test "$count" -gt 0

# The checks must fail on a finding with no verdict and no follow-up. The
# nested run sets REVIEW_DOC, so it does not repeat this block.
if [[ -z ${REVIEW_DOC:-} ]]; then
  broken=$(mktemp "${TMPDIR:-/tmp}/plinth-review-doc.XXXXXX") || exit 1
  trap 'rm -f "$broken"' EXIT HUP INT TERM
  printf '## Findings\n\n### F-01 x\n\n- Severity: high\n' >"$broken"
  rejected() { ! REVIEW_DOC=$broken bash "${BASH_SOURCE[0]}" >/dev/null 2>&1; }
  check 'a finding without a verdict is rejected' rejected
fi

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
