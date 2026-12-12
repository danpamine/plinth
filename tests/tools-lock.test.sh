#!/usr/bin/env bash
# Self-tests for tools.lock and its binary verifier.
# Fixture binaries are ordinary files; no network or owner key is needed.
set -u -o pipefail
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

tools=(rumdl ast-grep gitleaks trivy cargo-deny \
  cargo-llvm-cov cargo-cyclonedx)
versions=(0.3.10 0.51.3 8.30.1 0.76.2 0.22.2 0.9.2 0.5.10)
platforms=(x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu \
  x86_64-apple-darwin aarch64-apple-darwin)

hash_count() {
  awk -v section="[$1]" '
    $0 == section { inside = 1; next }
    /^\[/ { inside = 0 }
    inside && / = "/ {
      value = $3
      gsub(/"/, "", value)
      if (length(value) == 64) count++
    }
    END { print count + 0 }
  ' "$2"
}

check 'tools.lock exists' "$([[ -f $lock ]] && printf yes || printf no)" yes
check 'tools-lock step exists' \
  "$([[ -f $step ]] && printf yes || printf no)" yes
if [[ -f $lock ]]; then
  for i in "${!tools[@]}"; do
    name=${tools[$i]}
    check "tools.lock pins $name" \
      "$(lock_value "tools.$name" version "$lock")" "${versions[$i]}"
    expected=4
    [[ $name == cargo-deny ]] && expected=3
    check "tools.lock has $expected hashes for $name" \
      "$(hash_count "tools.$name.sha256" "$lock")" "$expected"
    check "tools.lock has $expected archive hashes for $name" \
      "$(hash_count "tools.$name.archive" "$lock")" "$expected"
    case $(lock_value "tools.$name" source "$lock") in
      checksum-file | release-digest) source_ok=yes ;;
      *) source_ok=no ;;
    esac
    check "tools.lock records the source of $name" "$source_ok" yes
  done
  for name in ast-grep cargo-llvm-cov; do
    check "$name archive hash comes from the release digest" \
      "$(lock_value "tools.$name" source "$lock")" release-digest
  done
  check 'tools.lock no longer relies on the first download' \
    "$(grep -c 'first download' "$lock")" 0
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
mode_has() {
  case " $(steps_of "$1") " in
    *" $2 "*) printf yes ;;
    *) printf no ;;
  esac
}
# step_index MODE STEP: the 1-based position of STEP in MODE, empty if absent.
step_index() {
  steps_of "$1" | tr ' ' '\n' | grep -nx -- "$2" | cut -d: -f1
}
check 'tools-lock does not run in pre-commit' \
  "$(mode_has pre-commit tools-lock)" no
check 'tools-lock does not run in pre-push' \
  "$(mode_has pre-push tools-lock)" no
check 'tools-lock runs in ci' "$(mode_has ci tools-lock)" yes
lock_at=$(step_index ci tools-lock)
markdown_at=$(step_index ci markdown)
order=no
if [[ -n $lock_at && -n $markdown_at ]] && ((lock_at < markdown_at)); then
  order=yes
fi
check 'tools-lock runs before markdown in ci' "$order" yes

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

# All-tool mode: one fixture binary per locked tool, one shared hash.
all_bin=$tmp/all-tools-bin
mkdir -p "$all_bin" || exit 1
printf 'a locked tool binary\n' > "$tmp/all-binary"
all_digest=$(hash_of "$tmp/all-binary")
for tool in "${tools[@]}"; do
  cp "$tmp/all-binary" "$all_bin/$tool" || exit 1
done
all_lock=$tmp/all-tools.lock
{
  printf 'version = 1\n'
  for i in "${!tools[@]}"; do
    name=${tools[$i]}
    printf '\n[tools.%s]\nversion = "%s"\n' "$name" "${versions[$i]}"
    printf '\n[tools.%s.sha256]\n' "$name"
    for platform in "${platforms[@]}"; do
      if [[ $name == cargo-deny && $platform == x86_64-apple-darwin ]]; then
        continue
      fi
      printf '%s = "%s"\n' "$platform" "$all_digest"
    done
  done
} > "$all_lock"

run_all() {
  local log=$1 platform=${2:-x86_64-unknown-linux-gnu}
  TOOLS_BIN="$all_bin" PROJECT_ROOT="$fixture" bash "$step" \
    --lock "$all_lock" --platform "$platform" > "$log" 2>&1
}

run_all "$tmp/all-good.log"
rc=$?
check 'every locked tool verifies' "$rc" 0
for i in "${!tools[@]}"; do
  assert_contains "${tools[$i]} is verified" \
    "$(cat "$tmp/all-good.log")" \
    "${tools[$i]} ${versions[$i]} verified"
done

printf 'tampered\n' >> "$all_bin/trivy"
run_all "$tmp/all-tampered.log"
rc=$?
check_failure 'a tampered locked tool fails the run' "$rc"
assert_contains 'the tampered tool is named' \
  "$(cat "$tmp/all-tampered.log")" 'sha256 mismatch for trivy'

cp "$tmp/all-binary" "$all_bin/trivy" || exit 1
run_all "$tmp/all-intel-mac.log" x86_64-apple-darwin
rc=$?
check_failure 'a missing platform hash fails the run' "$rc"
assert_contains 'the missing tool hash is named' \
  "$(cat "$tmp/all-intel-mac.log")" 'no sha256 for cargo-deny'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
