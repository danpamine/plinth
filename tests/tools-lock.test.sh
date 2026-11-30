#!/usr/bin/env bash
# Self-tests for tools.lock and its binary verifier.
# Fixture binaries are ordinary files; no network or owner key is needed.
set -u
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
lock=$root/.devsecops/tools.lock
step=$root/.devsecops/steps/tools-lock.sh
runner=$root/.devsecops/runner.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-tools-lock.XXXXXX") || exit 1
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

hash_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  else
    sha256sum "$1" | awk '{ print $1 }'
  fi
}

lock_value() {
  local section=$1 key=$2 file=$3
  awk -v section="[$section]" -v key="$key" '
    $0 == section { inside = 1; next }
    /^\[/ { inside = 0 }
    inside && $1 == key {
      value = $3
      gsub(/"/, "", value)
      print value
      exit
    }
  ' "$file"
}

check 'tools.lock exists' "$([[ -f $lock ]] && printf yes || printf no)" yes
check 'bootstrap script exists' \
  "$([[ -f $step ]] && printf yes || printf no)" yes
if [[ -f $lock ]]; then
  check 'tools.lock pins the rumdl version' \
    "$(lock_value tools.rumdl version "$lock")" '0.3.10'
  for platform in \
    x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu \
    x86_64-apple-darwin aarch64-apple-darwin; do
    digest=$(lock_value tools.rumdl.sha256 "$platform" "$lock")
    check "tools.lock has a sha256 for $platform" \
      "$( [[ $digest =~ ^[0-9a-f]{64}$ ]] && printf yes || printf no)" yes
  done
fi

runner_root=$tmp/runner-root
mkdir -p "$runner_root/.devsecops/steps" || exit 1
cp "$runner" "$root/.devsecops/engine.sh" "$root/.devsecops/logging.sh" \
  "$runner_root/.devsecops/" || exit 1
for file in "$root"/.devsecops/steps/*.sh; do
  printf '#!/usr/bin/env bash\nexit 0\n' \
    > "$runner_root/.devsecops/steps/${file##*/}" || exit 1
done
steps_of() {
  RUNNER_COLOR=never "$runner_root/.devsecops/runner.sh" "$1" 2>&1 |
    awk '/^ [a-z]/ { print $1 }' | tr '\n' ' ' | sed 's/ $//'
}
check 'pre-commit does not verify tools.lock' "$(steps_of pre-commit)" \
  'rust-format markdown astgrep secrets'
check 'pre-push does not verify tools.lock' "$(steps_of pre-push)" \
  'self-tests rust-build rust-clippy rust-deny coverage guard'
check 'ci verifies tools.lock before the Markdown step' "$(steps_of ci)" \
  'self-tests rust-build rust-format tools-lock markdown astgrep rust-clippy rust-deny coverage secrets sbom vulnerability guard'

fixture=$tmp/fixture
mkdir -p "$fixture" || exit 1
printf 'a tool binary\n' > "$fixture/rumdl"
digest=$(hash_of "$fixture/rumdl")
fixture_lock=$fixture/tools.lock
cat > "$fixture_lock" <<EOF
version = 1

[tools.rumdl]
version = "0.3.10"

[tools.rumdl.sha256]
x86_64-unknown-linux-gnu = "$digest"
aarch64-unknown-linux-gnu = "$digest"
x86_64-apple-darwin = "$digest"
aarch64-apple-darwin = "$digest"
EOF

run_bootstrap() {
  local log=$1
  shift
  PROJECT_ROOT="$fixture" bash "$step" "$@" > "$log" 2>&1
}

run_bootstrap "$tmp/good.log" \
  --lock "$fixture_lock" --platform x86_64-unknown-linux-gnu \
  --tool rumdl --binary "$fixture/rumdl"
check 'a matching binary passes bootstrap' "$?" 0
assert_contains 'bootstrap names the verified tool' \
  "$(cat "$tmp/good.log")" 'rumdl 0.3.10 verified'

printf 'tampered\n' >> "$fixture/rumdl"
run_bootstrap "$tmp/tampered.log" \
  --lock "$fixture_lock" --platform x86_64-unknown-linux-gnu \
  --tool rumdl --binary "$fixture/rumdl"
rc=$?
check_failure 'a tampered binary fails bootstrap' "$rc"
assert_contains 'bootstrap reports the hash mismatch' \
  "$(cat "$tmp/tampered.log")" 'sha256 mismatch'

run_bootstrap "$tmp/unknown.log" \
  --lock "$fixture_lock" --platform riscv64-unknown-linux-gnu \
  --tool rumdl --binary "$fixture/rumdl"
rc=$?
check_failure 'an unsupported platform fails bootstrap' "$rc"
assert_contains 'bootstrap names the missing platform hash' \
  "$(cat "$tmp/unknown.log")" 'no sha256 for rumdl'

missing_lock=$tmp/missing-lock
mkdir -p "$missing_lock" || exit 1
printf 'a tool binary\n' > "$missing_lock/rumdl"
run_bootstrap "$tmp/missing-lock.log" \
  --lock "$missing_lock/absent.lock" --platform x86_64-unknown-linux-gnu \
  --tool rumdl --binary "$missing_lock/rumdl"
rc=$?
check_failure 'a missing lock file fails bootstrap' "$rc"
assert_contains 'missing lock file is reported' \
  "$(cat "$tmp/missing-lock.log")" 'missing tools.lock'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
