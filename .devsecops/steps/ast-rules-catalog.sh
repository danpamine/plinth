#!/usr/bin/env bash
# Pipeline step: docs/AST-RULES.md has one entry with a reason for every
# file in config/ast-grep/rules/, and no entry without a rule file.
# An entry is a list item "- `rule-id`: reason"; the reason may continue on
# the indented lines below.
set -u -o pipefail
root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 1
cd "$root" || exit 1
# shellcheck source=../lib/staged.sh
source "$here/../lib/staged.sh"
staged_skip_unless 'rule, test or catalog files' \
  '^config/ast-grep/.*$' '^docs/AST-RULES\.md$'
rules_dir=config/ast-grep/rules
catalog=docs/AST-RULES.md

[[ -f $catalog ]] || {
  printf 'ast-rules-catalog: %s does not exist\n' "$catalog" >&2
  exit 1
}

problems=''
entries=$(awk '
  function close_entry() {
    if (id != "") print id, (reason ? "reason" : "bare")
    id = ""
  }
  /^- `[A-Za-z0-9_-]+`:/ {
    close_entry()
    id = $2
    gsub(/[`:]/, "", id)
    text = $0
    sub(/^- `[A-Za-z0-9_-]+`:/, "", text)
    reason = (text ~ /[^[:space:]]/)
    next
  }
  id != "" && /^[[:space:]]+[^[:space:]]/ { reason = 1; next }
  { close_entry() }
  END { close_entry() }
' "$catalog")

seen=$'\n'
while read -r id state; do
  [[ -n $id ]] || continue
  if [[ $seen == *$'\n'"$id"$'\n'* ]]; then
    problems+="entry $id is duplicated in $catalog"$'\n'
    continue
  fi
  seen+="$id"$'\n'
  [[ -f $rules_dir/$id.yml ]] ||
    problems+="entry $id has no rule file ($rules_dir/$id.yml)"$'\n'
  [[ $state == reason ]] ||
    problems+="entry $id has no reason in $catalog"$'\n'
done <<<"$entries"

for rule in "$rules_dir"/*.yml; do
  [[ -e $rule ]] || continue
  id=$(basename "$rule" .yml)
  [[ $seen == *$'\n'"$id"$'\n'* ]] ||
    problems+="rule $id has no entry in $catalog"$'\n'
done

if [[ -n $problems ]]; then
  printf '%s' "$problems" >&2
  printf 'ast-rules-catalog: %s and %s diverge\n' "$catalog" "$rules_dir" >&2
  exit 1
fi
printf 'ast-rules-catalog: every rule has a catalog entry\n'
