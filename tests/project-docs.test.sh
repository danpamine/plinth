#!/usr/bin/env bash
# Self-tests for docs/LABELS.md and docs/PROJECT-BOARD.md: every label is
# listed under its group with its meaning, and the board document states the
# fields, the statuses, the release rule and the order of the cards. The label
# list is a copy of the repository's, because tests never use the network.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
labels=${LABELS_DOC:-$root/docs/LABELS.md}
board=${BOARD_DOC:-$root/docs/PROJECT-BOARD.md}

failures=0
total=0

pass() {
  total=$((total + 1))
  printf '[ OK ] %s\n' "$1"
}

fail() {
  total=$((total + 1))
  failures=$((failures + 1))
  printf '[FAIL] %s\n' "$1"
}

assert_contains() {
  local name=$1 haystack=$2 needle=$3
  if [[ $haystack == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name: missing $needle"
  fi
}

# Prints the file as one line with single spaces, so a sentence or a list item
# may wrap anywhere.
flatten() {
  tr -s ' \n' ' ' <"$1"
}

# Prints the body of one level 2 section of a flattened document.
section() {
  local text=$1 heading="## $2 "
  [[ $text == *"$heading"* ]] || return 0
  text=${text#*"$heading"}
  printf '%s ' "${text%% \#\# *}"
}

for doc in "$labels" "$board"; do
  if [[ -f $doc ]]; then
    pass "${doc##*/} exists"
  else
    fail "${doc##*/} exists: missing $doc"
  fi
done

labels_text=''
[[ -f $labels ]] && labels_text=$(flatten "$labels")
board_text=''
[[ -f $board ]] && board_text=$(flatten "$board")

# group|label|meaning
expected=0
while IFS='|' read -r group label meaning; do
  expected=$((expected + 1))
  assert_contains "$group: $label" "$(section "$labels_text" "$group")" \
    "- \`$label\`: $meaning "
done <<'EOF'
Type|type: task|Small unit of work: one pull request, 4 hours or less.
Type|type: spike|Time-boxed research; the output is a written decision (ADR).
Type|type: bug|Something is broken compared to the spec.
Type|type: feature|New behavior proposed by the community (needs a spec first).
Type|type: docs|Documentation only.
Type|type: chore|Maintenance, tooling, CI, dependencies.
Area|area: governance|Pipeline, hooks, guard, AST rules, repository rules.
Area|area: domain|Pure model: packs, manifest, lock, file classes, plan.
Area|area: app|Use cases and ports.
Area|area: cli|Command line and file-system adapters.
Area|area: packs|Pack content for generated projects.
Area|area: contracts|Contracts of generated projects: schemas, catalogs, messages.
Area|area: infra|Release and runtime setup.
Area|area: docs|README, guides, runbooks, ADRs.
Priority|priority: high|Do now; it blocks other work.
Priority|priority: medium|Needed for the current milestone.
Priority|priority: low|Later; nice to have.
Size|size: xs|About 1 hour or less.
Size|size: s|About 2 hours.
Size|size: m|About 4 hours (the maximum for a task).
Readiness (SDD)|sdd: ready|Spec is complete; can start without asking questions.
Readiness (SDD)|sdd: needs-clarification|Open questions remain; do not start yet.
Who can take it|needs decision|A maintainer must decide before work starts.
Who can take it|maintainers only|Needs signed protected-file commits or a maintainer decision.
Who can take it|touches: protected files|Changes files only a signed maintainer commit may change.
Who can take it|good first issue|Good for newcomers; small, clear and mentored.
Who can take it|help wanted|Open to external contributors: comment to claim it.
Triage and defaults|needs triage|New issue; a maintainer has not reviewed it yet.
Triage and defaults|duplicate|This issue already exists.
Triage and defaults|invalid|This does not seem right.
Triage and defaults|question|Further information is requested.
Triage and defaults|wontfix|This will not be worked on.
EOF

# A label that the repository does not have must not be listed.
listed=0
[[ -f $labels ]] && listed=$(grep -c '^- `' "$labels")
if ((listed == expected)); then
  pass 'no label beyond the repository list'
else
  fail "no label beyond the repository list: $listed listed, $expected exist"
fi

fields=$(section "$board_text" 'Fields')
assert_contains 'the board is Project 3' "$board_text" \
  'https://github.com/users/danpamine/projects/3'
assert_contains 'one custom field, Status' "$fields" \
  'Project 3 has one custom field, Status'
assert_contains 'the status options' "$fields" \
  'Backlog, Ready, In progress, In review and Done'
assert_contains 'priority, size and type are labels' "$fields" \
  'Priority, size and type are labels, not fields'
assert_contains 'Milestone is built in' "$fields" \
  'The Milestone column is the built-in field'

statuses=$(section "$board_text" 'What each status means')
for status in Backlog Ready 'In progress' 'In review' 'Done'; do
  assert_contains "meaning of $status" "$statuses" "- **$status:** "
done

ready=$(section "$board_text" 'What "Ready" means')
assert_contains 'ready: the label' "$ready" 'the label `sdd: ready`'
assert_contains 'ready: no open blocker' "$ready" 'no open blocker'

next=$(section "$board_text" 'How to pick the next issue')
assert_contains 'pick from the Ready column' "$next" 'the Ready column'
if [[ $next == *'1. Milestone'*'2. Priority'*'3. How many issues it unblocks'*\
'4. Issue number'* ]]; then
  pass 'order of the cards'
else
  fail 'order of the cards: milestone, priority, unblocks, number'
fi

release=$(section "$board_text" 'Release rule')
assert_contains 'a milestone is a version' "$release" \
  'A milestone is a version and its title is the tag'
assert_contains 'review and release issues' "$release" \
  'Each milestone has a review issue and a release issue'
assert_contains 'a high-priority slip is a patch release' "$release" \
  'high priority becomes a patch release'
assert_contains 'any other slip moves on' "$release" \
  'any other moves to the next release'

# The maintainer's tooling is not part of the repository.
if [[ -f $board ]] && ! grep -qE '\.(sh|py|js|ts|rb|ps1)\b|scripts?/' "$board"
then
  pass 'the board document names no script'
else
  fail 'the board document names no script'
fi

# The checks must fail on documents that lack their parts. The nested run sets
# LABELS_DOC, so it does not repeat this block.
if [[ -z ${LABELS_DOC:-} ]]; then
  broken=$(mktemp "${TMPDIR:-/tmp}/plinth-project-docs.XXXXXX") || exit 1
  trap 'rm -f "$broken"' EXIT HUP INT TERM
  printf '## Type\n' >"$broken"
  if LABELS_DOC=$broken BOARD_DOC=$broken \
    bash "${BASH_SOURCE[0]}" >/dev/null 2>&1; then
    fail 'documents that lack parts are rejected'
  else
    pass 'documents that lack parts are rejected'
  fi
fi

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
