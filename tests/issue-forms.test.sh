#!/usr/bin/env bash
# Self-tests for the issue forms: each form asks for its fields, marks them as
# required and adds its labels, blank issues are off and vulnerabilities go to
# the private advisory form.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
forms=${ISSUE_FORMS:-$root/.github/ISSUE_TEMPLATE}

failures=0
total=0

check() {
  local name=$1 actual=$2 expected=$3
  total=$((total + 1))
  if [[ $actual == "$expected" ]]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: expected "%s", got "%s"\n' "$name" "$expected" "$actual"
    failures=$((failures + 1))
  fi
}

# Prints the value of one top level key.
top() {
  [[ -f $forms/$1 ]] || return 0
  sed -n "s/^$2: //p" "$forms/$1"
}

# Prints "label|required" for every field that takes an answer, in order. The
# markdown blocks only show text, so they are left out.
fields() {
  [[ -f $forms/$1 ]] || return 0
  awk '
    function flush() {
      if (type != "" && type != "markdown") print label "|" required
      type = ""; label = ""; required = "optional"
    }
    /^  - type: / { flush(); type = $3; next }
    /^      label: / { sub(/^      label: /, ""); label = $0; next }
    /^      required: true$/ { required = "required" }
    END { flush() }
  ' "$forms/$1"
}

# Prints the whole file as one line with single spaces, so a sentence may wrap
# anywhere.
flat() {
  [[ -f $forms/$1 ]] || return 0
  tr -s ' \n' ' ' <"$forms/$1"
}

required() {
  printf '%s|required\n' "$@"
}

for form in task.yml idea.yml bug.yml config.yml; do
  check "$form exists" "$([[ -f $forms/$form ]] && printf yes || printf no)" yes
done

# GitHub does not offer a form without a name and a description.
for form in task.yml idea.yml bug.yml; do
  check "$form has a name" \
    "$([[ -n $(top "$form" name) ]] && printf yes || printf no)" yes
  check "$form has a description" \
    "$([[ -n $(top "$form" description) ]] && printf yes || printf no)" yes
done

check 'task: the sections of an issue, all required' "$(fields task.yml)" \
  "$(required 'Goal' 'Audience' 'Project rules' 'Spec reference' \
    'Acceptance criteria' 'Out of scope' 'Verification' \
    'Definition of done' 'Dependencies' 'Open questions')"
check 'task: labels' "$(top task.yml labels)" '["type: task"]'

check 'idea: problem and proposal' "$(fields idea.yml)" \
  "$(required 'What problem does it solve?' 'What do you propose?')"
check 'idea: labels' "$(top idea.yml labels)" \
  '["type: feature", "needs triage"]'
idea_rule='An idea becomes work only after a maintainer writes it into'
idea_rule="$idea_rule the spec"
check 'idea: says when it becomes work' \
  "$([[ $(flat idea.yml) == *"$idea_rule"* ]] && printf yes || printf no)" yes

check 'bug: command, expected and actual' "$(fields bug.yml)" \
  "$(required 'Command' 'Expected result' 'Actual result')"
check 'bug: labels' "$(top bug.yml labels)" '["type: bug", "needs triage"]'

check 'config: blank issues are off' \
  "$(top config.yml blank_issues_enabled)" false
advisory='https://github.com/danpamine/plinth/security/advisories/new'
check 'config: the contact link is the private advisory form' \
  "$([[ -f $forms/config.yml ]] &&
    sed -n 's/^    url: //p' "$forms/config.yml")" "$advisory"

# The checks must fail on forms that lack their parts. The nested run sets
# ISSUE_FORMS, so it does not repeat this block.
if [[ -z ${ISSUE_FORMS:-} ]]; then
  broken=$(mktemp -d "${TMPDIR:-/tmp}/plinth-issue-forms.XXXXXX") || exit 1
  trap 'rm -rf "$broken"' EXIT HUP INT TERM
  printf 'name: Broken\n' >"$broken/task.yml"
  rejected=yes
  ISSUE_FORMS=$broken bash "${BASH_SOURCE[0]}" >/dev/null 2>&1 && rejected=no
  check 'forms that lack parts are rejected' "$rejected" yes
fi

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
