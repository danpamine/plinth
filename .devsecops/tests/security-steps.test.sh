#!/usr/bin/env bash
# Self-tests for the secret, SBOM and vulnerability steps. Each step runs
# against a clean fixture; the destructive checks use dirty fixtures.
set -u
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
steps=$root/.devsecops/steps
runner=$root/.devsecops/runner.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-security-steps.XXXXXX") || exit 1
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

make_crate() {
  local dir=$1
  mkdir -p "$dir/src" || exit 1
  cat > "$dir/Cargo.toml" <<'EOF'
[package]
name = "security_fixture"
version = "0.1.0"
edition = "2024"
license = "MIT"
EOF
  printf 'fn main() {}\n' > "$dir/src/main.rs"
  (cd "$dir" && cargo generate-lockfile) >/dev/null 2>&1 || exit 1
}

run_step() {
  local step=$1 fixture=$2 log=$3
  PROJECT_ROOT="$fixture" bash "$steps/$step.sh" >"$log" 2>&1
}

secret_clean=$tmp/secret-clean
make_crate "$secret_clean"
printf 'application configuration\n' > "$secret_clean/config.txt"
run_step secrets "$secret_clean" "$tmp/secret-clean.log"
check 'secret step passes on a clean fixture' "$?" '0'

# The token is assembled at runtime so the fixture's secret is never
# present in this test file and therefore never in a commit.
secret_dirty=$tmp/secret-dirty
make_crate "$secret_dirty"
printf 'token = %s%s\n' \
  'xoxb-' '123456789012-1234567890123-abcdefghijklmnopqrstuvwx' \
  > "$secret_dirty/creds.txt"
run_step secrets "$secret_dirty" "$tmp/secret-dirty.log"
rc=$?
check_failure 'secret step fails on a fake secret' "$rc"
assert_contains 'secret step names the rule' \
  "$(cat "$tmp/secret-dirty.log")" 'slack-bot-token'
assert_contains 'secret step redacts the value' \
  "$(cat "$tmp/secret-dirty.log")" 'REDACTED'

sbom=$tmp/sbom
make_crate "$sbom"
run_step sbom "$sbom" "$tmp/sbom.log"
check 'sbom step passes' "$?" '0'
sbom_file=$(
  find "$sbom/target/sbom" -type f -name '*.json' -size +0c -print -quit 2>/dev/null
)
total=$((total + 1))
if [[ -n $sbom_file ]]; then
  printf '[ OK ] sbom file is in the build output\n'
else
  printf '[FAIL] sbom file is missing from the build output\n'
  failures=$((failures + 1))
fi
assert_contains 'sbom is CycloneDX JSON' \
  "$(cat "${sbom_file:-/dev/null}")" '"bomFormat": "CycloneDX"'

vuln_clean=$tmp/vuln-clean
make_crate "$vuln_clean"
run_step vulnerability "$vuln_clean" "$tmp/vuln-clean.log"
check 'vulnerability step passes on a clean fixture' "$?" '0'

vuln_dirty=$tmp/vuln-dirty
make_crate "$vuln_dirty"
cat >> "$vuln_dirty/Cargo.toml" <<'EOF'

[dependencies]
time = "=0.1.43"
EOF
(cd "$vuln_dirty" && cargo generate-lockfile) >/dev/null 2>&1 || exit 1
run_step vulnerability "$vuln_dirty" "$tmp/vuln-dirty.log"
rc=$?
check_failure 'vulnerability step fails on a known advisory' "$rc"
assert_contains 'vulnerability step names the advisory' \
  "$(cat "$tmp/vuln-dirty.log")" 'CVE-2020-26235'

# The runner must register the steps on pre-push and ci, never on the fast
# pre-commit path. SELF_TESTS_ROOT keeps this test from running itself.
shell_root=$tmp/shell-root
mkdir -p "$shell_root/hooks/tests" || exit 1
printf '#!/usr/bin/env bash\nexit 0\n' > "$shell_root/hooks/tests/mode.test.sh"
for mode in pre-commit pre-push ci; do
  output=$(
    cd "$root" || exit 1
    RUNNER_COLOR=never SELF_TESTS_ROOT="$shell_root" "$runner" "$mode" 2>&1
  )
  rc=$?
  check "$mode runner exits 0" "$rc" '0'
  for label in 'Secret scan' 'SBOM' 'Vulnerability'; do
    if [ "$mode" = pre-commit ]; then
      assert_not_contains "$mode has no $label step" "$output" "$label"
    else
      assert_contains "$mode registers $label" "$output" "$label"
    fi
  done
done

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
