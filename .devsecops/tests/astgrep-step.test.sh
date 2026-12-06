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
  cat > "$dir/config/ast-grep/rules/no-ignored-test.yml" <<'EOF'
id: no-ignored-test
language: rust
severity: error
message: 'No ignored tests.'
files:
  - 'crates/**'
rule:
  kind: attribute_item
  regex: '^#\[ignore(\s*=.*|\(.*\))?\]$'
EOF
}

write_test() {
  local dir=$1 valid=$2 invalid=$3
  cat > "$dir/config/ast-grep/tests/no-ignored-test-test.yml" <<EOF
id: no-ignored-test
valid:
  - |
$valid
invalid:
  - |
$invalid
EOF
}

make_crate() {
  local dir=$1 body=$2
  mkdir -p "$dir/crates/domain/src" || exit 1
  cat > "$dir/Cargo.toml" <<'EOF'
[workspace]
members = ["crates/domain"]
resolver = "2"
EOF
  cat > "$dir/crates/domain/Cargo.toml" <<'EOF'
[package]
name = "plinth-domain"
version = "0.1.0"
edition = "2024"
license = "MIT"
EOF
  printf '%s\n' "$body" > "$dir/crates/domain/src/lib.rs"
}

run_step() {
  local fixture=$1 log=$2
  PROJECT_ROOT="$fixture" bash "$step" >"$log" 2>&1
}

clean=$tmp/clean
write_config "$clean"
write_rule "$clean"
write_test "$clean" \
  '    #[test]
    fn works() { assert_eq!(1, 1); }' \
  '    #[test]
    #[ignore]
    fn broken() { assert_eq!(1, 1); }'
make_crate "$clean" '#[test]
fn works() { assert_eq!(1, 1); }'
run_step "$clean" "$tmp/clean.log"
check 'clean fixture passes' "$?" '0'

violation=$tmp/violation
write_config "$violation"
write_rule "$violation"
write_test "$violation" \
  '    #[test]
    fn works() { assert_eq!(1, 1); }' \
  '    #[test]
    #[ignore]
    fn broken() { assert_eq!(1, 1); }'
make_crate "$violation" '#[test]
#[ignore]
fn broken() { assert_eq!(1, 1); }'
run_step "$violation" "$tmp/violation.log"
rc=$?
check_failure 'violating code fails the step' "$rc"
assert_contains 'violation names the rule' \
  "$(cat "$tmp/violation.log")" 'no-ignored-test'

missing_invalid=$tmp/missing-invalid
write_config "$missing_invalid"
write_rule "$missing_invalid"
cat > "$missing_invalid/config/ast-grep/rules/no-ignored-test.yml" <<'EOF'
id: no-ignored-test
language: rust
severity: error
message: 'No ignored tests.'
files:
  - 'crates/**'
rule:
  kind: attribute_item
  regex: '^#\[ignore(\s*=.*|\(.*\))?\]$'
EOF
cat > "$missing_invalid/config/ast-grep/tests/no-ignored-test-test.yml" <<'EOF'
id: no-ignored-test
valid:
  - |
    #[test]
    fn works() { assert_eq!(1, 1); }
invalid: []
EOF
make_crate "$missing_invalid" '#[test]
fn works() { assert_eq!(1, 1); }'
run_step "$missing_invalid" "$tmp/missing-invalid.log"
rc=$?
check_failure 'rule without failing example fails' "$rc"
assert_contains 'missing example is reported' \
  "$(cat "$tmp/missing-invalid.log")" 'invalid example'

# Runner registration: pre-commit and ci, never pre-push. Use a fixture
# tree so repository rule violations do not break this step's own test.
runner_root=$tmp/runner-root
mkdir -p "$runner_root/.devsecops/lib" "$runner_root/.devsecops/steps"   "$runner_root/config/ast-grep/rules" "$runner_root/config/ast-grep/tests"   "$runner_root/hooks/tests" "$runner_root/crates/domain/src"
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
cat > "$runner_root/config/ast-grep/rules/no-ignored-test.yml" <<'EOF'
id: no-ignored-test
language: rust
severity: error
message: 'No ignored tests.'
files:
  - 'crates/**'
rule:
  kind: attribute_item
  regex: '^#\[ignore(\s*=.*|\(.*\))?\]$'
EOF
cat > "$runner_root/config/ast-grep/tests/no-ignored-test-test.yml" <<'EOF'
id: no-ignored-test
valid:
  - |
    #[test]
    fn works() { assert_eq!(1, 1); }
invalid:
  - |
    #[test]
    #[ignore]
    fn broken() { assert_eq!(1, 1); }
EOF
printf '#[test]\nfn works() { assert_eq!(1, 1); }\n'   > "$runner_root/crates/domain/src/lib.rs"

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

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
