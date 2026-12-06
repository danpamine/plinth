#!/usr/bin/env bash
# Self-tests for the ast-rules-catalog step: every rule file has one catalog
# entry with a reason, and every entry has a rule file.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/ast-rules-catalog.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-ast-catalog.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

failures=0
total=0

check() {
  local name=$1 actual=$2 expected=$3
  total=$((total + 1))
  if [[ $actual == "$expected" ]]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: expected %s, got %s\n' "$name" "$expected" "$actual"
    failures=$((failures + 1))
  fi
}

check_failure() {
  local name=$1 actual=$2
  total=$((total + 1))
  if [ "$actual" -ne 0 ]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: expected a non-zero exit, got 0\n' "$name"
    failures=$((failures + 1))
  fi
}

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

# fixture <dir> <rule-id>...: a tree with those rule files and no catalog.
fixture() {
  local dir=$1 id
  shift
  mkdir -p "$dir/config/ast-grep/rules" "$dir/docs" || exit 1
  for id in "$@"; do
    printf 'id: %s\nlanguage: rust\n' "$id" \
      >"$dir/config/ast-grep/rules/$id.yml"
  done
}

entry() {
  printf -- "- \`%s\`: %s\n" "$1" "$2"
}

run_step() {
  local dir=$1 log=$2
  shift 2
  env "$@" PROJECT_ROOT="$dir" bash "$step" >"$log" 2>&1
}

# A catalog that matches the rule files passes.
ok=$tmp/ok
fixture "$ok" no-alpha no-beta
{
  printf '# AST rules\n\nIntro text.\n\n'
  entry no-alpha 'Alpha breaks determinism.'
  entry no-beta 'Beta hides failures.'
} >"$ok/docs/AST-RULES.md"
run_step "$ok" "$tmp/ok.log"
check 'matching catalog passes' "$?" '0'

# A rule file with no entry fails and is named.
unlisted=$tmp/unlisted
fixture "$unlisted" no-alpha no-beta
{
  printf '# AST rules\n\n'
  entry no-alpha 'Alpha breaks determinism.'
} >"$unlisted/docs/AST-RULES.md"
run_step "$unlisted" "$tmp/unlisted.log"
check_failure 'rule without entry fails' "$?"
assert_contains 'rule without entry is named' \
  "$(cat "$tmp/unlisted.log")" 'no-beta'

# An entry with no rule file fails and is named.
orphan=$tmp/orphan
fixture "$orphan" no-alpha
{
  printf '# AST rules\n\n'
  entry no-alpha 'Alpha breaks determinism.'
  entry no-gone 'The rule file was deleted.'
} >"$orphan/docs/AST-RULES.md"
run_step "$orphan" "$tmp/orphan.log"
check_failure 'entry without rule file fails' "$?"
assert_contains 'entry without rule file is named' \
  "$(cat "$tmp/orphan.log")" 'no-gone'

# An entry with no reason fails and is named, even before another entry.
bare=$tmp/bare
fixture "$bare" no-alpha no-beta
{
  printf -- "# AST rules\n\n- \`no-alpha\`:\n"
  entry no-beta 'Beta hides failures.'
} >"$bare/docs/AST-RULES.md"
run_step "$bare" "$tmp/bare.log"
check_failure 'entry without reason fails' "$?"
assert_contains 'entry without reason is named' \
  "$(cat "$tmp/bare.log")" 'no-alpha'

# A reason may continue on the indented lines below the item.
multi=$tmp/multi
fixture "$multi" no-alpha no-beta
{
  printf -- "# AST rules\n\n- \`no-alpha\`:\n  Alpha breaks\n  determinism.\n"
  entry no-beta 'Beta hides failures.'
} >"$multi/docs/AST-RULES.md"
run_step "$multi" "$tmp/multi.log"
check 'reason on continuation lines passes' "$?" '0'

# A heading is not an entry.
heading=$tmp/heading
fixture "$heading" no-alpha
printf '# AST rules\n\n## no-alpha\n\nAlpha breaks determinism.\n' \
  >"$heading/docs/AST-RULES.md"
run_step "$heading" "$tmp/heading.log"
check_failure 'heading entry format is rejected' "$?"
assert_contains 'heading format names the rule' \
  "$(cat "$tmp/heading.log")" 'no-alpha'

# A missing catalog fails.
nocat=$tmp/nocat
fixture "$nocat" no-alpha
run_step "$nocat" "$tmp/nocat.log"
check_failure 'missing catalog fails' "$?"
assert_contains 'missing catalog is reported' \
  "$(cat "$tmp/nocat.log")" 'AST-RULES.md'

# A duplicated entry fails.
dup=$tmp/dup
fixture "$dup" no-alpha
{
  printf '# AST rules\n\n'
  entry no-alpha 'Alpha breaks determinism.'
  entry no-alpha 'Said twice.'
} >"$dup/docs/AST-RULES.md"
run_step "$dup" "$tmp/dup.log"
check_failure 'duplicate entry fails' "$?"
assert_contains 'duplicate entry is named' "$(cat "$tmp/dup.log")" 'no-alpha'

# pre-commit skips without staged rule, test or catalog files, and runs
# when one is staged.
repo=$tmp/repo
fixture "$repo" no-alpha
mkdir -p "$repo/config/ast-grep/tests"
{
  printf '# AST rules\n\n'
  entry no-alpha 'Alpha breaks determinism.'
} >"$repo/docs/AST-RULES.md"
printf 'other\n' >"$repo/other.txt"
git -C "$repo" init -q || exit 1
git -C "$repo" add . || exit 1
git -C "$repo" -c user.name=t -c user.email=t@example.com \
  commit -q -m 'chore(config): fixture' || exit 1
printf 'changed\n' >>"$repo/other.txt"
git -C "$repo" add other.txt
run_step "$repo" "$tmp/skip.log" RUNNER_MODE=pre-commit
check 'pre-commit skips with nothing relevant staged' "$?" '10'
for path in config/ast-grep/rules/no-alpha.yml \
  config/ast-grep/tests/no-alpha-test.yml docs/AST-RULES.md; do
  printf '# touched\n' >>"$repo/$path"
  git -C "$repo" add "$path"
  run_step "$repo" "$tmp/staged.log" RUNNER_MODE=pre-commit
  check "pre-commit runs when $path is staged" "$?" '0'
  git -C "$repo" reset -q -- "$path"
  git -C "$repo" checkout -q -- "$path" 2>/dev/null || rm -f "$repo/$path"
done
run_step "$repo" "$tmp/ci.log" RUNNER_MODE=ci
check 'ci never skips' "$?" '0'

# The catalog of this repository matches its rule files.
PROJECT_ROOT=$root bash "$step" >"$tmp/real.log" 2>&1
check 'repository catalog matches the rule files' "$?" '0'

# Runner registration: pre-commit and ci, never pre-push.
runner=$root/.devsecops/runner.sh
line=$(grep -B1 "steps/ast-rules-catalog.sh" "$runner" | head -1)
assert_contains 'runner registers the step for pre-commit and ci' \
  "$line" "register_step 'pre-commit ci' ast-rules-catalog"

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
