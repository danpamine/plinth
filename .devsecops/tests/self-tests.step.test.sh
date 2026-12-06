#!/usr/bin/env bash
# Self-tests for the self-tests pipeline step: a passing fixture, a failing
# fixture and an empty tree. Which modes run the step is checked by
# runner-modes.test.sh.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/self-tests.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-self-tests.XXXXXX") || exit 1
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

make_tree() {
  mkdir -p "$1/hooks/tests" "$1/.devsecops/tests" "$1/tests" || exit 1
}

write_fixture() {
  printf '#!/usr/bin/env bash\n%s\n' "$2" > "$1"
}

passing=$tmp/passing
make_tree "$passing"
write_fixture "$passing/hooks/tests/one.test.sh" "printf 'one ran\\n'; exit 0"
write_fixture "$passing/.devsecops/tests/two.test.sh" \
  "printf 'two ran\\n'; exit 0"
write_fixture "$passing/tests/three.test.sh" "printf 'three ran\\n'; exit 0"

output=$(SELF_TESTS_ROOT="$passing" bash "$step" 2>&1)
rc=$?
check 'passing fixtures exit 0' "$rc" '0'
assert_contains 'runs the hooks fixture' "$output" 'hooks/tests/one.test.sh'
assert_contains 'runs the devsecops fixture' "$output" \
  '.devsecops/tests/two.test.sh'
assert_contains 'runs the top-level fixture' "$output" 'tests/three.test.sh'
assert_contains 'counts the passing files' "$output" \
  '3 test file(s) passed'

failing=$tmp/failing
make_tree "$failing"
write_fixture "$failing/hooks/tests/pass.test.sh" 'exit 0'
write_fixture "$failing/tests/fail.test.sh" \
  "printf 'fixture failure\\n' >&2; exit 1"

output=$(SELF_TESTS_ROOT="$failing" bash "$step" 2>&1)
rc=$?
check 'failing fixture exits 1' "$rc" '1'
assert_contains 'names the failing file' "$output" 'tests/fail.test.sh'
assert_contains 'shows the failure output' "$output" 'fixture failure'
assert_contains 'keeps running the other files' "$output" \
  'hooks/tests/pass.test.sh'
assert_contains 'counts the failed files' "$output" '1 test file(s) failed'

empty=$tmp/empty
make_tree "$empty"
output=$(SELF_TESTS_ROOT="$empty" bash "$step" 2>&1)
rc=$?
check 'empty fixture exits 1' "$rc" '1'
assert_contains 'empty fixture explains the failure' "$output" \
  'no *.test.sh files found'
assert_not_contains 'empty fixture is never skipped' "$output" '[SKIP]'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
