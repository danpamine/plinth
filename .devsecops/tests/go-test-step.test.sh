#!/usr/bin/env bash
# Self-tests for the Go test step. The step runs against a fixture module
# that passes and against modules that skip, miss tests, race or depend on
# the order of their tests.
set -u -o pipefail
LC_ALL=C
export LC_ALL
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/go-test.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-go-test.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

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
    printf '[FAIL] %s: unexpectedly contains %s\n' "$name" "$needle"
    printf '%s\n' "$haystack" | sed 's/^/    /' >&2
    failures=$((failures + 1))
  fi
}

# write <module> <path> <printf format>: one file of a fixture module.
write() {
  local file=$tmp/$1/$2
  mkdir -p "$(dirname "$file")" || exit 1
  # shellcheck disable=SC2059
  printf "$3" > "$file" || exit 1
}

source_file='package main\n\nfunc main() {}\n'
head='package main\n\nimport "testing"\n\n'
passing="${head}func TestPass(t *testing.T) {}\n"

# module <name> [<main_test.go>]: a module with one main package.
module() {
  write "$1" go.mod "module example.test/$1\n\ngo 1.21\n"
  write "$1" main.go "$source_file"
  if (($# > 1)); then
    write "$1" main_test.go "$2"
  fi
}

# run_step <module>: sets output and status.
run_step() {
  output=$(PROJECT_ROOT=$tmp/$1 bash "$step" 2>&1)
  status=$?
}

# fails <name> <module> <message>
fails() {
  run_step "$2"
  check "$1 fails" "$status" '1'
  assert_contains "$1 says why" "$output" "$3"
}

# fails_on_a_repeated_run <name> <module> <message>: shuffled order shows an
# order dependency only in some runs.
fails_on_a_repeated_run() {
  local run
  for ((run = 0; run < 40; run++)); do
    run_step "$2"
    ((status == 0)) || break
  done
  check "$1 fails" "$status" '1'
  assert_contains "$1 says why" "$output" "$3"
}

module clean "$passing"
run_step clean
check 'a clean module passes' "$status" '0'
assert_contains 'the pass lists the package' "$output" 'example.test/clean'

module external "package main_test\n\nimport \"testing\"\n\n\
func TestPass(t *testing.T) {}\n"
run_step external
check 'an external test package counts as tests' "$status" '0'

n=0
for call in 't.Skip("x")' 't.Skipf("x")' 't.SkipNow()'; do
  n=$((n + 1))
  module "skip$n" "${head}func TestSkip(t *testing.T) {\n\t$call\n}\n"
  fails "a test with $call" "skip$n" 'skipped tests are not allowed'
done

module hidden-skip "${head}func TestSkip(t *testing.T) {
\tskip := t.Skip\n\tskip(\"x\")\n}\n"
fails 'a skip that only shows at run time' hidden-skip \
  'a test was skipped at run time'

module loud-skip "package main\n\nimport (\n\t\"fmt\"\n\t\"os\"\n\t\"strings\"
\t\"testing\"\n)\n\nfunc TestMain(m *testing.M) {\n\tcode := m.Run()
\tfmt.Print(strings.Repeat(\"noise\\\\n\", 200000))\n\tos.Exit(code)\n}\n
func TestSkip(t *testing.T) {\n\tskip := t.Skip\n\tskip(\"x\")\n}\n"
fails 'a run-time skip followed by much output' loud-skip \
  'a test was skipped at run time'

module bare
fails 'a module with no test file' bare 'example.test/bare'

module partial "$passing"
write partial lonely/lonely.go 'package lonely\n'
fails 'a package with no test file' partial \
  'package without a test file: example.test/partial/lonely'

module excluded
write excluded main_test.go "//go:build never\n\n$passing"
fails 'a test file that is never built' excluded 'without a test file'

module hollow 'package main\n'
fails 'test files without a test' hollow 'the module has no tests'

module partial-hollow "$passing"
write partial-hollow sub/sub.go 'package sub\n'
write partial-hollow sub/sub_test.go 'package sub\n'
fails 'a package with test files and no test' partial-hollow \
  'package ran no test: example.test/partial-hollow/sub'

exit_main='package main\n\nimport (\n\t"os"\n\t"testing"\n)\n\nfunc TestMain(m *testing.M) {\n\tos.Exit(0)\n}\n\nfunc TestPass(t *testing.T) {}\n'
module exit-main "$exit_main"
fails 'a TestMain that exits before m.Run' exit-main \
  'package ran no test: example.test/exit-main'
assert_contains 'exit-main names the missed test' "$output" \
  'test did not run: example.test/exit-main: TestPass'

filtered_main='package main\n\nimport (\n\t"flag"\n\t"os"\n\t"testing"\n)\n\nfunc TestMain(m *testing.M) {\n\t_ = flag.Set("test.run", "^TestPass$")\n\tos.Exit(m.Run())\n}\n\nfunc TestPass(t *testing.T) {}\nfunc TestHidden(t *testing.T) {}\n'
module filtered-main "$filtered_main"
fails 'a TestMain that sets test.run' filtered-main \
  'test did not run: example.test/filtered-main: TestHidden'
assert_not_contains 'filtered-main does not flag TestPass' "$output" \
  'test did not run: example.test/filtered-main: TestPass'

module filtered-sub "$passing"
write filtered-sub sub/sub.go 'package sub\n'
write filtered-sub sub/sub_test.go 'package sub\n\nimport (\n\t"flag"\n\t"os"\n\t"testing"\n)\n\nfunc TestMain(m *testing.M) {\n\t_ = flag.Set("test.run", "^TestPass$")\n\tos.Exit(m.Run())\n}\n\nfunc TestPass(t *testing.T) {}\nfunc TestHidden(t *testing.T) {}\n'
fails 'a subpackage TestMain that sets test.run' filtered-sub \
  'test did not run: example.test/filtered-sub/sub: TestHidden'

module filtered-init 'package main\n\nimport (\n\t"flag"\n\t"testing"\n)\n\nfunc init() {\n\ttesting.Init()\n\t_ = flag.Set("test.run", "^TestPass$")\n}\n\nfunc TestPass(t *testing.T) {}\nfunc TestHidden(t *testing.T) {}\n'
fails 'an init that sets test.run' filtered-init \
  'test did not run: example.test/filtered-init: TestHidden'

module forged-init 'package main\n\nimport (\n\t"flag"\n\t"fmt"\n\t"testing"\n)\n\nfunc init() {\n\ttesting.Init()\n\t_ = flag.Set("test.run", "^TestPass$")\n\tfmt.Println("=== RUN   TestHidden")\n\tfmt.Println("--- PASS: TestHidden (0.00s)")\n}\n\nfunc TestPass(t *testing.T) {}\nfunc TestHidden(t *testing.T) {}\n'
fails 'an init that filters and prints plain run and pass lines' forged-init \
  'test did not run: example.test/forged-init: TestHidden'

module forged-var 'package main\n\nimport (\n\t"flag"\n\t"fmt"\n\t"testing"\n)\n\nvar _ = func() int {\n\ttesting.Init()\n\t_ = flag.Set("test.run", "^TestPass$")\n\tfmt.Println("=== RUN   TestHidden")\n\tfmt.Println("--- PASS: TestHidden (0.00s)")\n\treturn 0\n}()\n\nfunc TestPass(t *testing.T) {}\nfunc TestHidden(t *testing.T) {}\n'
fails 'a package-level initializer that filters and prints plain run and pass lines' forged-var \
  'test did not run: example.test/forged-var: TestHidden'

module forged-marked-init 'package main\n\nimport (\n\t"flag"\n\t"fmt"\n\t"testing"\n)\n\nfunc init() {\n\ttesting.Init()\n\t_ = flag.Set("test.run", "^TestPass$")\n\tfmt.Println("\\x16=== RUN   TestHidden")\n\tfmt.Println("\\x16--- PASS: TestHidden (0.00s)")\n}\n\nfunc TestPass(t *testing.T) {}\nfunc TestHidden(t *testing.T) {}\n'
fails 'an init that filters and prints marked run and pass lines' forged-marked-init \
  'test did not run: example.test/forged-marked-init: TestHidden'

module filtered-all 'package main\n\nimport (\n\t"flag"\n\t"os"\n\t"testing"\n)\n\nfunc TestMain(m *testing.M) {\n\t_ = flag.Set("test.run", "^$")\n\tos.Exit(m.Run())\n}\n\nfunc TestPass(t *testing.T) {}\n'
fails 'a TestMain that filters out every test' filtered-all \
  'package ran no test: example.test/filtered-all'
assert_contains 'filtered-all names the missed test' "$output" \
  'test did not run: example.test/filtered-all: TestPass'

module filtered-external 'package main\n\nimport (\n\t"flag"\n\t"testing"\n)\n\nfunc init() {\n\ttesting.Init()\n\t_ = flag.Set("test.run", "^(TestPass|TestExt)$")\n}\n\nfunc TestPass(t *testing.T) {}\n'
write filtered-external ext_test.go 'package main_test\n\nimport "testing"\n\nfunc TestExt(t *testing.T) {}\nfunc TestHidden(t *testing.T) {}\n'
fails 'a filtered external test' filtered-external \
  'test did not run: example.test/filtered-external: TestHidden'

module subtest-spoof 'package main\n\nimport (\n\t"flag"\n\t"testing"\n)\n\nfunc init() {\n\ttesting.Init()\n\t_ = flag.Set("test.run", "^TestPass$")\n}\n\nfunc TestPass(t *testing.T) {\n\tt.Run("TestHidden", func(t *testing.T) {})\n}\nfunc TestHidden(t *testing.T) {}\n'
fails 'a subtest with the same name as a missed test' subtest-spoof \
  'test did not run: example.test/subtest-spoof: TestHidden'

module aliased-testing 'package main\n\nimport (\n\t"flag"\n\tgotest "testing"\n)\n\nfunc init() {\n\tgotest.Init()\n\t_ = flag.Set("test.run", "^TestPass$")\n}\n\nfunc TestPass(t *gotest.T) {}\nfunc TestAlias(t *gotest.T) {}\n'
fails 'a missed test using an aliased testing import' aliased-testing \
  'test did not run: example.test/aliased-testing: TestAlias'

module dot-testing 'package main\n\nimport (\n\t"flag"\n\t. "testing"\n)\n\nfunc init() {\n\tInit()\n\t_ = flag.Set("test.run", "^TestPass$")\n}\n\nfunc TestPass(t *T) {}\nfunc TestDot(t *T) {}\n'
fails 'a missed test using a dot testing import' dot-testing \
  'test did not run: example.test/dot-testing: TestDot'

module type-alias-same 'package main\n\nimport (\n\t"flag"\n\t"testing"\n)\n\ntype T = testing.T\n\nfunc init() {\n\ttesting.Init()\n\t_ = flag.Set("test.skip", "^TestAliasType$")\n}\n\nfunc TestPass(t *testing.T) {}\nfunc TestAliasType(t *T) {}\n'
fails 'a missed test using a same-file testing.T alias' type-alias-same \
  'test did not run: example.test/type-alias-same: TestAliasType'
assert_not_contains 'type-alias-same does not flag TestPass' "$output" \
  'test did not run: example.test/type-alias-same: TestPass'

module type-alias-other 'package main\n\nimport (\n\t"flag"\n\t"testing"\n)\n\ntype T = testing.T\n\nfunc init() {\n\ttesting.Init()\n\t_ = flag.Set("test.skip", "^TestNoImport$")\n}\n\nfunc TestPass(t *testing.T) {}\n'
write type-alias-other no_import_test.go 'package main\n\nfunc TestNoImport(t *T) {}\n'
fails 'a missed test using a cross-file testing.T alias without importing testing' \
  type-alias-other \
  'test did not run: example.test/type-alias-other: TestNoImport'
assert_not_contains 'type-alias-other does not flag TestPass' "$output" \
  'test did not run: example.test/type-alias-other: TestPass'

module type-alias-pass 'package main\n\nimport "testing"\n\ntype T = testing.T\n\nfunc TestPass(t *testing.T) {}\n'
write type-alias-pass no_import_test.go 'package main // no imports\n\nfunc TestNoImport(t *T) {}\n'
write type-alias-pass semi_test.go 'package main; func TestSemi(t *T) {}\n'
run_step type-alias-pass
check 'tests using a cross-file alias without importing testing pass when run' \
  "$status" '0'

module other-pkg-t 'package main\n\nimport "example.test/other-pkg-t/other"\n\nfunc TestPass(t *other.T) {}\nfunc TestHidden(t *other.T) {}\n'
write other-pkg-t other/other.go 'package other\n\nimport "testing"\n\ntype T = testing.T\n'
write other-pkg-t other/other_test.go 'package other\n\nimport "testing"\n\nfunc TestOther(t *testing.T) {}\n'
write other-pkg-t skip_test.go 'package main\n\nimport (\n\t"flag"\n\t"testing"\n)\n\nfunc init() {\n\ttesting.Init()\n\t_ = flag.Set("test.skip", "^TestHidden$")\n}\n'
fails 'a missed test using *x.T without importing testing' other-pkg-t \
  'test did not run: example.test/other-pkg-t: TestHidden'
assert_not_contains 'other-pkg-t does not flag TestPass' "$output" \
  'test did not run: example.test/other-pkg-t: TestPass'

module alias-non-tests 'package main\n\nimport "testing"\n\ntype T = testing.T\ntype helper struct{}\n\nfunc (helper) TestMethod(t *T) {}\nfunc Testhelper(t *T) {}\nfunc TestPass(t *T) {}\n'
run_step alias-non-tests
check 'non-test declarations with *T are ignored' "$status" '0'

module bare-test-name 'package main\n\nimport (\n\t"flag"\n\t"testing"\n)\n\nfunc init() {\n\ttesting.Init()\n\t_ = flag.Set("test.run", "^TestPass$")\n}\n\nfunc TestPass(t *testing.T) {}\nfunc Test(t *testing.T) {}\n'
fails 'a missed test named Test' bare-test-name \
  'test did not run: example.test/bare-test-name: Test'

module same-name-both "$passing"
write same-name-both ext_test.go 'package main_test\n\nimport "testing"\n\nfunc TestPass(t *testing.T) {}\n'
run_step same-name-both
check 'same test name in internal and external packages passes' "$status" '0'

module non-test-decls 'package main\n\nimport "testing"\n\ntype helper struct{}\n\nfunc (helper) TestMethod(t *testing.T) {}\nfunc Testhelper(x int) {}\n\n// func TestCommented(t *testing.T) {}\nvar _ = `func TestInString(t *testing.T) {}`\n\nfunc TestPass(t *testing.T) {}\n'
write non-test-decls main.go 'package main\n\nimport "testing"\n\nfunc main() {}\nfunc TestNotATest(t *testing.T) {}\n'
run_step non-test-decls
check 'non-test declarations are ignored' "$status" '0'

module partial-exit "$passing"
write partial-exit sub/sub.go 'package sub\n'
write partial-exit sub/sub_test.go 'package sub\n\nimport (\n\t"os"\n\t"testing"\n)\n\nfunc TestMain(m *testing.M) {\n\tos.Exit(0)\n}\n\nfunc TestPass(t *testing.T) {}\n'
fails 'a subpackage TestMain that exits before m.Run' partial-exit \
  'package ran no test: example.test/partial-exit/sub'

module forged-json 'package main\n\nimport (\n\t"fmt"\n\t"os"\n\t"testing"\n)\n\nfunc TestMain(m *testing.M) {\n\tfmt.Println(`{\042Action\042:\042run\042,\042Package\042:\042example.test/forged-json\042,\042Test\042:\042TestFake\042}`)\n\tos.Exit(0)\n}\n\nfunc TestPass(t *testing.T) {}\n'
fails 'a forged run event in TestMain output' forged-json \
  'package ran no test: example.test/forged-json'

module test-main-runs 'package main\n\nimport (\n\t"os"\n\t"testing"\n)\n\nfunc TestMain(m *testing.M) {\n\tos.Exit(m.Run())\n}\n\nfunc TestPass(t *testing.T) {}\n'
run_step test-main-runs
check 'a TestMain that calls m.Run passes' "$status" '0'

module test-main-empty 'package main\n\nimport (\n\t"os"\n\t"testing"\n)\n\nfunc TestMain(m *testing.M) {\n\tos.Exit(m.Run())\n}\n'
fails 'a TestMain that calls m.Run with no tests' test-main-empty \
  'package ran no test: example.test/test-main-empty'

module multi-fail "$passing"
write multi-fail a/a.go 'package a\n'
write multi-fail a/a_test.go 'package a\n\nimport "testing"\n\nfunc TestA(t *testing.T) {\n\tt.Fail()\n}\n'
write multi-fail b/b.go 'package b\n'
write multi-fail b/b_test.go 'package b\n\nimport "testing"\n\nfunc TestB(t *testing.T) {\n\tt.Fail()\n}\n'
fails 'multiple failing packages' multi-fail 'failure summary'
assert_contains 'multi-fail names package a' "$output" \
  'FAIL example.test/multi-fail/a'
assert_contains 'multi-fail names package b' "$output" \
  'FAIL example.test/multi-fail/b'
assert_contains 'multi-fail names test A' "$output" \
  'test example.test/multi-fail/a: TestA'
assert_contains 'multi-fail names test B' "$output" \
  'test example.test/multi-fail/b: TestB'

module failing "${head}func TestBroken(t *testing.T) {\n\tt.Fail()\n}\n"
fails 'a failing test' failing 'failure summary'
assert_contains 'the summary names the package' "$output" \
  'FAIL example.test/failing'
assert_contains 'the summary names the test' "$output" \
  'test example.test/failing: TestBroken'

many=$head
for name in A B C D E F; do
  many+="func Test$name(t *testing.T) {\n\tt.Fail()\n}\n"
done
module crowded "$many"
output=$(ENGINE_TAIL_LINES=4 PROJECT_ROOT=$tmp/crowded bash "$step" 2>&1)
assert_contains 'a long summary counts what it omits' "$output" \
  'and 5 more failing test(s) omitted'

module racy "package main\n\nimport (\n\t\"sync\"\n\t\"testing\"\n)\n\n\
func TestRace(t *testing.T) {\n\tvar wg sync.WaitGroup\n\tn := 0
\tfor range [2]int{} {\n\t\twg.Add(1)
\t\tgo func() {\n\t\t\tdefer wg.Done()\n\t\t\tn++\n\t\t}()\n\t}
\twg.Wait()\n\t_ = n\n}\n"
fails_on_a_repeated_run 'a data race' racy 'data race'

module ordered "${head}var ready bool\n
func TestFirst(t *testing.T) { ready = true }\n
func TestSecond(t *testing.T) {\n\tif !ready {\n\t\tt.Fatal(\"order\")\n\t}\n}\n"
fails_on_a_repeated_run 'a test that depends on the order' ordered \
  'TestSecond'

module narrowed "${head}func TestBroken(t *testing.T) {\n\tt.Fail()\n}\n
func TestPass(t *testing.T) {}\n"
output=$(GOFLAGS=-run=TestPass PROJECT_ROOT=$tmp/narrowed bash "$step" 2>&1)
check 'GOFLAGS cannot narrow the tests' "$?" '1'
assert_contains 'the narrowed run still fails on the test' "$output" \
  'TestBroken'

mkdir -p "$tmp/empty" || exit 1
run_step empty
check 'the step fails without a module' "$status" '1'
env -u PROJECT_ROOT bash "$step" >/dev/null 2>&1
check 'the step fails without PROJECT_ROOT' "$?" '1'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
