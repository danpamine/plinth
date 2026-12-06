#!/usr/bin/env bash
# Self-tests for the Rust pipeline steps: build, format, clippy and deny.
# Every step runs against a fixture workspace that passes and one that
# fails. The clippy step also rejects lint suppression.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
steps=$root/.devsecops/steps
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-rust-steps.XXXXXX") || exit 1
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

hash_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  else
    sha256sum "$1" | awk '{ print $1 }'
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

make_workspace() {
  local dir=$1 variant=$2
  mkdir -p "$dir/crate/src" || exit 1
  if [[ $variant == deny-fail ]]; then
    cat > "$dir/Cargo.toml" <<'EOF'
[workspace]
members = ["crate", "forbidden"]
resolver = "2"
EOF
    cat > "$dir/deny.toml" <<'EOF'
[advisories]
ignore = []

[bans]
deny = [{ crate = "forbidden" }]

[sources]
unknown-registry = "deny"
unknown-git = "deny"

[licenses]
allow = ["MIT", "Apache-2.0"]
EOF
    mkdir -p "$dir/forbidden/src" || exit 1
    cat > "$dir/forbidden/Cargo.toml" <<'EOF'
[package]
name = "forbidden"
version = "0.1.0"
edition = "2024"
license = "MIT"
EOF
    printf 'pub fn value() -> u8 { 1 }\n' > "$dir/forbidden/src/lib.rs"
    cat > "$dir/crate/Cargo.toml" <<'EOF'
[package]
name = "fixture"
version = "0.1.0"
edition = "2024"
license = "MIT"
EOF
    cat >> "$dir/crate/Cargo.toml" <<'EOF'

[dependencies]
forbidden = { path = "../forbidden", version = "0.1.0" }
EOF
    printf 'fn main() {}\n' > "$dir/crate/src/main.rs"
    return 0
  fi
  cat > "$dir/Cargo.toml" <<'EOF'
[workspace]
members = ["crate"]
resolver = "2"
EOF
  cp "$root/deny.toml" "$dir/deny.toml" || exit 1
  cat > "$dir/crate/Cargo.toml" <<'EOF'
[package]
name = "fixture"
version = "0.1.0"
edition = "2024"
license = "MIT"
EOF
  case $variant in
    pass)
      printf 'fn main() {}\n' > "$dir/crate/src/main.rs"
      ;;
    build-fail)
      printf 'fn main() { this is not rust }\n' > "$dir/crate/src/main.rs"
      ;;
    format-fail)
      printf 'fn main(){println!("hello");}\n' > "$dir/crate/src/main.rs"
      ;;
    clippy-fail)
      cat > "$dir/crate/src/main.rs" <<'RS'
fn main() {
    let values = vec![1, 2, 3];
    if values.len() > 0 {
        println!("non-empty");
    }
}
RS
      ;;
    suppression-fail)
      cat > "$dir/crate/src/main.rs" <<'RS'
#[allow(dead_code)]
fn unused() {}

fn main() {}
RS
      ;;
    *)
      printf 'unknown fixture variant: %s\n' "$variant" >&2
      exit 1
      ;;
  esac
}

run_step() {
  local step=$1 fixture=$2 log=$3
  PROJECT_ROOT="$fixture" bash "$steps/$step.sh" >"$log" 2>&1
}

pass=$tmp/pass
make_workspace "$pass" pass

build_fail=$tmp/build-fail
make_workspace "$build_fail" build-fail
run_step rust-build "$pass" "$tmp/build-pass.log"
check 'build passes on a clean fixture' "$?" '0'
run_step rust-build "$build_fail" "$tmp/build-fail.log"
rc=$?
check_failure 'build fails on a broken crate' "$rc"
assert_contains 'build reports the compiler error' \
  "$(cat "$tmp/build-fail.log")" 'error'

format_fail=$tmp/format-fail
make_workspace "$format_fail" format-fail
run_step rust-format "$pass" "$tmp/format-pass.log"
check 'format passes on a formatted fixture' "$?" '0'
run_step rust-format "$format_fail" "$tmp/format-fail.log"
rc=$?
check_failure 'format fails on an unformatted crate' "$rc"
assert_contains 'format reports the diff' \
  "$(cat "$tmp/format-fail.log")" 'Diff in'

clippy_fail=$tmp/clippy-fail
make_workspace "$clippy_fail" clippy-fail
run_step rust-clippy "$pass" "$tmp/clippy-pass.log"
check 'clippy passes on a clean fixture' "$?" '0'
run_step rust-clippy "$clippy_fail" "$tmp/clippy-fail.log"
rc=$?
check_failure 'clippy fails on a warning' "$rc"
assert_contains 'clippy reports the warning' \
  "$(cat "$tmp/clippy-fail.log")" 'len_zero'

suppression_fail=$tmp/suppression-fail
make_workspace "$suppression_fail" suppression-fail
run_step rust-clippy "$suppression_fail" "$tmp/suppression.log"
rc=$?
check_failure 'clippy fails on lint suppression' "$rc"
assert_contains 'clippy names the suppression' \
  "$(cat "$tmp/suppression.log")" 'lint suppression is not allowed'

deny_fail=$tmp/deny-fail
make_workspace "$deny_fail" deny-fail
run_step rust-deny "$pass" "$tmp/deny-pass.log"
check 'deny passes on a clean fixture' "$?" '0'
run_step rust-deny "$deny_fail" "$tmp/deny-fail.log"
rc=$?
check_failure 'deny fails on a banned dependency' "$rc"
assert_contains 'deny names the banned crate' \
  "$(cat "$tmp/deny-fail.log")" 'forbidden'

# The runner must register all four steps on ci. The self-tests step is
# pointed at a fixture tree so this test never runs the whole suite.
shell_root=$tmp/shell-root
mkdir -p "$shell_root/hooks/tests" || exit 1
printf '#!/usr/bin/env bash\nexit 0\n' > "$shell_root/hooks/tests/mode.test.sh"

# The real ci runner verifies every locked tool and the Markdown tool version.
# Give it stub binaries and a matching lock so this test stays offline.
fake_bin=$tmp/fake-bin
mkdir -p "$fake_bin" || exit 1
tools=(rumdl ast-grep gitleaks trivy cargo-deny cargo-llvm-cov cargo-cyclonedx)
versions=(0.3.10 0.51.3 8.30.1 0.76.2 0.22.2 0.9.2 0.5.10)
platforms=(x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu \
  x86_64-apple-darwin aarch64-apple-darwin)
digests=()
for i in "${!tools[@]}"; do
  binary=$fake_bin/${tools[$i]}
  if [[ ${tools[$i]} == rumdl ]]; then
    printf '#!/usr/bin/env bash\nprintf "rumdl 0.3.10\\n"\n' > "$binary"
  else
    printf '#!/usr/bin/env bash\nexit 0\n' > "$binary"
  fi
  chmod +x "$binary" || exit 1
  digests[$i]=$(hash_of "$binary")
done
fake_lock=$tmp/tools.lock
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
      printf '%s = "%s"\n' "$platform" "${digests[$i]}"
    done
  done
} > "$fake_lock"

output=$(
  cd "$root" || exit 1
  RUNNER_COLOR=never SELF_TESTS_ROOT="$shell_root" \
    TOOLS_LOCK="$fake_lock" TOOLS_BIN="$fake_bin" \
    RUMDL="$fake_bin/rumdl" \
    "$root/.devsecops/runner.sh" ci 2>&1
)
rc=$?
check 'ci runner exits 0' "$rc" '0'
for label in 'Shell self-tests' 'Rust build' 'Rust format' 'Rust clippy' \
  'Rust deny'; do
  assert_contains "ci registers $label" "$output" "$label"
done

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
