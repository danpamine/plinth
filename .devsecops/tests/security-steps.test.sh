#!/usr/bin/env bash
# Self-tests for the secret, SBOM and vulnerability steps. Each step runs
# against a clean fixture; the destructive checks use dirty fixtures.
set -u -o pipefail
LC_ALL=C
export LC_ALL
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GOFLAGS

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
steps=$root/.devsecops/steps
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

# The dependencies of the Go fixtures come from a module proxy on disk, into a
# module cache of their own, so nothing is downloaded from the network.
export GOPROXY=file://$tmp/proxy GOSUMDB=off GOTOOLCHAIN=local
export GOMODCACHE=$tmp/modcache
trap 'go clean -modcache >/dev/null 2>&1; rm -rf "$tmp"' EXIT HUP INT TERM

# write <fixture> <path> <line>...: one file of a fixture module.
write() {
  local file=$tmp/$1/$2
  shift 2
  mkdir -p "$(dirname "$file")" || exit 1
  printf '%s\n' "$@" > "$file" || exit 1
}

# publish <name> <source line>...: version v1.0.0 of a module in the proxy.
publish() {
  local name=$1 at=example.test/$1@v1.0.0 to=proxy/example.test/$1/@v
  shift
  write src "$at/go.mod" "module example.test/$name" '' 'go 1.21'
  write src "$at/$name.go" "package $name" "$@"
  write "$to" v1.0.0.mod "module example.test/$name" '' 'go 1.21'
  write "$to" v1.0.0.info '{"Version":"v1.0.0"}'
  (cd "$tmp/src" && zip -qr "$tmp/$to/v1.0.0.zip" "$at") || exit 1
}

publish linked '' 'func Safe() {}' '' 'func Vulnerable() {}'
publish other '' 'func Use() {}'
publish testonly '' 'func Use() {}'

# go_module <fixture> <function of linked that main calls>: a committed
# module whose binary links `linked`, whose test uses `testonly` and whose
# second command links `other`.
go_module() {
  write "$1" go.mod 'module example.test/app' '' 'go 1.21' '' 'require (' \
    '	example.test/linked v1.0.0' '	example.test/other v1.0.0' \
    '	example.test/testonly v1.0.0' ')'
  write "$1" cmd/plinth/main.go 'package main' '' \
    'import "example.test/linked"' '' "func main() { linked.$2() }"
  write "$1" cmd/plinth/main_test.go 'package main' '' 'import (' \
    '	"testing"' '' '	"example.test/testonly"' ')' '' \
    'func TestMain(t *testing.T) { testonly.Use() }'
  write "$1" cmd/other/main.go 'package main' '' \
    'import "example.test/other"' '' 'func main() { other.Use() }'
  (cd "$tmp/$1" && go mod tidy >/dev/null 2>&1) || exit 1
  git -C "$tmp/$1" init -q || exit 1
  git -C "$tmp/$1" add -A || exit 1
  git -C "$tmp/$1" -c user.name=fixture -c user.email=fixture@example.test \
    -c commit.gpgsign=false commit -qm fixture || exit 1
}

sbom_of() {
  cat "$tmp/$1/target/sbom/plinth.cdx.json" 2>/dev/null
}

go_module sbom Safe
run_step sbom "$tmp/sbom" "$tmp/sbom.log"
check 'sbom step passes' "$?" '0'
sbom=$(sbom_of sbom)
assert_contains 'sbom is CycloneDX JSON in the build output' \
  "$sbom" '"bomFormat": "CycloneDX"'
assert_contains 'sbom lists a module of the binary' \
  "$sbom" 'example.test/linked'
assert_not_contains 'sbom leaves out a test dependency' \
  "$sbom" 'example.test/testonly'
assert_not_contains 'sbom leaves out what only another command links' \
  "$sbom" 'example.test/other'

go_module sbom-broken Safe
write sbom-broken target/sbom/plinth.cdx.json 'stale'
rm -rf "$tmp/sbom-broken/cmd/plinth"
run_step sbom "$tmp/sbom-broken" "$tmp/sbom-broken.log"
check_failure 'sbom step fails on a module without cmd/plinth' "$?"
assert_not_contains 'a failed sbom step leaves no stale file' \
  "$(sbom_of sbom-broken)" 'stale'

go_module vuln-clean Safe
go_module vuln-dirty Vulnerable

# A local vulnerability database: one advisory on linked.Vulnerable.
modified='2024-01-01T00:00:00Z'
write db index/db.json "{\"modified\":\"$modified\"}"
write db index/modules.json \
  "[{\"path\":\"example.test/linked\",\"vulns\":[{\"id\":\"GO-2000-0001\",\"modified\":\"$modified\"}]}]"
write db index/vulns.json \
  "[{\"id\":\"GO-2000-0001\",\"modified\":\"$modified\",\"aliases\":[]}]"
write db ID/GO-2000-0001.json \
  "{\"schema_version\":\"1.3.1\",\"id\":\"GO-2000-0001\",\"modified\":\"$modified\",\"published\":\"$modified\",\"summary\":\"fixture advisory\",\"details\":\"fixture advisory\",\"database_specific\":{\"url\":\"https://example.test/GO-2000-0001\"},\"affected\":[{\"package\":{\"name\":\"example.test/linked\",\"ecosystem\":\"Go\"},\"ranges\":[{\"type\":\"SEMVER\",\"events\":[{\"introduced\":\"0\"}]}],\"ecosystem_specific\":{\"imports\":[{\"path\":\"example.test/linked\",\"symbols\":[\"Vulnerable\"]}]}}]}"

# The step runs the real govulncheck against the local database.
govulncheck=$(command -v govulncheck) || {
  printf 'govulncheck is not installed\n' >&2
  exit 1
}
write offline govulncheck '#!/usr/bin/env bash' \
  "exec '$govulncheck' -db 'file://$tmp/db' \"\$@\""
chmod +x "$tmp/offline/govulncheck" || exit 1

run_offline_vulnerability() {
  PATH="$tmp/offline:$PATH" run_step vulnerability "$tmp/$1" "$tmp/$1.log"
}

run_offline_vulnerability vuln-clean
check 'a vulnerable function that is not called passes' "$?" '0'
run_offline_vulnerability vuln-dirty
rc=$?
check_failure 'vulnerability step fails on a reached vulnerability' "$rc"
report=$(cat "$tmp/vuln-dirty.log")
assert_contains 'vulnerability step names the advisory' \
  "$report" 'GO-2000-0001'
assert_contains 'vulnerability step names the module' \
  "$report" 'example.test/linked'
assert_contains 'vulnerability step reports in text mode' \
  "$report" 'Vulnerability #1'

# A missing module or tool is never a pass.
mkdir -p "$tmp/no-module" "$tmp/no-tool" || exit 1
for tool in bash go git dirname mkdir rm; do
  ln -s "$(command -v "$tool")" "$tmp/no-tool/$tool" || exit 1
done
for step in sbom vulnerability; do
  run_step "$step" "$tmp/no-module" "$tmp/$step-no-module.log"
  check_failure "$step fails without a module" "$?"
  assert_contains "$step says there is no module" \
    "$(cat "$tmp/$step-no-module.log")" 'no go.mod'
  PATH=$tmp/no-tool PROJECT_ROOT=$tmp/vuln-clean \
    "$tmp/no-tool/bash" "$steps/$step.sh" >"$tmp/$step-no-tool.log" 2>&1
  check_failure "$step fails without its tool" "$?"
  assert_contains "$step names the missing tool" \
    "$(cat "$tmp/$step-no-tool.log")" 'is not installed'
done

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
