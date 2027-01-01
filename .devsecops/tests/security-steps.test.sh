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

make_fixture() {
  local dir=$1
  mkdir -p "$dir" || exit 1
  printf 'package fixture\n' > "$dir/fixture.go"
}

run_step() {
  local step=$1 fixture=$2 log=$3
  env -u RUNNER_MODE -u GUARD_BASE -u PIPELINE_BASE -u GITHUB_BASE_REF \
    PROJECT_ROOT="$fixture" bash "$steps/$step.sh" >"$log" 2>&1
}

secret_clean=$tmp/secret-clean
make_fixture "$secret_clean"
printf 'application configuration\n' > "$secret_clean/config.txt"
run_step secrets "$secret_clean" "$tmp/secret-clean.log"
check 'secret step passes on a clean fixture' "$?" '0'

# The token is assembled at runtime so the fixture's secret is never
# present in this test file and therefore never in a commit.
secret_dirty=$tmp/secret-dirty
make_fixture "$secret_dirty"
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

aws_key='AKIA''J7K6M2N4P5Q3R7T5'
secret_aws=$tmp/secret-aws
make_fixture "$secret_aws"
printf 'aws_access_key_id = %s\n' "$aws_key" > "$secret_aws/creds.txt"
run_step secrets "$secret_aws" "$tmp/secret-aws.log"
check_failure 'secret step fails on a fake AWS key' "$?"
assert_contains 'secret step names the AWS rule' \
  "$(cat "$tmp/secret-aws.log")" 'aws-access-token'
assert_contains 'secret step redacts the AWS key' \
  "$(cat "$tmp/secret-aws.log")" 'REDACTED'

secret_config=$tmp/secret-config
make_fixture "$secret_config"
printf 'aws_access_key_id = %s\n' "$aws_key" > "$secret_config/creds.txt"
printf '[allowlist]\npaths = [".*"]\n' > "$secret_config/.gitleaks.toml"
run_step secrets "$secret_config" "$tmp/secret-config.log"
check_failure 'secret step rejects .gitleaks.toml even with a fake AWS key' "$?"
assert_contains 'secret step names .gitleaks.toml' \
  "$(cat "$tmp/secret-config.log")" '.gitleaks.toml'
assert_contains 'secret step says configuration is not allowed' \
  "$(cat "$tmp/secret-config.log")" 'not allowed'

for cfg in .gitleaksignore sub/.gitleaks.toml .gitleaks.yaml gitleaks.toml gitleaksignore; do
  slug=${cfg//\//-}
  fixture=$tmp/secret-cfg-$slug
  make_fixture "$fixture"
  mkdir -p "$(dirname "$fixture/$cfg")" || exit 1
  printf 'placeholder\n' > "$fixture/$cfg"
  run_step secrets "$fixture" "$tmp/secret-cfg-$slug.log"
  check_failure "secret step rejects $cfg" "$?"
  assert_contains "secret step names $cfg" \
    "$(cat "$tmp/secret-cfg-$slug.log")" "$cfg"
done

# Build the marker in parts so this test file does not match the check itself.
allow_marker='gitleaks'':allow'
secret_allow=$tmp/secret-allow
make_fixture "$secret_allow"
printf 'note = "ok" # %s\n' "$allow_marker" > "$secret_allow/note.txt"
run_step secrets "$secret_allow" "$tmp/secret-allow.log"
check_failure 'secret step rejects inline allow comment' "$?"
assert_contains 'secret step names the inline allow file' \
  "$(cat "$tmp/secret-allow.log")" 'note.txt'
assert_contains 'secret step names the inline allow marker' \
  "$(cat "$tmp/secret-allow.log")" "$allow_marker"

secret_allow_key=$tmp/secret-allow-key
make_fixture "$secret_allow_key"
printf 'aws_access_key_id = %s # %s\n' "$aws_key" "$allow_marker" \
  > "$secret_allow_key/creds.txt"
run_step secrets "$secret_allow_key" "$tmp/secret-allow-key.log"
check_failure 'secret step rejects inline allow beside a fake AWS key' "$?"
assert_contains 'secret step names inline allow beside a fake AWS key' \
  "$(cat "$tmp/secret-allow-key.log")" "$allow_marker"
assert_not_contains 'secret step does not leak secret beside inline allow' \
  "$(cat "$tmp/secret-allow-key.log")" "$aws_key"

secret_staged=$tmp/secret-staged
make_fixture "$secret_staged"
git -C "$secret_staged" init -q || exit 1
git -C "$secret_staged" config user.name fixture
git -C "$secret_staged" config user.email fixture@example.test
git -C "$secret_staged" add fixture.go || exit 1
git -C "$secret_staged" -c commit.gpgsign=false commit -qm fixture || exit 1
printf '[allowlist]\npaths = [".*"]\n' > "$secret_staged/.gitleaks.toml"
git -C "$secret_staged" add .gitleaks.toml || exit 1
env -u RUNNER_MODE -u GUARD_BASE -u PIPELINE_BASE -u GITHUB_BASE_REF \
  PROJECT_ROOT="$secret_staged" RUNNER_MODE=pre-commit \
  bash "$steps/secrets.sh" >"$tmp/secret-staged-cfg.log" 2>&1
check_failure 'pre-commit rejects staged .gitleaks.toml' "$?"
assert_contains 'pre-commit names staged .gitleaks.toml' \
  "$(cat "$tmp/secret-staged-cfg.log")" '.gitleaks.toml'
git -C "$secret_staged" rm -qf .gitleaks.toml || exit 1
printf 'note = "ok" # %s\n' "$allow_marker" > "$secret_staged/note.txt"
git -C "$secret_staged" add note.txt || exit 1
env -u RUNNER_MODE -u GUARD_BASE -u PIPELINE_BASE -u GITHUB_BASE_REF \
  PROJECT_ROOT="$secret_staged" RUNNER_MODE=pre-commit \
  bash "$steps/secrets.sh" >"$tmp/secret-staged-allow.log" 2>&1
check_failure 'pre-commit rejects staged inline allow comment' "$?"
assert_contains 'pre-commit names staged inline allow marker' \
  "$(cat "$tmp/secret-staged-allow.log")" "$allow_marker"

init_secret_repo() {
  local dir=$1
  make_fixture "$dir"
  git -C "$dir" init -q || exit 1
  git -C "$dir" config user.name fixture
  git -C "$dir" config user.email fixture@example.test
  git -C "$dir" add fixture.go || exit 1
  git -C "$dir" -c commit.gpgsign=false commit -qm base || exit 1
}

run_secrets_ci() {
  local dir=$1 log=$2
  shift 2
  env -u RUNNER_MODE -u GUARD_BASE -u PIPELINE_BASE -u GITHUB_BASE_REF \
    "$@" PROJECT_ROOT="$dir" RUNNER_MODE=ci \
    bash "$steps/secrets.sh" >"$log" 2>&1
}

secret_hist_dirty=$tmp/secret-hist-dirty
init_secret_repo "$secret_hist_dirty"
hist_dirty_base=$(git -C "$secret_hist_dirty" rev-parse HEAD) || exit 1
printf 'aws_access_key_id = %s\n' "$aws_key" > "$secret_hist_dirty/creds.txt"
git -C "$secret_hist_dirty" add creds.txt || exit 1
git -C "$secret_hist_dirty" -c commit.gpgsign=false commit -qm add-key || exit 1
git -C "$secret_hist_dirty" rm -qf creds.txt || exit 1
git -C "$secret_hist_dirty" -c commit.gpgsign=false commit -qm remove-key || exit 1
run_secrets_ci "$secret_hist_dirty" "$tmp/secret-hist-dirty.log" \
  "GUARD_BASE=$hist_dirty_base"
check_failure 'ci rejects a fake key removed in the next commit' "$?"
assert_contains 'ci history scan names the AWS rule' \
  "$(cat "$tmp/secret-hist-dirty.log")" 'aws-access-token'
assert_contains 'ci history scan redacts the AWS key' \
  "$(cat "$tmp/secret-hist-dirty.log")" 'REDACTED'
assert_not_contains 'ci history scan does not leak the AWS key' \
  "$(cat "$tmp/secret-hist-dirty.log")" "$aws_key"

secret_hist_allow=$tmp/secret-hist-allow
init_secret_repo "$secret_hist_allow"
hist_allow_base=$(git -C "$secret_hist_allow" rev-parse HEAD) || exit 1
printf 'aws_access_key_id = %s # %s\n' "$aws_key" "$allow_marker" \
  > "$secret_hist_allow/creds.txt"
git -C "$secret_hist_allow" add creds.txt || exit 1
git -C "$secret_hist_allow" -c commit.gpgsign=false commit -qm add-allow || exit 1
git -C "$secret_hist_allow" rm -qf creds.txt || exit 1
git -C "$secret_hist_allow" -c commit.gpgsign=false commit -qm remove-allow || exit 1
run_secrets_ci "$secret_hist_allow" "$tmp/secret-hist-allow.log" \
  "GUARD_BASE=$hist_allow_base"
check_failure 'ci rejects a removed fake key with inline allow' "$?"
assert_contains 'ci inline allow scan names the AWS rule' \
  "$(cat "$tmp/secret-hist-allow.log")" 'aws-access-token'
assert_contains 'ci inline allow scan redacts the AWS key' \
  "$(cat "$tmp/secret-hist-allow.log")" 'REDACTED'
assert_not_contains 'ci history scan does not leak inline-allowed key' \
  "$(cat "$tmp/secret-hist-allow.log")" "$aws_key"

secret_hist_clean=$tmp/secret-hist-clean
init_secret_repo "$secret_hist_clean"
hist_clean_base=$(git -C "$secret_hist_clean" rev-parse HEAD) || exit 1
printf 'clean change\n' > "$secret_hist_clean/clean.txt"
git -C "$secret_hist_clean" add clean.txt || exit 1
git -C "$secret_hist_clean" -c commit.gpgsign=false commit -qm clean || exit 1
git -C "$secret_hist_clean" rm -qf clean.txt || exit 1
git -C "$secret_hist_clean" -c commit.gpgsign=false commit -qm remove-clean || exit 1
run_secrets_ci "$secret_hist_clean" "$tmp/secret-hist-clean.log" \
  "GUARD_BASE=$hist_clean_base"
check 'ci passes on a branch with no secret in any commit' "$?" '0'

git -C "$secret_hist_dirty" update-ref refs/remotes/origin/main "$hist_dirty_base" || exit 1
run_secrets_ci "$secret_hist_dirty" "$tmp/secret-hist-origin.log"
check_failure 'ci falls back to origin/main when GUARD_BASE is unset' "$?"
assert_contains 'ci origin/main fallback names the AWS rule' \
  "$(cat "$tmp/secret-hist-origin.log")" 'aws-access-token'
assert_contains 'ci origin/main fallback redacts the AWS key' \
  "$(cat "$tmp/secret-hist-origin.log")" 'REDACTED'
assert_not_contains 'ci origin/main fallback does not leak the AWS key' \
  "$(cat "$tmp/secret-hist-origin.log")" "$aws_key"

secret_hist_nobase=$tmp/secret-hist-nobase
init_secret_repo "$secret_hist_nobase"
run_secrets_ci "$secret_hist_nobase" "$tmp/secret-hist-nobase.log"
check_failure 'ci fails when no scan base can be determined' "$?"
assert_contains 'ci missing base error mentions GUARD_BASE' \
  "$(cat "$tmp/secret-hist-nobase.log")" 'GUARD_BASE'

run_secrets_ci "$secret_hist_nobase" "$tmp/secret-hist-badbase.log" \
  GUARD_BASE=no-such-commit
check_failure 'ci fails on an invalid GUARD_BASE' "$?"
assert_contains 'ci invalid base error mentions invalid scan base' \
  "$(cat "$tmp/secret-hist-badbase.log")" 'invalid scan base'

printf 'staged clean\n' > "$secret_hist_dirty/clean.txt"
git -C "$secret_hist_dirty" add clean.txt || exit 1
env -u RUNNER_MODE -u GUARD_BASE -u PIPELINE_BASE -u GITHUB_BASE_REF \
  PROJECT_ROOT="$secret_hist_dirty" RUNNER_MODE=pre-commit \
  bash "$steps/secrets.sh" >"$tmp/secret-hist-precommit.log" 2>&1
check 'pre-commit ignores a removed secret in history' "$?" '0'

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
  env -u RUNNER_MODE -u GUARD_BASE -u PIPELINE_BASE -u GITHUB_BASE_REF \
    PATH="$tmp/no-tool" PROJECT_ROOT="$tmp/vuln-clean" \
    "$tmp/no-tool/bash" "$steps/$step.sh" >"$tmp/$step-no-tool.log" 2>&1
  check_failure "$step fails without its tool" "$?"
  assert_contains "$step names the missing tool" \
    "$(cat "$tmp/$step-no-tool.log")" 'is not installed'
done

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
