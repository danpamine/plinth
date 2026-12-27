#!/usr/bin/env bash
# Self-tests for the dependencies step. Each case builds a small fixture
# project, changes one thing and checks that the step passes or fails.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/dependencies.sh
go_line=$(awk '/^go / { print; exit }' "$root/go.mod") || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-dependencies-step.XXXXXX") || exit 1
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

expect_pass() {
  local name=$1 fixture=$2
  if PROJECT_ROOT=$fixture bash "$step" >"$tmp/out.log" 2>&1; then
    ok "$name"
  else
    bad "$name: expected a pass"
    sed 's/^/    /' "$tmp/out.log" >&2
  fi
}

expect_fail() {
  local name=$1 fixture=$2 needle=$3
  if PROJECT_ROOT=$fixture bash "$step" >"$tmp/out.log" 2>&1; then
    bad "$name: expected a failure"
  elif grep -Fq -- "$needle" "$tmp/out.log"; then
    ok "$name"
  else
    bad "$name: output does not name '$needle'"
    sed 's/^/    /' "$tmp/out.log" >&2
  fi
}

# new_fixture DIR: a project with one direct Go module, one indirect module,
# one tool, and a registry that lists the direct module and the tool.
new_fixture() {
  local dir=$1
  mkdir -p "$dir/docs" "$dir/.devsecops" || exit 1
  cat >"$dir/go.mod" <<EOF
module example.com/fixture

$go_line

require (
	example.com/alpha v1.0.0
	example.com/indirect v0.1.0 // indirect
)
EOF
  cat >"$dir/.devsecops/tools.lock" <<'EOF'
version = 1

[tools.alpha]
version = "1.0.0"

[tools.alpha.archive]
x86_64-unknown-linux-gnu = "00"

[tools.alpha.sha256]
x86_64-unknown-linux-gnu = "00"
EOF
  write_registry "$dir" 'example.com/alpha' alpha
}

# write_registry DIR MODULES TOOLS: the module list and the tool list are
# separate arguments, each a space-separated list of names.
write_registry() {
  local dir=$1 modules=$2 tools=$3 name
  {
    printf '# Dependencies\n\n## Go modules\n\n'
    for name in $modules; do
      printf '### %s\n\n' "$name"
      printf -- '- **Solves**: fixture.\n'
      printf -- '- **Why not the standard library**: fixture.\n'
      printf -- '- **Maintenance cost**: fixture.\n'
      printf -- '- **Reason**: fixture.\n\n'
    done
    printf '## Tools\n\n'
    for name in $tools; do
      printf '### %s\n\n' "$name"
      printf -- '- **Solves**: fixture.\n'
      printf -- '- **Why not the standard library**: fixture.\n'
      printf -- '- **Maintenance cost**: fixture.\n'
      printf -- '- **Reason**: fixture.\n\n'
    done
  } >"$dir/docs/DEPENDENCIES.md"
}

clean=$tmp/clean
new_fixture "$clean"
expect_pass 'a complete registry passes' "$clean"

missing_module=$tmp/missing-module
new_fixture "$missing_module"
cat >>"$missing_module/go.mod" <<'EOF'

require example.com/single v1.2.3
EOF
expect_fail 'a direct requirement with no entry fails and is named' \
  "$missing_module" "module 'example.com/single'"

missing_grouped=$tmp/missing-grouped
new_fixture "$missing_grouped"
cat >>"$missing_grouped/go.mod" <<'EOF'

require (
	example.com/grouped v1.2.3
)
EOF
expect_fail 'a grouped requirement with no entry fails and is named' \
  "$missing_grouped" "module 'example.com/grouped'"

missing_comment=$tmp/missing-comment
new_fixture "$missing_comment"
cat >>"$missing_comment/go.mod" <<'EOF'

require example.com/commented v1.0.0 // trailing note
EOF
expect_fail 'a requirement with a trailing comment fails and is named' \
  "$missing_comment" "module 'example.com/commented'"

not_indirect=$tmp/not-indirect
new_fixture "$not_indirect"
cat >>"$not_indirect/go.mod" <<'EOF'

require example.com/not-indirect v1.0.0 // not indirect
EOF
expect_fail 'a comment that only mentions indirect still fails' \
  "$not_indirect" "module 'example.com/not-indirect'"

indirect_forms=$tmp/indirect-forms
new_fixture "$indirect_forms"
cat >>"$indirect_forms/go.mod" <<'EOF'

require (
	example.com/ind-tight v1.0.0 //indirect
	example.com/ind-note v1.0.0 // indirect; reason
)
EOF
expect_pass 'indirect comment variants need no entry' "$indirect_forms"

missing_quoted=$tmp/missing-quoted
new_fixture "$missing_quoted"
cat >>"$missing_quoted/go.mod" <<'EOF'

require "example.com/quoted" v1.0.0
EOF
expect_fail 'a quoted requirement with no entry fails and is named' \
  "$missing_quoted" "module 'example.com/quoted'"

replace_single=$tmp/replace-single
new_fixture "$replace_single"
cat >>"$replace_single/go.mod" <<'EOF'

replace example.com/alpha => example.com/fork v1.0.1
EOF
expect_fail 'a module renamed by replace fails and is named' \
  "$replace_single" "module 'example.com/fork'"

replace_grouped=$tmp/replace-grouped
new_fixture "$replace_grouped"
cat >>"$replace_grouped/go.mod" <<'EOF'

replace (
	example.com/alpha v1.0.0 => example.com/grouped-fork v1.0.2 // fork
)
EOF
expect_fail 'a module renamed in a grouped replace block fails and is named' \
  "$replace_grouped" "module 'example.com/grouped-fork'"

replace_indirect=$tmp/replace-indirect
new_fixture "$replace_indirect"
cat >>"$replace_indirect/go.mod" <<'EOF'

replace example.com/indirect => example.com/indirect-fork v0.2.0
EOF
expect_fail 'a replace target for an indirect module fails and is named' \
  "$replace_indirect" "module 'example.com/indirect-fork'"

replace_quoted=$tmp/replace-quoted
new_fixture "$replace_quoted"
cat >>"$replace_quoted/go.mod" <<'EOF'

replace "example.com/alpha" => "example.com/quoted-fork" v1.0.3
EOF
expect_fail 'a quoted replace target fails and is named' \
  "$replace_quoted" "module 'example.com/quoted-fork'"

replace_local=$tmp/replace-local
new_fixture "$replace_local"
cat >>"$replace_local/go.mod" <<'EOF'

replace example.com/alpha => ./local
EOF
expect_pass 'a local path replacement needs no entry' "$replace_local"

exclude_only=$tmp/exclude-only
new_fixture "$exclude_only"
cat >>"$exclude_only/go.mod" <<'EOF'

exclude example.com/bad v0.1.0
EOF
expect_pass 'an exclude directive needs no entry' "$exclude_only"

missing_tool=$tmp/missing-tool
new_fixture "$missing_tool"
cat >>"$missing_tool/.devsecops/tools.lock" <<'EOF'

[tools.beta]
version = "2.0.0"

[tools.beta.archive]
x86_64-unknown-linux-gnu = "00"

[tools.beta.sha256]
x86_64-unknown-linux-gnu = "00"
EOF
expect_fail 'a tool with no entry fails and is named' \
  "$missing_tool" "tool 'beta'"

stale_module=$tmp/stale-module
new_fixture "$stale_module"
write_registry "$stale_module" 'example.com/alpha example.com/gone' alpha
expect_fail 'an entry for a removed module fails' \
  "$stale_module" "entry 'example.com/gone' under '## Go modules'"

stale_tool=$tmp/stale-tool
new_fixture "$stale_tool"
write_registry "$stale_tool" 'example.com/alpha' 'alpha gone'
expect_fail 'an entry for a removed tool fails' \
  "$stale_tool" "entry 'gone' under '## Tools'"

wrong_section=$tmp/wrong-section
new_fixture "$wrong_section"
write_registry "$wrong_section" 'example.com/alpha alpha' ''
expect_fail 'a tool listed under the Go modules section fails' \
  "$wrong_section" "tool 'alpha'"

no_registry=$tmp/no-registry
new_fixture "$no_registry"
rm "$no_registry/docs/DEPENDENCIES.md"
expect_fail 'a missing registry fails' \
  "$no_registry" 'missing docs/DEPENDENCIES.md'

no_lock=$tmp/no-lock
new_fixture "$no_lock"
rm "$no_lock/.devsecops/tools.lock"
expect_fail 'a missing tools.lock fails' \
  "$no_lock" 'missing .devsecops/tools.lock'

no_gomod=$tmp/no-gomod
new_fixture "$no_gomod"
rm "$no_gomod/go.mod"
expect_fail 'a missing go.mod fails' \
  "$no_gomod" 'no go.mod at the project root'

bad_gomod=$tmp/bad-gomod
new_fixture "$bad_gomod"
printf 'not a valid go.mod\n' >"$bad_gomod/go.mod"
expect_fail 'an invalid go.mod fails' \
  "$bad_gomod" 'go mod edit -json failed'

expect_pass 'the plinth registry matches the repository' "$root"

runner=$(tr '\n' ' ' <"$root/.devsecops/runner.sh")
total=$((total + 1))
if grep -Eq "register_step 'pre-push ci' dependencies .*steps/dependencies.sh" \
  <<<"$runner"; then
  ok 'the runner registers the step in pre-push and ci'
else
  bad 'the runner does not register the step in pre-push and ci'
fi

printf '%d checks, %d failed\n' "$total" "$failures"
((failures == 0))
