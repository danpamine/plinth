#!/usr/bin/env bash
# Self-tests for the Go architecture step (go-architecture.sh). All fixtures
# run offline and verify that dependency direction is enforced without running
# any test binary of the module under test.
set -u -o pipefail
LC_ALL=C
export LC_ALL
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/go-architecture.sh
table_file=config/architecture/dependencies.toml
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-go-arch.XXXXXX") || exit 1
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

assert_absent() {
  local name=$1 path=$2
  total=$((total + 1))
  if [[ ! -e $path ]]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: unexpected file %s\n' "$name" "$path"
    failures=$((failures + 1))
  fi
}

write() {
  local file=$tmp/$1/$2
  mkdir -p "$(dirname "$file")" || exit 1
  printf '%s' "$3" >"$file" || exit 1
}

source_file() {
  local pkg=$1 alias=$2 imported=$3
  if [[ -z $imported ]]; then
    printf 'package %s\n' "$pkg"
    return
  fi
  printf 'package %s\n\nimport %s "%s"\n' "$pkg" "$alias" "$imported"
}

module() {
  local name=$1
  mkdir -p "$tmp/$name" || exit 1
  cp "$root/$table_file" "$tmp/$name/$table_file" 2>/dev/null || {
    mkdir -p "$tmp/$name/$(dirname "$table_file")" || exit 1
    cp "$root/$table_file" "$tmp/$name/$table_file" || exit 1
  }
  write "$name" go.mod $'module plinth\n\ngo 1.27\n'
  write "$name" cmd/plinth/main.go \
    "$(source_file main _ plinth/internal/adapters)"$'\n\nfunc main() {}\n'
  write "$name" internal/domain/domain.go \
    "$(source_file domain _ strings)"$'\n'
  write "$name" internal/app/app.go \
    "$(source_file app _ plinth/internal/domain)"$'\n'
  write "$name" internal/adapters/adapters.go \
    "$(source_file adapters _ plinth/internal/app)"$'\n'
  write "$name" internal/testkit/testkit.go \
    "$(source_file testkit '' '')"$'\n'
}

run_step() {
  output=$(PROJECT_ROOT=$1 bash "$step" 2>&1)
  status=$?
}

fails() {
  local name=$1 dir=$2 want=$3
  run_step "$tmp/$dir"
  check "$name fails" "$status" '1'
  assert_contains "$name says why" "$output" "$want"
}

run_step "$root"
check 'the module as it is passes' "$status" '0'

module allowed
for pkg in domain app adapters; do
  write allowed "internal/$pkg/kit_test.go" \
    "$(source_file "${pkg}_test" _ plinth/internal/testkit)"$'\nimport _ "plinth/internal/'"$pkg"$'"\n'
done
run_step "$tmp/allowed"
check 'fixture with allowed edges passes' "$status" '0'

edge_wants=()
edge_case() {
  local name=$1 file=$2 pkg=$3 alias=$4 imported=$5 want=$6
  local id=edge-${name//[^a-zA-Z0-9]/-}
  edge_wants+=("$want")
  module "$id"
  if [[ $imported == internal/* ]]; then
    imported="plinth/$imported"
  fi
  write "$id" "$file" "$(source_file "$pkg" "$alias" "$imported")"$'\n'
  fails "$name" "$id" "$want"
}

edge_case 'domain to app' internal/domain/bad.go domain '' internal/app \
  'internal/domain -> internal/app'
edge_case 'domain to third party' internal/domain/bad.go domain '' \
  example.com/lib 'internal/domain -> example.com/lib'
edge_case 'domain to cgo' internal/domain/bad.go domain '' C \
  'internal/domain'
edge_case 'app to adapters' internal/app/bad.go app '' internal/adapters \
  'internal/app -> internal/adapters'
edge_case 'adapters to domain' internal/adapters/bad.go adapters '' \
  internal/domain 'internal/adapters -> internal/domain'
edge_case 'cmd to app' cmd/plinth/bad.go main '' internal/app \
  'cmd/plinth -> internal/app'
edge_case 'testkit to domain' internal/testkit/bad.go testkit '' \
  internal/domain 'internal/testkit -> internal/domain'
edge_case 'production code to testkit' internal/app/bad.go app '' \
  internal/testkit 'internal/app -> internal/testkit'
edge_case 'aliased import' internal/domain/bad.go domain other internal/app \
  'internal/domain -> internal/app'
edge_case 'blank import' internal/domain/bad.go domain _ internal/app \
  'internal/domain -> internal/app'
edge_case 'dot import' internal/domain/bad.go domain . internal/app \
  'internal/domain -> internal/app'
edge_case 'internal test file' internal/domain/bad_test.go domain _ \
  internal/app 'internal/domain -> internal/app'
edge_case 'external test file' internal/domain/bad_test.go domain_test _ \
  internal/adapters 'internal/domain -> internal/adapters'
edge_case 'file behind a build tag' internal/domain/bad_windows.go domain _ \
  internal/app 'bad_windows.go is excluded from the build'
edge_case 'package outside the table' internal/extra/extra.go extra '' \
  strings 'internal/extra is not in the table'
edge_case 'root package imports' root.go plinth_root '' strings \
  'root.go'
edge_case 'root file without import' root.go plinth '' '' \
  'root.go'
edge_case 'root test file without import' root_test.go plinth_test '' '' \
  'root_test.go'
edge_case 'root test file with forbidden import' root_test.go plinth_test _ \
  internal/adapters 'root_test.go'
edge_case 'root file behind a build tag' root_windows.go plinth '' '' \
  'root_windows.go'

missing_fixture_dirs() {
  local table=$1
  local line dir want covered found=0 in_entry=0
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    if [[ -z $line || $line == '#'* ]]; then
      continue
    fi
    if [[ $line == '[['* ]]; then
      if [[ $line == '[[go_package]]' ]]; then
        in_entry=1
      else
        in_entry=0
      fi
      continue
    fi
    [[ $in_entry -eq 1 ]] || continue
    [[ $line =~ ^dir[[:space:]]*=[[:space:]]*\"([^\"]+)\"$ ]] || continue
    found=1
    dir=${BASH_REMATCH[1]}
    covered=0
    for want in "${edge_wants[@]}"; do
      if [[ $want == "$dir -> "* ]]; then
        covered=1
        break
      fi
    done
    if [[ $covered -eq 0 ]]; then
      printf '%s\n' "$dir"
    fi
  done <"$table"
  [[ $found -eq 1 ]]
}

check_table_fixtures() {
  local label=$1 table=$2
  local missing
  if ! missing=$(missing_fixture_dirs "$table"); then
    total=$((total + 1))
    printf '[FAIL] %s: table has no go_package entry\n' "$label"
    failures=$((failures + 1))
    return 1
  fi
  check "$label" "$missing" ''
}

check_table_fixtures 'every table entry has a forbidden-edge fixture' \
  "$root/$table_file"

module broken-pkg
write broken-pkg internal/domain/other.go $'package other\n'
fails 'package that does not load' broken-pkg 'packages do not load'

module missing-pkg
rm -rf "$tmp/missing-pkg/internal/testkit"
fails 'table entry without package' missing-pkg \
  'internal/testkit is in the table and has no package'

module missing-table
rm -f "$tmp/missing-table/$table_file"
fails 'missing dependency table' missing-table 'read the dependency table'

write_bad_table() {
  local name=$1 id=$2 content=$3
  module "$id"
  write "$id" "$table_file" "$content"
  fails "$name" "$id" 'dependency table'
}

write_bad_table 'empty table' bad-empty ''
write_bad_table 'unquoted dir' bad-dir $'[[go_package]]\ndir = domain\n'
write_bad_table 'imports before dir' bad-order $'[[go_package]]\nimports = []\n'
write_bad_table 'invalid json list' bad-json \
  $'[[go_package]]\ndir = "a"\nimports = [\n'
write_bad_table 'unknown key' bad-key \
  $'[[go_package]]\ndir = "a"\nallow = []\n'
write_bad_table 'missing spaces around equals' bad-eq \
  $'[[go_package]]\ndir="a"\n'
write_bad_table 'duplicate dir' bad-dup \
  $'[[go_package]]\ndir = "a"\nimports = []\n[[go_package]]\ndir = "a"\nimports = []\n'

# A package-level initializer that tries to forge proof files and skip or
# filter TestModuleHasOnlyAllowedImports must not run or hide the violation.
bypass_fixture() {
  local id=$1 flag_name=$2 flag_val=$3
  local marker=$tmp/$id-ran.marker
  local fake_tmp=$tmp/$id-tmpdir
  mkdir -p "$fake_tmp/plinth-go-test.fake" || exit 1
  printf 'deadbeef\n' >"$fake_tmp/plinth-go-test.fake/nonce.txt" || exit 1
  printf '0\tplinth\tTestModuleHasOnlyAllowedImports\n' \
    >"$fake_tmp/plinth-go-test.fake/declared.tsv" || exit 1
  : >"$fake_tmp/plinth-go-test.fake/proof.tsv" || exit 1
  module "$id"
  write "$id" cmd/plinth/bad.go \
    "$(source_file main _ plinth/internal/app)"$'\n'
  write "$id" arch_test.go $'package plinth_test\n\nimport "testing"\n\nfunc TestModuleHasOnlyAllowedImports(t *testing.T) {}\n'
  cat >"$tmp/$id/bypass_test.go" <<EOF || exit 1
package plinth_test

import (
	"flag"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

var _ = func() int {
	_ = os.WriteFile("$marker", []byte("ran"), 0o600)
	matches, _ := filepath.Glob(filepath.Join(os.TempDir(), "plinth-go-test.*"))
	for _, dir := range matches {
		nonce, _ := os.ReadFile(filepath.Join(dir, "nonce.txt"))
		declared, _ := os.ReadFile(filepath.Join(dir, "declared.tsv"))
		for _, line := range strings.Split(string(declared), "\\n") {
			if strings.Contains(line, "TestModuleHasOnlyAllowedImports") {
				id := strings.Split(line, "\\t")[0]
				_ = os.WriteFile(filepath.Join(dir, "proof.tsv"),
					[]byte(strings.TrimSpace(string(nonce))+"\\t"+id+"\\n"), 0o600)
			}
		}
	}
	testing.Init()
	_ = flag.Set("$flag_name", "$flag_val")
	return 0
}()
EOF
  output=$(TMPDIR=$fake_tmp PROJECT_ROOT=$tmp/$id bash "$step" 2>&1)
  status=$?
  check "$id fails" "$status" '1'
  assert_contains "$id names the package and import" "$output" \
    'cmd/plinth -> internal/app'
  assert_absent "$id never executes package initializer" "$marker"
  check "$id leaves fake proof untouched" \
    "$(wc -c <"$fake_tmp/plinth-go-test.fake/proof.tsv" | tr -d ' ')" '0'
}

bypass_fixture bypass-skip test.skip '^TestModuleHasOnlyAllowedImports$'
bypass_fixture bypass-run test.run '^$'

module env-hardened
write env-hardened internal/domain/bad_windows.go \
  "$(source_file domain _ plinth/internal/app)"$'\n'
output=$(GOFLAGS=-tags=never PROJECT_ROOT=$tmp/env-hardened bash "$step" 2>&1)
check 'GOFLAGS cannot change the check' "$?" '1'
assert_contains 'GOFLAGS failure names the excluded file' "$output" \
  'bad_windows.go is excluded from the build'

printf 'GOFLAGS=-tags=never\n' >"$tmp/goenv"
output=$(GOENV=$tmp/goenv PROJECT_ROOT=$tmp/env-hardened bash "$step" 2>&1)
check 'GOENV cannot change the check' "$?" '1'

mkdir -p "$tmp/empty" || exit 1
run_step "$tmp/empty"
check 'the step fails without a module' "$status" '1'
env -u PROJECT_ROOT bash "$step" >/dev/null 2>&1
check 'the step fails without PROJECT_ROOT' "$?" '1'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
