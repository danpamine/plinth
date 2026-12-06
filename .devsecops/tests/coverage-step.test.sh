#!/usr/bin/env bash
# Self-tests for the coverage step: a 100% line gate and no exclusion
# annotations. Each fixture is a small crate run through the real step.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/coverage.sh
toolchain=$root/rust-toolchain.toml
[[ -f $toolchain ]] || {
  printf 'coverage: missing %s\n' "$toolchain" >&2
  exit 1
}
channel=$(awk -F '"' '/^channel = / { print $2; exit }' "$toolchain")
[[ -n $channel ]] || {
  printf 'coverage: no channel in %s\n' "$toolchain" >&2
  exit 1
}
# Fixtures live outside the repo, so rust-toolchain.toml is not discovered.
# Pin every cargo/rustup call in this test to the repository's channel.
export RUSTUP_TOOLCHAIN=$channel
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-coverage.XXXXXX") || exit 1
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
  local dir=$1 variant=$2
  mkdir -p "$dir/src" || exit 1
  cat > "$dir/Cargo.toml" <<'EOF'
[package]
name = "coverage_fixture"
version = "0.1.0"
edition = "2024"
license = "MIT"
EOF
  case $variant in
    covered)
      cat > "$dir/src/lib.rs" <<'RS'
pub fn answer() -> u8 {
    42
}

#[cfg(test)]
mod tests {
    #[test]
    fn answer_is_42() {
        assert_eq!(super::answer(), 42);
    }
}
RS
      ;;
    uncovered)
      cat > "$dir/src/lib.rs" <<'RS'
pub fn answer() -> u8 {
    42
}
RS
      ;;
    annotation)
      cat > "$dir/src/lib.rs" <<'RS'
#[coverage(off)]
pub fn answer() -> u8 {
    42
}

#[cfg(test)]
mod tests {
    #[test]
    fn answer_is_42() {
        assert_eq!(super::answer(), 42);
    }
}
RS
      ;;
    *)
      printf 'unknown fixture variant: %s\n' "$variant" >&2
      exit 1
      ;;
  esac
  (cd "$dir" && cargo generate-lockfile) >/dev/null 2>&1 || exit 1
}

run_step() {
  local fixture=$1 log=$2
  PROJECT_ROOT="$fixture" bash "$step" >"$log" 2>&1
}

covered=$tmp/covered
make_fixture "$covered" covered
run_step "$covered" "$tmp/covered.log"
rc=$?
check 'fully covered fixture passes' "$rc" '0'
assert_contains 'covered fixture reports 100%' \
  "$(cat "$tmp/covered.log")" '100.00%'

uncovered=$tmp/uncovered
make_fixture "$uncovered" uncovered
run_step "$uncovered" "$tmp/uncovered.log"
rc=$?
check_failure 'uncovered line fails the step' "$rc"
assert_contains 'uncovered fixture reports zero line coverage' \
  "$(cat "$tmp/uncovered.log")" '0.00%'

annotation=$tmp/annotation
make_fixture "$annotation" annotation
run_step "$annotation" "$tmp/annotation.log"
rc=$?
check_failure 'exclusion annotation fails the step' "$rc"
assert_contains 'annotation is named in the failure' \
  "$(cat "$tmp/annotation.log")" 'coverage exclusion annotations are not allowed'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
