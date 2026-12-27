#!/usr/bin/env bash
# Self-tests for the self-tests pipeline step: passing, failing, empty,
# parallel execution, PIPELINE_JOBS handling, sorted whole output and a
# failing file that does not stop the others. Which modes run the step is
# checked by runner-modes.test.sh.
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

mkdir -p "$tmp/bin-two" "$tmp/bin-zero" "$tmp/bin-fail"
printf '#!/usr/bin/env bash\nprintf "2\\n"\n' >"$tmp/bin-two/nproc"
printf '#!/usr/bin/env bash\nprintf "0\\n"\n' >"$tmp/bin-zero/nproc"
printf '#!/usr/bin/env bash\nexit 1\n' >"$tmp/bin-fail/nproc"
chmod +x "$tmp/bin-two/nproc" "$tmp/bin-zero/nproc" "$tmp/bin-fail/nproc"

sorted=$tmp/sorted
sorted_marks=$tmp/sorted-marks
mkdir -p "$sorted/tests" "$sorted_marks"
write_fixture "$sorted/tests/a-slow.test.sh" "
for _ in \$(seq 1 100); do [ -e '$sorted_marks/b-done' ] && break; sleep 0.05; done
[ -e '$sorted_marks/b-done' ] || exit 1
printf 'a line 1\\n'
printf 'a line 2\\n'
"
write_fixture "$sorted/tests/b-fast.test.sh" "
printf 'b line 1\\n'
printf 'b line 2\\n'
: >'$sorted_marks/b-done'
"
expected_sorted='self-tests: running tests/a-slow.test.sh
a line 1
a line 2
self-tests: running tests/b-fast.test.sh
b line 1
b line 2
self-tests: 2 test file(s) passed'
output=$(PIPELINE_JOBS=2 SELF_TESTS_ROOT="$sorted" bash "$step" 2>&1)
rc=$?
check 'parallel sorted output exits 0' "$rc" '0'
check 'parallel output is whole and in sorted file order' \
  "$output" "$expected_sorted"

parallel_fail=$tmp/parallel-fail
parallel_fail_marks=$tmp/parallel-fail-marks
mkdir -p "$parallel_fail/tests" "$parallel_fail_marks"
write_fixture "$parallel_fail/tests/a-fail.test.sh" "
: >'$parallel_fail_marks/a-started'
for _ in \$(seq 1 100); do [ -e '$parallel_fail_marks/b-started' ] && break; sleep 0.05; done
[ -e '$parallel_fail_marks/b-started' ] || exit 1
printf 'a failure 1\\n' >&2
printf 'a failure 2\\n' >&2
: >'$parallel_fail_marks/a-failed'
exit 1
"
write_fixture "$parallel_fail/tests/b-pass.test.sh" "
: >'$parallel_fail_marks/b-started'
for _ in \$(seq 1 100); do [ -e '$parallel_fail_marks/a-failed' ] && break; sleep 0.05; done
[ -e '$parallel_fail_marks/a-failed' ] || exit 1
printf 'b pass 1\\n'
printf 'b pass 2\\n'
: >'$parallel_fail_marks/b-passed'
"
expected_parallel_fail='self-tests: running tests/a-fail.test.sh
a failure 1
a failure 2
self-tests: tests/a-fail.test.sh failed
self-tests: running tests/b-pass.test.sh
b pass 1
b pass 2
self-tests: 1 test file(s) failed'
output=$(PIPELINE_JOBS=2 SELF_TESTS_ROOT="$parallel_fail" bash "$step" 2>&1)
rc=$?
check 'failing parallel file exits 1' "$rc" '1'
check 'failing parallel file does not stop others and keeps sorted output' \
  "$output" "$expected_parallel_fail"
check 'other file completed after failure' \
  "$([ -f "$parallel_fail_marks/b-passed" ] && printf yes || printf no)" 'yes'

partners=$tmp/partners
mkdir -p "$partners/tests"
write_fixture "$partners/tests/a.test.sh" "
: >\"\$TMARK/a\"
for _ in \$(seq 1 \"\$TICKS\"); do [ -e \"\$TMARK/b\" ] && exit 0; sleep 0.05; done
exit 1
"
write_fixture "$partners/tests/b.test.sh" "
: >\"\$TMARK/b\"
for _ in \$(seq 1 \"\$TICKS\"); do [ -e \"\$TMARK/a\" ] && exit 0; sleep 0.05; done
exit 1
"

run_partners() {
  rm -rf "$tmp/marks"
  mkdir -p "$tmp/marks"
  TMARK="$tmp/marks" TICKS="$1" SELF_TESTS_ROOT="$partners" \
    bash "$step" >/dev/null 2>&1
}

(PIPELINE_JOBS=1 run_partners 20)
check 'PIPELINE_JOBS=1 runs one file at a time' "$?" '1'

(PIPELINE_JOBS=0 run_partners 20)
check 'PIPELINE_JOBS=0 clamps to 1' "$?" '1'

(unset PIPELINE_JOBS; PATH="$tmp/bin-two:$PATH" run_partners 100)
check 'unset PIPELINE_JOBS falls back to nproc' "$?" '0'

(PIPELINE_JOBS=abc PATH="$tmp/bin-two:$PATH" run_partners 100)
check 'invalid PIPELINE_JOBS falls back to nproc' "$?" '0'

(PIPELINE_JOBS=-2 PATH="$tmp/bin-two:$PATH" run_partners 100)
check 'negative PIPELINE_JOBS falls back to nproc' "$?" '0'

(unset PIPELINE_JOBS; PATH="$tmp/bin-zero:$PATH" run_partners 20)
check 'nproc=0 clamps to 1' "$?" '1'

(unset PIPELINE_JOBS; PATH="$tmp/bin-fail:$PATH" run_partners 20)
check 'failing nproc falls back to 1' "$?" '1'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
