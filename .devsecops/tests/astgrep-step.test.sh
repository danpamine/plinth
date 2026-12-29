#!/usr/bin/env bash
# Self-tests for the ast-grep step: rule examples and a code scan.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/astgrep.sh
runner=$root/.devsecops/runner.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-astgrep.XXXXXX") || exit 1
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
    printf '%s\n' "$haystack" | sed 's/^/    /' >&2
    failures=$((failures + 1))
  fi
}

assert_not_contains() {
  local name=$1 haystack=$2 needle=$3
  total=$((total + 1))
  if [[ $haystack != *"$needle"* ]]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: unexpected %s\n' "$name" "$needle"
    failures=$((failures + 1))
  fi
}

write_config() {
  local dir=$1
  mkdir -p "$dir/config/ast-grep/rules" "$dir/config/ast-grep/tests" || exit 1
  cat > "$dir/config/ast-grep/sgconfig.yml" <<'EOF'
ruleDirs:
  - rules
testConfigs:
  - testDir: tests
EOF
}

write_rule() {
  local dir=$1
  cp "$root/config/ast-grep/rules/no-comments.yml" \
    "$dir/config/ast-grep/rules/" || exit 1
}

write_test() {
  local dir=$1 valid=$2 invalid=$3
  cat > "$dir/config/ast-grep/tests/no-comments-test.yml" <<EOF
id: no-comments
valid:
  - |
$valid
invalid:
  - |
$invalid
EOF
}

make_module() {
  local dir=$1 body=$2
  mkdir -p "$dir/internal/domain" || exit 1
  cat > "$dir/go.mod" <<'EOF'
module fixture

go 1.27.5
EOF
  printf '%s\n' "$body" > "$dir/internal/domain/sample.go"
}

run_step() {
  local fixture=$1 log=$2
  PROJECT_ROOT="$fixture" bash "$step" >"$log" 2>&1
}

clean=$tmp/clean
write_config "$clean"
write_rule "$clean"
write_test "$clean" \
  '    package domain
    func Answer() int { return 42 }' \
  '    package domain
    // forbidden comment
    func Answer() int { return 42 }'
make_module "$clean" 'package domain

func Answer() int { return 42 }'
run_step "$clean" "$tmp/clean.log"
check 'clean fixture passes' "$?" '0'

violation=$tmp/violation
write_config "$violation"
write_rule "$violation"
write_test "$violation" \
  '    package domain
    func Answer() int { return 42 }' \
  '    package domain
    // forbidden comment
    func Answer() int { return 42 }'
make_module "$violation" 'package domain

// forbidden comment
func Answer() int { return 42 }'
run_step "$violation" "$tmp/violation.log"
rc=$?
check_failure 'violating code fails the step' "$rc"
assert_contains 'violation names the rule' \
  "$(cat "$tmp/violation.log")" 'no-comments'

missing_invalid=$tmp/missing-invalid
write_config "$missing_invalid"
write_rule "$missing_invalid"
cat > "$missing_invalid/config/ast-grep/tests/no-comments-test.yml" <<'EOF'
id: no-comments
valid:
  - |
    package domain
    func Answer() int { return 42 }
invalid: []
EOF
make_module "$missing_invalid" 'package domain

func Answer() int { return 42 }'
run_step "$missing_invalid" "$tmp/missing-invalid.log"
rc=$?
check_failure 'rule without failing example fails' "$rc"
assert_contains 'missing example is reported' \
  "$(cat "$tmp/missing-invalid.log")" 'invalid example'

# Runner registration: pre-commit and ci, never pre-push. Use a fixture
# tree so repository rule violations do not break this step's own test.
runner_root=$tmp/runner-root
mkdir -p "$runner_root/.devsecops/lib" "$runner_root/.devsecops/steps"   "$runner_root/config/ast-grep/rules" "$runner_root/config/ast-grep/tests"   "$runner_root/hooks/tests" "$runner_root/internal/domain"
cp "$root/.devsecops/runner.sh" "$root/.devsecops/engine.sh"   "$root/.devsecops/logging.sh" "$runner_root/.devsecops/" || exit 1
cp "$root/.devsecops/lib/staged.sh" "$runner_root/.devsecops/lib/" || exit 1
for step in "$root"/.devsecops/steps/*.sh; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$runner_root/.devsecops/steps/${step##*/}"
done
cp "$root/.devsecops/steps/astgrep.sh" "$runner_root/.devsecops/steps/" || exit 1
printf '#!/usr/bin/env bash\nexit 0\n' > "$runner_root/hooks/tests/noop.test.sh"
cat > "$runner_root/config/ast-grep/sgconfig.yml" <<'EOF'
ruleDirs:
  - rules
testConfigs:
  - testDir: tests
EOF
cp "$root/config/ast-grep/rules/no-comments.yml" \
  "$runner_root/config/ast-grep/rules/" || exit 1
cp "$root/config/ast-grep/tests/no-comments-test.yml" \
  "$runner_root/config/ast-grep/tests/" || exit 1
printf 'package domain\n\nfunc Answer() int { return 42 }\n' \
  > "$runner_root/internal/domain/sample.go"

for mode in pre-commit pre-push ci; do
  output=$(
    cd "$runner_root" || exit 1
    RUNNER_COLOR=never "$runner_root/.devsecops/runner.sh" "$mode" 2>&1
  )
  rc=$?
  check "$mode runner exits 0" "$rc" '0'
  if [ "$mode" = pre-push ]; then
    assert_not_contains 'pre-push has no ast-grep step' "$output" 'ast-grep'
  else
    assert_contains "$mode registers ast-grep" "$output" 'ast-grep'
  fi
done

# Go pre-commit and ci behavior without .github/workflows/.
init_go_fixture() {
  local dir=$1
  mkdir -p "$dir/.devsecops/lib" "$dir/config/ast-grep/rules" \
    "$dir/config/ast-grep/tests" || exit 1
  cp "$root/.devsecops/lib/staged.sh" "$dir/.devsecops/lib/staged.sh" || exit 1
  cp "$root/config/ast-grep/rules/no-comments.yml" \
    "$dir/config/ast-grep/rules/" || exit 1
  cp "$root/config/ast-grep/tests/no-comments-test.yml" \
    "$dir/config/ast-grep/tests/" || exit 1
  cat > "$dir/config/ast-grep/sgconfig.yml" <<'EOF'
ruleDirs:
  - rules
testConfigs:
  - testDir: tests
EOF
  (
    cd "$dir" || exit 1
    git init -q . || exit 1
    git config user.email test@example.com
    git config user.name test
    git add .devsecops config || exit 1
    git commit -q -m init || exit 1
  ) || exit 1
}

run_step_in_mode() {
  local fixture=$1 mode=$2 log=$3
  (
    cd "$fixture" || exit 1
    PROJECT_ROOT="$fixture" RUNNER_MODE="$mode" \
      bash "$root/.devsecops/steps/astgrep.sh"
  ) >"$log" 2>&1
}

go_comment=$tmp/go-comment
init_go_fixture "$go_comment"
mkdir -p "$go_comment/internal/domain" || exit 1
cat > "$go_comment/internal/domain/sample.go" <<'EOF'
package domain

// forbidden comment
func Answer() int { return 42 }
EOF
(cd "$go_comment" && git add internal/domain/sample.go)
run_step_in_mode "$go_comment" pre-commit "$tmp/go-comment.log"
rc=$?
check_failure 'staged Go comment fails in pre-commit' "$rc"
total=$((total + 1))
if [ "$rc" -ne 10 ]; then
  printf '[ OK ] staged Go comment is not skipped\n'
else
  printf '[FAIL] staged Go comment is not skipped: exited 10\n'
  failures=$((failures + 1))
fi
assert_contains 'staged Go comment names the rule' \
  "$(cat "$tmp/go-comment.log")" 'no-comments'
assert_not_contains 'staged Go comment does not print SKIP' \
  "$(cat "$tmp/go-comment.log")" 'SKIP'

go_markdown=$tmp/go-markdown
init_go_fixture "$go_markdown"
printf '# note\n' > "$go_markdown/notes.md"
(cd "$go_markdown" && git add notes.md)
run_step_in_mode "$go_markdown" pre-commit "$tmp/go-markdown.log"
check 'staged Markdown only skips in pre-commit' "$?" '10'

go_ci=$tmp/go-ci
init_go_fixture "$go_ci"
mkdir -p "$go_ci/internal/domain" || exit 1
cat > "$go_ci/internal/domain/sample.go" <<'EOF'
package domain

func Answer() int { return 42 }
EOF
(cd "$go_ci" && git add internal/domain/sample.go)
run_step_in_mode "$go_ci" ci "$tmp/go-ci.log"
check 'ci with Go files and no crates passes' "$?" '0'
assert_not_contains 'ci with Go files does not print nothing to scan' \
  "$(cat "$tmp/go-ci.log")" 'nothing to scan'

go_ci_violation=$tmp/go-ci-violation
init_go_fixture "$go_ci_violation"
mkdir -p "$go_ci_violation/internal/domain" || exit 1
cat > "$go_ci_violation/internal/domain/sample.go" <<'EOF'
package domain

// forbidden comment
func Answer() int { return 42 }
EOF
(cd "$go_ci_violation" && git add internal/domain/sample.go)
run_step_in_mode "$go_ci_violation" ci "$tmp/go-ci-violation.log"
rc=$?
check_failure 'ci with Go comment and no crates fails' "$rc"
assert_contains 'ci Go violation names the rule' \
  "$(cat "$tmp/go-ci-violation.log")" 'no-comments'
assert_not_contains 'ci Go violation does not print nothing to scan' \
  "$(cat "$tmp/go-ci-violation.log")" 'nothing to scan'

# Build the marker in parts so this test file does not match the guard itself.
ignore_marker='ast-grep''-ignore'

write_fs_rule_and_test() {
  local dir=$1
  cp "$root/config/ast-grep/rules/no-filesystem-or-process-in-layers.yml" \
    "$dir/config/ast-grep/rules/" || exit 1
  cp "$root/config/ast-grep/tests/no-filesystem-or-process-in-layers-test.yml" \
    "$dir/config/ast-grep/tests/" || exit 1
}

suppressed=$tmp/suppressed
write_config "$suppressed"
write_fs_rule_and_test "$suppressed"
make_module "$suppressed" "package domain

import (
	// $ignore_marker
	\"os\"
)

func Args() []string { return os.Args }"
PROJECT_ROOT="$suppressed" bash "$root/.devsecops/steps/astgrep.sh" \
  >"$tmp/suppressed.log" 2>&1
rc=$?
check_failure 'suppression comment fails the step' "$rc"
assert_contains 'suppression failure names the directive' \
  "$(cat "$tmp/suppressed.log")" "$ignore_marker"

suppressed_bash=$tmp/suppressed-bash
write_config "$suppressed_bash"
write_fs_rule_and_test "$suppressed_bash"
make_module "$suppressed_bash" 'package domain

func Answer() int { return 42 }'
mkdir -p "$suppressed_bash/hooks" || exit 1
printf '#!/usr/bin/env bash\n# %s\nset -u -o pipefail\n' "$ignore_marker" \
  > "$suppressed_bash/hooks/pre-commit"
PROJECT_ROOT="$suppressed_bash" bash "$root/.devsecops/steps/astgrep.sh" \
  >"$tmp/suppressed-bash.log" 2>&1
rc=$?
check_failure 'suppression comment in hook fails the step' "$rc"
assert_contains 'hook suppression failure names the directive' \
  "$(cat "$tmp/suppressed-bash.log")" "$ignore_marker"

dot_ignore=$tmp/dot-ignore
write_config "$dot_ignore"
write_rule "$dot_ignore"
write_test "$dot_ignore" \
  '    package domain
    func Answer() int { return 42 }' \
  '    package domain
    // forbidden comment
    func Answer() int { return 42 }'
make_module "$dot_ignore" 'package domain

// forbidden comment
func Answer() int { return 42 }'
printf 'internal/\n' > "$dot_ignore/.ignore"
PROJECT_ROOT="$dot_ignore" bash "$root/.devsecops/steps/astgrep.sh" \
  >"$tmp/dot-ignore.log" 2>&1
rc=$?
check_failure 'violation hidden by .ignore still fails' "$rc"
assert_contains '.ignore violation names the rule' \
  "$(cat "$tmp/dot-ignore.log")" 'error[no-comments]'

git_ignore=$tmp/git-ignore
write_config "$git_ignore"
write_rule "$git_ignore"
write_test "$git_ignore" \
  '    package domain
    func Answer() int { return 42 }' \
  '    package domain
    // forbidden comment
    func Answer() int { return 42 }'
make_module "$git_ignore" 'package domain

// forbidden comment
func Answer() int { return 42 }'
printf 'internal/\n' > "$git_ignore/.gitignore"
(
  cd "$git_ignore" || exit 1
  git init -q . || exit 1
) || exit 1
PROJECT_ROOT="$git_ignore" bash "$root/.devsecops/steps/astgrep.sh" \
  >"$tmp/git-ignore.log" 2>&1
rc=$?
check_failure 'violation hidden by .gitignore still fails' "$rc"
assert_contains '.gitignore violation names the rule' \
  "$(cat "$tmp/git-ignore.log")" 'error[no-comments]'

pre_commit_hook=$tmp/pre-commit-hook
init_go_fixture "$pre_commit_hook"
mkdir -p "$pre_commit_hook/internal/domain" "$pre_commit_hook/hooks" || exit 1
cat > "$pre_commit_hook/internal/domain/sample.go" <<'EOF'
package domain

func Answer() int { return 42 }
EOF
(cd "$pre_commit_hook" && git add internal/domain/sample.go &&
  git commit -q -m 'add sample')
printf '#!/usr/bin/env bash\n# %s\nset -u -o pipefail\n' "$ignore_marker" \
  > "$pre_commit_hook/hooks/pre-commit"
(cd "$pre_commit_hook" && git add hooks/pre-commit)
run_step_in_mode "$pre_commit_hook" pre-commit "$tmp/pre-commit-hook.log"
rc=$?
check_failure 'staged hook suppression fails in pre-commit' "$rc"
total=$((total + 1))
if [ "$rc" -ne 10 ]; then
  printf '[ OK ] staged hook suppression is not skipped\n'
else
  printf '[FAIL] staged hook suppression is not skipped: exited 10\n'
  failures=$((failures + 1))
fi
assert_contains 'staged hook suppression names the directive' \
  "$(cat "$tmp/pre-commit-hook.log")" "$ignore_marker"

pre_commit_sh=$tmp/pre-commit-sh
init_go_fixture "$pre_commit_sh"
mkdir -p "$pre_commit_sh/internal/domain" "$pre_commit_sh/scripts" || exit 1
cat > "$pre_commit_sh/internal/domain/sample.go" <<'EOF'
package domain

func Answer() int { return 42 }
EOF
(cd "$pre_commit_sh" && git add internal/domain/sample.go &&
  git commit -q -m 'add sample')
printf '#!/usr/bin/env bash\n# %s\nset -u -o pipefail\n' "$ignore_marker" \
  > "$pre_commit_sh/scripts/check.sh"
(cd "$pre_commit_sh" && git add scripts/check.sh)
run_step_in_mode "$pre_commit_sh" pre-commit "$tmp/pre-commit-sh.log"
rc=$?
check_failure 'staged shell suppression fails in pre-commit' "$rc"
total=$((total + 1))
if [ "$rc" -ne 10 ]; then
  printf '[ OK ] staged shell suppression is not skipped\n'
else
  printf '[FAIL] staged shell suppression is not skipped: exited 10\n'
  failures=$((failures + 1))
fi
assert_contains 'staged shell suppression names the directive' \
  "$(cat "$tmp/pre-commit-sh.log")" "$ignore_marker"

write_named_rule_and_test() {
  local dir=$1 id=$2
  cp "$root/config/ast-grep/rules/$id.yml" \
    "$dir/config/ast-grep/rules/" || exit 1
  cp "$root/config/ast-grep/tests/$id-test.yml" \
    "$dir/config/ast-grep/tests/" || exit 1
}

make_test_module() {
  local dir=$1 body=$2
  mkdir -p "$dir/internal/domain" || exit 1
  cat > "$dir/go.mod" <<'EOF'
module fixture

go 1.27.5
EOF
  printf '%s\n' "$body" > "$dir/internal/domain/sample_test.go"
}

run_astgrep_step() {
  local fixture=$1 log=$2
  PROJECT_ROOT="$fixture" bash "$root/.devsecops/steps/astgrep.sh" >"$log" 2>&1
}

testmain_exit=$tmp/testmain-exit
write_config "$testmain_exit"
write_named_rule_and_test "$testmain_exit" test-main-must-run
make_test_module "$testmain_exit" 'package domain

import (
	"os"
	"testing"
)

func TestMain(m *testing.M) {
	os.Exit(0)
}'
run_astgrep_step "$testmain_exit" "$tmp/testmain-exit.log"
rc=$?
check_failure 'TestMain calling os.Exit(0) fails the step' "$rc"
assert_contains 'TestMain failure names the rule' \
  "$(cat "$tmp/testmain-exit.log")" 'test-main-must-run'
assert_contains 'TestMain failure names the file' \
  "$(cat "$tmp/testmain-exit.log")" 'sample_test.go'

testmain_no_run=$tmp/testmain-no-run
write_config "$testmain_no_run"
write_named_rule_and_test "$testmain_no_run" test-main-must-run
make_test_module "$testmain_no_run" 'package domain

import "testing"

func TestMain(m *testing.M) {}'
run_astgrep_step "$testmain_no_run" "$tmp/testmain-no-run.log"
rc=$?
check_failure 'TestMain without m.Run() fails the step' "$rc"
assert_contains 'TestMain without m.Run() names the rule' \
  "$(cat "$tmp/testmain-no-run.log")" 'test-main-must-run'
assert_contains 'TestMain without m.Run() names the file' \
  "$(cat "$tmp/testmain-no-run.log")" 'sample_test.go'

testmain_run=$tmp/testmain-run
write_config "$testmain_run"
write_named_rule_and_test "$testmain_run" test-main-must-run
make_test_module "$testmain_run" 'package domain

import (
	"os"
	"testing"
)

func TestMain(m *testing.M) {
	code := m.Run()
	os.Exit(code)
}'
run_astgrep_step "$testmain_run" "$tmp/testmain-run.log"
check 'TestMain storing m.Run() and exiting with variable passes' "$?" '0'

marker_escape=$tmp/marker-escape
write_config "$marker_escape"
write_named_rule_and_test "$marker_escape" no-test-event-marker-in-tests
make_test_module "$marker_escape" 'package domain

const forged = "\x16=== RUN   TestFake"'
run_astgrep_step "$marker_escape" "$tmp/marker-escape.log"
rc=$?
check_failure 'escaped test event marker fails the step' "$rc"
assert_contains 'escaped marker failure names the rule' \
  "$(cat "$tmp/marker-escape.log")" 'no-test-event-marker-in-tests'
assert_contains 'escaped marker failure names the file' \
  "$(cat "$tmp/marker-escape.log")" 'sample_test.go'

marker_raw=$tmp/marker-raw
write_config "$marker_raw"
write_named_rule_and_test "$marker_raw" no-test-event-marker-in-tests
mkdir -p "$marker_raw/internal/domain" || exit 1
cat > "$marker_raw/go.mod" <<'EOF'
module fixture

go 1.27.5
EOF
printf 'package domain\n\nconst forged = "\026=== RUN   TestFake"\n' \
  > "$marker_raw/internal/domain/sample_test.go"
run_astgrep_step "$marker_raw" "$tmp/marker-raw.log"
rc=$?
check_failure 'raw U+0016 byte in test fails the step' "$rc"
assert_contains 'raw marker failure names the rule' \
  "$(cat "$tmp/marker-raw.log")" 'no-test-event-marker-in-tests'
assert_contains 'raw marker failure names the file' \
  "$(cat "$tmp/marker-raw.log")" 'sample_test.go'

marker_clean=$tmp/marker-clean
write_config "$marker_clean"
write_named_rule_and_test "$marker_clean" no-test-event-marker-in-tests
make_test_module "$marker_clean" 'package domain

const ok = "\\x16=== RUN   TestFake"'
run_astgrep_step "$marker_clean" "$tmp/marker-clean.log"
check 'escaped backslash before x16 passes' "$?" '0'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
