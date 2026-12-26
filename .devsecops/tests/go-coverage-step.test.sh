#!/usr/bin/env bash
# Self-tests for the Go coverage step. The step runs against a fixture module
# that is fully covered and against modules that miss a statement, exclude
# code or change what is measured.
set -u -o pipefail
LC_ALL=C
export LC_ALL
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GOFLAGS

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/go-coverage.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-go-coverage.XXXXXX") || exit 1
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

# write <module> <path> <content>: one file of a fixture module.
write() {
  local file=$tmp/$1/$2
  mkdir -p "$(dirname "$file")" || exit 1
  printf '%s\n' "$3" > "$file" || exit 1
}

full='package a

func One() int { return 1 }'
full_test='package a

import "testing"

func TestOne(t *testing.T) { One() }'
half='package b

func Pick(first bool) int {
	if first {
		return 1
	}
	return 2
}'
half_test='package b

import "testing"

func TestPick(t *testing.T) { Pick(true) }'

# module <name>: a module with one fully covered package.
module() {
  write "$1" go.mod "module example.test/$1

go 1.21"
  write "$1" a/a.go "$full"
  write "$1" a/a_test.go "$full_test"
}

# run_step <module>: sets output and status.
run_step() {
  output=$(PROJECT_ROOT=$tmp/$1 bash "$step" 2>&1)
  status=$?
}

passes() {
  run_step "$2"
  check "$1 passes" "$status" '0'
}

# fails <name> <module> <message>
fails() {
  run_step "$2"
  check "$1 fails" "$status" '1'
  assert_contains "$1 says why" "$output" "$3"
}

module covered
passes 'a fully covered module' covered

module low
write low b/b.go "$half"
write low b/b_test.go "$half_test"
fails 'a package below 100%' low \
  'go-coverage: example.test/low/b: b.go lines 7-7 not covered'

module untested
write untested b/b.go "$half"
fails 'a package without tests' untested \
  'go-coverage: example.test/untested/b: b.go lines'

module one-short
{
  printf 'package a\n\nfunc Many(stop bool) int {\n\tn := 0\n'
  for ((line = 0; line < 2500; line++)); do
    printf '\tn++\n'
  done
  printf '\tif stop {\n\t\treturn 0\n\t}\n\treturn n\n}\n'
} > "$tmp/one-short/a/a.go" || exit 1
write one-short a/a_test.go 'package a

import "testing"

func TestMany(t *testing.T) { Many(false) }'
fails 'one statement among thousands' one-short 'not covered'

module broken
write broken a/a_test.go 'package a

import "testing"

func TestOne(t *testing.T) { One(); t.Fatal("boom") }'
fails 'a failing test' broken 'boom'

n=0
for file in .codecov.yml codecov.yml .codecov.yaml codecov.yaml .coverignore \
  .covignore .testcoverage.yml .testcoverage.yaml; do
  n=$((n + 1))
  module "excluded$n"
  write "excluded$n" "$file" ''
  fails "the exclusion file $file" "excluded$n" \
    "coverage exclusion file: $file"
done

n=0
for directive in '// coverage:ignore' '//nocover' '// no-cover' \
  '// cover:ignore' '//cov-off' 'var x = 1 // LCOV_EXCL_LINE'; do
  n=$((n + 1))
  module "directive$n"
  write "directive$n" a/extra.go "package a

$directive"
  fails "the directive $directive" "directive$n" 'a/extra.go:3'
done

n=0
for constraint in '//go:build never' '//go:build linux' '// +build never'; do
  n=$((n + 1))
  module "constraint$n"
  write "constraint$n" a/extra.go "$constraint

package a"
  fails "the constraint $constraint" "constraint$n" 'a/extra.go:1'
done

module suffix
write suffix a/a_windows.go 'package a

func Two() int { return 2 }'
fails 'a file name suffix that leaves a file out' suffix 'a_windows.go'

module flags
for flag in -tags=x -coverpkg=./a -overlay=x.json -run=TestOne -skip=TestOne \
  -short -test.short=true -exec=true -toolexec=true; do
  output=$(GOFLAGS=$flag PROJECT_ROOT=$tmp/flags bash "$step" 2>&1)
  check "GOFLAGS=$flag fails" "$?" '1'
  assert_contains "GOFLAGS=$flag is named" "$output" \
    "GOFLAGS must not change the measure: $flag"
done
output=$(GOFLAGS=-buildvcs=false PROJECT_ROOT=$tmp/flags bash "$step" 2>&1)
check 'a GOFLAGS that leaves the measure alone passes' "$?" '0'

mkdir -p "$tmp/empty" || exit 1
run_step empty
check 'the step fails without a module' "$status" '1'
env -u PROJECT_ROOT bash "$step" >/dev/null 2>&1
check 'the step fails without PROJECT_ROOT' "$?" '1'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
