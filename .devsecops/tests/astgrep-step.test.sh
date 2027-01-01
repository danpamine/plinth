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

make_root_test_module() {
  local dir=$1 body=$2
  mkdir -p "$dir/internal/domain" || exit 1
  cat > "$dir/go.mod" <<'EOF'
module fixture

go 1.27.5
EOF
  printf '%s\n' "$body" > "$dir/sample_test.go"
}

run_astgrep_step() {
  local fixture=$1 log=$2
  PROJECT_ROOT="$fixture" bash "$root/.devsecops/steps/astgrep.sh" >"$log" 2>&1
}

testmain_root=$tmp/testmain-root
write_config "$testmain_root"
write_named_rule_and_test "$testmain_root" no-test-main-in-tests
make_root_test_module "$testmain_root" 'package fixture

import "testing"

func TestMain(m *testing.M) {
	if false {
		m.Run()
	}
}'
run_astgrep_step "$testmain_root" "$tmp/testmain-root.log"
rc=$?
check_failure 'root TestMain fails the step' "$rc"
assert_contains 'root TestMain failure names the rule' \
  "$(cat "$tmp/testmain-root.log")" 'no-test-main-in-tests'
assert_contains 'root TestMain failure names the file' \
  "$(cat "$tmp/testmain-root.log")" 'sample_test.go'

testmain_nested=$tmp/testmain-nested
write_config "$testmain_nested"
write_named_rule_and_test "$testmain_nested" no-test-main-in-tests
make_test_module "$testmain_nested" 'package domain

import "testing"

func TestMain(t *testing.T) {
	t.Fatal("nope")
}'
run_astgrep_step "$testmain_nested" "$tmp/testmain-nested.log"
rc=$?
check_failure 'nested TestMain fails the step' "$rc"
assert_contains 'nested TestMain failure names the rule' \
  "$(cat "$tmp/testmain-nested.log")" 'no-test-main-in-tests'
assert_contains 'nested TestMain failure names the file' \
  "$(cat "$tmp/testmain-nested.log")" 'sample_test.go'

testmain_prefix=$tmp/testmain-prefix
write_config "$testmain_prefix"
write_named_rule_and_test "$testmain_prefix" no-test-main-in-tests
make_test_module "$testmain_prefix" 'package domain

import "testing"

func TestMainReturns(t *testing.T) {
	t.Fatal("ok")
}'
run_astgrep_step "$testmain_prefix" "$tmp/testmain-prefix.log"
check 'TestMainReturns passes' "$?" '0'

init_root=$tmp/init-root
write_config "$init_root"
write_named_rule_and_test "$init_root" no-init-func
make_root_test_module "$init_root" 'package fixture

func init() {}'
run_astgrep_step "$init_root" "$tmp/init-root.log"
rc=$?
check_failure 'root test init fails the step' "$rc"
assert_contains 'root test init failure names the rule' \
  "$(cat "$tmp/init-root.log")" 'no-init-func'
assert_contains 'root test init failure names the file' \
  "$(cat "$tmp/init-root.log")" 'sample_test.go'

init_nested=$tmp/init-nested
write_config "$init_nested"
write_named_rule_and_test "$init_nested" no-init-func
make_test_module "$init_nested" 'package domain

func init() {}'
run_astgrep_step "$init_nested" "$tmp/init-nested.log"
rc=$?
check_failure 'nested test init fails the step' "$rc"
assert_contains 'nested test init failure names the rule' \
  "$(cat "$tmp/init-nested.log")" 'no-init-func'
assert_contains 'nested test init failure names the file' \
  "$(cat "$tmp/init-nested.log")" 'sample_test.go'

init_method=$tmp/init-method
write_config "$init_method"
write_named_rule_and_test "$init_method" no-init-func
make_test_module "$init_method" 'package domain

type store struct{}

func (s *store) init() {}'
run_astgrep_step "$init_method" "$tmp/init-method.log"
check 'method named init in test file passes' "$?" '0'

osexit_direct=$tmp/osexit-direct
write_config "$osexit_direct"
write_named_rule_and_test "$osexit_direct" no-os-exit-in-tests
make_test_module "$osexit_direct" 'package domain

import (
	"os"
	"testing"
)

func TestExit(t *testing.T) {
	os.Exit(0)
}'
run_astgrep_step "$osexit_direct" "$tmp/osexit-direct.log"
rc=$?
check_failure 'os.Exit in test file fails the step' "$rc"
assert_contains 'os.Exit failure names the rule' \
  "$(cat "$tmp/osexit-direct.log")" 'no-os-exit-in-tests'
assert_contains 'os.Exit failure names the file' \
  "$(cat "$tmp/osexit-direct.log")" 'sample_test.go'

osexit_alias=$tmp/osexit-alias
write_config "$osexit_alias"
write_named_rule_and_test "$osexit_alias" no-os-exit-in-tests
make_test_module "$osexit_alias" 'package domain

import (
	o "os"
	"testing"
)

func TestExit(t *testing.T) {
	o.Exit(0)
}'
run_astgrep_step "$osexit_alias" "$tmp/osexit-alias.log"
rc=$?
check_failure 'aliased os.Exit in test file fails the step' "$rc"
assert_contains 'aliased os.Exit failure names the rule' \
  "$(cat "$tmp/osexit-alias.log")" 'no-os-exit-in-tests'
assert_contains 'aliased os.Exit failure names the file' \
  "$(cat "$tmp/osexit-alias.log")" 'sample_test.go'

osexit_dot=$tmp/osexit-dot
write_config "$osexit_dot"
write_named_rule_and_test "$osexit_dot" no-os-exit-in-tests
make_root_test_module "$osexit_dot" 'package fixture

import (
	. "os"
	"testing"
)

func TestExit(t *testing.T) {
	Exit(0)
}'
run_astgrep_step "$osexit_dot" "$tmp/osexit-dot.log"
rc=$?
check_failure 'dot-imported os.Exit in root test file fails the step' "$rc"
assert_contains 'dot-imported os.Exit failure names the rule' \
  "$(cat "$tmp/osexit-dot.log")" 'no-os-exit-in-tests'
assert_contains 'dot-imported os.Exit failure names the file' \
  "$(cat "$tmp/osexit-dot.log")" 'sample_test.go'

osexit_clean=$tmp/osexit-clean
write_config "$osexit_clean"
write_named_rule_and_test "$osexit_clean" no-os-exit-in-tests
make_test_module "$osexit_clean" 'package domain

import "testing"

func TestOther(t *testing.T) {
	other.Exit(0)
}'
run_astgrep_step "$osexit_clean" "$tmp/osexit-clean.log"
check 'other.Exit in test file passes' "$?" '0'

symlink_go=$tmp/symlink-go
write_config "$symlink_go"
write_named_rule_and_test "$symlink_go" no-os-env-in-layers
mkdir -p "$symlink_go/docs/x" "$symlink_go/internal/domain" || exit 1
cat > "$symlink_go/go.mod" <<'EOF'
module fixture

go 1.27.5
EOF
cat > "$symlink_go/docs/x/home.txt" <<'EOF'
package domain

import "os"

func Home() string { return os.Getenv("HOME") }
EOF
ln -s ../../docs/x/home.txt "$symlink_go/internal/domain/home.go" || exit 1
run_astgrep_step "$symlink_go" "$tmp/symlink-go.log"
rc=$?
check_failure 'symlinked Go file to text file fails the step' "$rc"
assert_contains 'symlinked Go failure names the link' \
  "$(cat "$tmp/symlink-go.log")" 'internal/domain/home.go'
assert_contains 'symlinked Go failure names symbolic links' \
  "$(cat "$tmp/symlink-go.log")" 'symbolic link'

symlink_docs=$tmp/symlink-docs
write_config "$symlink_docs"
write_rule "$symlink_docs"
write_test "$symlink_docs" \
  '    package domain
    func Answer() int { return 42 }' \
  '    package domain
    // forbidden comment
    func Answer() int { return 42 }'
mkdir -p "$symlink_docs/docs" || exit 1
printf 'note\n' > "$symlink_docs/docs/target.txt"
ln -s target.txt "$symlink_docs/docs/link.txt" || exit 1
run_astgrep_step "$symlink_docs" "$tmp/symlink-docs.log"
rc=$?
check_failure 'symlink outside Go directories fails the step' "$rc"
assert_contains 'docs symlink failure names the link' \
  "$(cat "$tmp/symlink-docs.log")" 'docs/link.txt'
assert_contains 'docs symlink failure names symbolic links' \
  "$(cat "$tmp/symlink-docs.log")" 'symbolic link'

symlink_hidden=$tmp/symlink-hidden
write_config "$symlink_hidden"
write_rule "$symlink_hidden"
write_test "$symlink_hidden" \
  '    package domain
    func Answer() int { return 42 }' \
  '    package domain
    // forbidden comment
    func Answer() int { return 42 }'
make_module "$symlink_hidden" 'package domain

func Answer() int { return 42 }'
mkdir -p "$symlink_hidden/.hidden" || exit 1
printf 'note\n' > "$symlink_hidden/.hidden/target"
ln -s target "$symlink_hidden/.hidden/link" || exit 1
run_astgrep_step "$symlink_hidden" "$tmp/symlink-hidden.log"
rc=$?
check_failure 'symlink in hidden directory fails the step' "$rc"
assert_contains 'hidden symlink failure names the link' \
  "$(cat "$tmp/symlink-hidden.log")" '.hidden/link'

symlink_ignored=$tmp/symlink-ignored
write_config "$symlink_ignored"
write_rule "$symlink_ignored"
write_test "$symlink_ignored" \
  '    package domain
    func Answer() int { return 42 }' \
  '    package domain
    // forbidden comment
    func Answer() int { return 42 }'
make_module "$symlink_ignored" 'package domain

func Answer() int { return 42 }'
printf 'ignored/\n' > "$symlink_ignored/.gitignore"
mkdir -p "$symlink_ignored/ignored" || exit 1
printf 'note\n' > "$symlink_ignored/ignored/target"
ln -s target "$symlink_ignored/ignored/link" || exit 1
(cd "$symlink_ignored" && git init -q .) || exit 1
run_astgrep_step "$symlink_ignored" "$tmp/symlink-ignored.log"
rc=$?
check_failure 'symlink in gitignored directory fails the step' "$rc"
assert_contains 'gitignored symlink failure names the link' \
  "$(cat "$tmp/symlink-ignored.log")" 'ignored/link'

symlink_dangling=$tmp/symlink-dangling
write_config "$symlink_dangling"
write_rule "$symlink_dangling"
write_test "$symlink_dangling" \
  '    package domain
    func Answer() int { return 42 }' \
  '    package domain
    // forbidden comment
    func Answer() int { return 42 }'
make_module "$symlink_dangling" 'package domain

func Answer() int { return 42 }'
ln -s does-not-exist.txt "$symlink_dangling/dangling.txt" || exit 1
run_astgrep_step "$symlink_dangling" "$tmp/symlink-dangling.log"
rc=$?
check_failure 'dangling symlink fails the step' "$rc"
assert_contains 'dangling symlink failure names the link' \
  "$(cat "$tmp/symlink-dangling.log")" 'dangling.txt'

symlink_dir=$tmp/symlink-dir
write_config "$symlink_dir"
write_rule "$symlink_dir"
write_test "$symlink_dir" \
  '    package domain
    func Answer() int { return 42 }' \
  '    package domain
    // forbidden comment
    func Answer() int { return 42 }'
make_module "$symlink_dir" 'package domain

func Answer() int { return 42 }'
ln -s internal/domain "$symlink_dir/dir-link" || exit 1
run_astgrep_step "$symlink_dir" "$tmp/symlink-dir.log"
rc=$?
check_failure 'symlink to directory fails the step' "$rc"
assert_contains 'directory symlink failure names the link' \
  "$(cat "$tmp/symlink-dir.log")" 'dir-link'

symlink_pre_commit=$tmp/symlink-pre-commit
init_go_fixture "$symlink_pre_commit"
printf 'note\n' > "$symlink_pre_commit/target.txt"
ln -s target.txt "$symlink_pre_commit/notes.md" || exit 1
(cd "$symlink_pre_commit" && git add target.txt notes.md)
run_step_in_mode "$symlink_pre_commit" pre-commit "$tmp/symlink-pre-commit.log"
rc=$?
check_failure 'staged non-code symlink fails in pre-commit' "$rc"
total=$((total + 1))
if [ "$rc" -ne 10 ]; then
  printf '[ OK ] staged non-code symlink is not skipped\n'
else
  printf '[FAIL] staged non-code symlink is not skipped: exited 10\n'
  failures=$((failures + 1))
fi
assert_contains 'staged non-code symlink failure names the link' \
  "$(cat "$tmp/symlink-pre-commit.log")" 'notes.md'

symlink_git=$tmp/symlink-git
init_go_fixture "$symlink_git"
make_module "$symlink_git" 'package domain

func Answer() int { return 42 }'
ln -s HEAD "$symlink_git/.git/custom-link" || exit 1
run_astgrep_step "$symlink_git" "$tmp/symlink-git.log"
check 'symlink inside .git passes' "$?" '0'

pre_commit_sh_no_dirs=$tmp/pre-commit-sh-no-dirs
init_go_fixture "$pre_commit_sh_no_dirs"
write_named_rule_and_test "$pre_commit_sh_no_dirs" shell-needs-strict-mode
(cd "$pre_commit_sh_no_dirs" && git add config &&
  git commit -q -m 'add shell strict mode rule')
mkdir -p "$pre_commit_sh_no_dirs/scripts" || exit 1
printf '#!/usr/bin/env bash\necho hi\n' > "$pre_commit_sh_no_dirs/scripts/bad.sh"
(cd "$pre_commit_sh_no_dirs" && git add scripts/bad.sh)
run_step_in_mode "$pre_commit_sh_no_dirs" pre-commit \
  "$tmp/pre-commit-sh-no-dirs.log"
rc=$?
check_failure 'staged shell script without strict mode fails in pre-commit' "$rc"
total=$((total + 1))
if [ "$rc" -ne 10 ]; then
  printf '[ OK ] staged shell script without strict mode is not skipped\n'
else
  printf '[FAIL] staged shell script without strict mode is not skipped: exited 10\n'
  failures=$((failures + 1))
fi
assert_contains 'staged shell script failure names the rule' \
  "$(cat "$tmp/pre-commit-sh-no-dirs.log")" 'error[shell-needs-strict-mode]'
assert_not_contains 'staged shell script failure does not print SKIP' \
  "$(cat "$tmp/pre-commit-sh-no-dirs.log")" 'SKIP'
assert_not_contains 'staged shell script failure does not print nothing to scan' \
  "$(cat "$tmp/pre-commit-sh-no-dirs.log")" 'nothing to scan'

pre_commit_hook_no_dirs=$tmp/pre-commit-hook-no-dirs
init_go_fixture "$pre_commit_hook_no_dirs"
write_named_rule_and_test "$pre_commit_hook_no_dirs" shell-needs-strict-mode
(cd "$pre_commit_hook_no_dirs" && git add config &&
  git commit -q -m 'add shell strict mode rule')
mkdir -p "$pre_commit_hook_no_dirs/hooks" || exit 1
printf '#!/usr/bin/env bash\n# %s\nset -u -o pipefail\n' "$ignore_marker" \
  > "$pre_commit_hook_no_dirs/hooks/pre-commit"
(cd "$pre_commit_hook_no_dirs" && git add hooks/pre-commit)
run_step_in_mode "$pre_commit_hook_no_dirs" pre-commit \
  "$tmp/pre-commit-hook-no-dirs.log"
rc=$?
check_failure 'staged hook without code dirs runs and fails in pre-commit' "$rc"
total=$((total + 1))
if [ "$rc" -ne 10 ]; then
  printf '[ OK ] staged hook without code dirs is not skipped\n'
else
  printf '[FAIL] staged hook without code dirs is not skipped: exited 10\n'
  failures=$((failures + 1))
fi
assert_contains 'staged hook without code dirs names the directive' \
  "$(cat "$tmp/pre-commit-hook-no-dirs.log")" "$ignore_marker"
assert_not_contains 'staged hook without code dirs does not print SKIP' \
  "$(cat "$tmp/pre-commit-hook-no-dirs.log")" 'SKIP'
assert_not_contains 'staged hook without code dirs does not print nothing to scan' \
  "$(cat "$tmp/pre-commit-hook-no-dirs.log")" 'nothing to scan'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
