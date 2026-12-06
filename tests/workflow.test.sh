#!/usr/bin/env bash
# Self-tests for the GitHub Actions workflow that runs the ci pipeline.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
workflow=$root/.github/workflows/ci.yml
toolchain=$root/rust-toolchain.toml
installer=$root/.devsecops/install-tools.sh
agents=$root/AGENTS.md
guard=$root/.devsecops/steps/guard.sh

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

text=''
if [[ -f $workflow ]]; then
  text=$(cat "$workflow")
fi
check 'GitHub Actions workflow exists' \
  "$([[ -f $workflow ]] && printf yes || printf no)" yes
assert_contains 'workflow runs on pull requests' "$text" 'pull_request'
assert_contains 'workflow uses a matrix' "$text" 'matrix:'
assert_contains 'workflow has a Linux job' "$text" 'ubuntu-latest'
assert_contains 'workflow has a macOS job' "$text" 'macos-latest'
assert_not_contains 'matrix jobs never opt out of failure' "$text" \
  'continue-on-error'
assert_contains 'workflow builds the binary' "$text" 'cargo build'
assert_contains 'workflow runs the tests' "$text" 'cargo test'
assert_contains 'workflow runs the ci pipeline' "$text" \
  '.devsecops/runner.sh ci'
assert_contains 'workflow fetches the guard base' "$text" 'fetch-depth: 0'
assert_contains 'workflow calls the tools installer' "$text" \
  '.devsecops/install-tools.sh'
assert_not_contains 'workflow has no inline download' "$text" 'curl'
assert_not_contains 'workflow has no inline lock parsing' "$text" 'awk'
check 'installer exists' \
  "$([[ -f $installer ]] && printf yes || printf no)" yes
assert_contains 'installer reads tools.lock' "$(cat "$installer")" \
  'tools.lock'
assert_not_contains 'workflow has no hard-coded tool version' "$text" '0.3.10'
assert_not_contains 'workflow has no hard-coded Rust version' "$text" '1.99.1'
assert_contains 'workflow installs the pinned toolchain with rustup' \
  "$text" 'rustup install'
assert_contains 'toolchain includes llvm-tools for coverage' \
  "$(cat "$toolchain")" 'llvm-tools'
assert_contains 'workflow grants only read permission' "$text" \
  'contents: read'
assert_contains 'workflow runs on pushes to main' "$text" 'push:'
assert_contains 'workflow passes the push before SHA to the guard' "$text" \
  'GUARD_BASE: ${{ github.event.before }}'
assert_not_contains 'workflow never uses pull_request_target' "$text" \
  'pull_request_target'
assert_not_contains 'workflow never installs rumdl with cargo' "$text" \
  'cargo install'
assert_not_contains 'workflow never masks a failing command' "$text" '|| true'
if [[ $text =~ uses:\ actions/checkout@[0-9a-f]{40} ]]; then
  check 'checkout is pinned to a full commit SHA' yes yes
else
  check 'checkout is pinned to a full commit SHA' no yes
fi

protected=$(cat "$agents")
assert_contains 'AGENTS.md lists .github as protected' "$protected" '.github/'
step=$(cat "$guard")
assert_contains 'guard protects .github' "$step" '.github/'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
