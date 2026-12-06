#!/usr/bin/env bash
# Self-tests for the dependencies step. Each case builds a small fixture
# project, changes one thing and checks that the step passes or fails.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/dependencies.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-dependencies-step.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

failures=0
total=0

ok() {
  total=$((total + 1))
  printf '[ OK ] %s\n' "$1"
}

bad() {
  total=$((total + 1))
  failures=$((failures + 1))
  printf '[FAIL] %s\n' "$1"
}

expect_pass() {
  local name=$1 fixture=$2
  if PROJECT_ROOT=$fixture bash "$step" >"$tmp/out.log" 2>&1; then
    ok "$name"
  else
    bad "$name: expected a pass"
    sed 's/^/    /' "$tmp/out.log" >&2
  fi
}

expect_fail() {
  local name=$1 fixture=$2 needle=$3
  if PROJECT_ROOT=$fixture bash "$step" >"$tmp/out.log" 2>&1; then
    bad "$name: expected a failure"
  elif grep -Fq -- "$needle" "$tmp/out.log"; then
    ok "$name"
  else
    bad "$name: output does not name '$needle'"
    sed 's/^/    /' "$tmp/out.log" >&2
  fi
}

# new_fixture DIR: a project with one crate dependency, one workspace path
# dependency, one tool, and a registry that lists the crate and the tool.
new_fixture() {
  local dir=$1
  mkdir -p "$dir/crates/a" "$dir/crates/b" "$dir/docs" "$dir/.devsecops" ||
    exit 1
  cat >"$dir/Cargo.toml" <<'EOF'
[workspace]
members = ["crates/a", "crates/b"]
EOF
  cat >"$dir/crates/a/Cargo.toml" <<'EOF'
[package]
name = "a"

[dependencies]
serde = { version = "1", features = ["derive"] }
b = { path = "../b", version = "0.1.0" }
EOF
  cat >"$dir/crates/b/Cargo.toml" <<'EOF'
[package]
name = "b"
EOF
  cat >"$dir/.devsecops/tools.lock" <<'EOF'
version = 1

[tools.alpha]
version = "1.0.0"

[tools.alpha.archive]
x86_64-unknown-linux-gnu = "00"

[tools.alpha.sha256]
x86_64-unknown-linux-gnu = "00"
EOF
  write_registry "$dir" serde alpha
}

# write_registry DIR CRATES TOOLS: the crate list and the tool list are
# separate arguments, each a space-separated list of names.
write_registry() {
  local dir=$1 crates=$2 tools=$3 name
  {
    printf '# Dependencies\n\n## Rust crates\n\n'
    for name in $crates; do
      printf '### %s\n\n- **Reason**: fixture.\n\n' "$name"
    done
    printf '## Tools\n\n'
    for name in $tools; do
      printf '### %s\n\n- **Reason**: fixture.\n\n' "$name"
    done
  } >"$dir/docs/DEPENDENCIES.md"
}

clean=$tmp/clean
new_fixture "$clean"
expect_pass 'a complete registry passes' "$clean"

missing_crate=$tmp/missing-crate
new_fixture "$missing_crate"
cat >>"$missing_crate/crates/a/Cargo.toml" <<'EOF'
regex = "1"
EOF
expect_fail 'a crate with no entry fails and is named' \
  "$missing_crate" "crate 'regex'"

missing_dev=$tmp/missing-dev
new_fixture "$missing_dev"
cat >>"$missing_dev/crates/a/Cargo.toml" <<'EOF'

[dev-dependencies]
proptest = "1"
EOF
expect_fail 'a dev dependency with no entry fails' \
  "$missing_dev" "crate 'proptest'"

missing_table=$tmp/missing-table
new_fixture "$missing_table"
cat >>"$missing_table/crates/a/Cargo.toml" <<'EOF'

[build-dependencies.cc]
version = "1"
EOF
expect_fail 'a table-form build dependency with no entry fails' \
  "$missing_table" "crate 'cc'"

table_path=$tmp/table-path
new_fixture "$table_path"
cat >>"$table_path/crates/a/Cargo.toml" <<'EOF'

[dependencies.b2]
path = "../b"
EOF
expect_pass 'a table-form path dependency needs no entry' "$table_path"

name_normpath=$tmp/name-normpath
new_fixture "$name_normpath"
cat >>"$name_normpath/crates/a/Cargo.toml" <<'EOF'
normpath = "1"
EOF
expect_fail 'a crate named normpath with no entry fails' \
  "$name_normpath" "crate 'normpath'"

name_relative=$tmp/name-relative-path
new_fixture "$name_relative"
cat >>"$name_relative/crates/a/Cargo.toml" <<'EOF'
relative-path = "1"
EOF
expect_fail 'a crate named relative-path with no entry fails' \
  "$name_relative" "crate 'relative-path'"

dotted_path=$tmp/dotted-path
new_fixture "$dotted_path"
cat >>"$dotted_path/crates/a/Cargo.toml" <<'EOF'
other.path = "../b"
EOF
expect_pass 'a dotted path key needs no entry' "$dotted_path"

missing_ws=$tmp/missing-workspace
new_fixture "$missing_ws"
cat >>"$missing_ws/Cargo.toml" <<'EOF'

[workspace.dependencies]
toml = "1"
EOF
expect_fail 'a workspace dependency with no entry fails' \
  "$missing_ws" "crate 'toml'"

missing_target=$tmp/missing-target
new_fixture "$missing_target"
cat >>"$missing_target/crates/a/Cargo.toml" <<'EOF'

[target.'cfg(unix)'.dependencies]
libc = "0.2"
EOF
expect_fail 'a target dependency with no entry fails' \
  "$missing_target" "crate 'libc'"

missing_tool=$tmp/missing-tool
new_fixture "$missing_tool"
cat >>"$missing_tool/.devsecops/tools.lock" <<'EOF'

[tools.beta]
version = "2.0.0"

[tools.beta.archive]
x86_64-unknown-linux-gnu = "00"

[tools.beta.sha256]
x86_64-unknown-linux-gnu = "00"
EOF
expect_fail 'a tool with no entry fails and is named' \
  "$missing_tool" "tool 'beta'"

stale_crate=$tmp/stale-crate
new_fixture "$stale_crate"
write_registry "$stale_crate" 'serde gone' alpha
expect_fail 'an entry for a removed crate fails' \
  "$stale_crate" "entry 'gone' under '## Rust crates'"

stale_tool=$tmp/stale-tool
new_fixture "$stale_tool"
write_registry "$stale_tool" serde 'alpha gone'
expect_fail 'an entry for a removed tool fails' \
  "$stale_tool" "entry 'gone' under '## Tools'"

wrong_section=$tmp/wrong-section
new_fixture "$wrong_section"
write_registry "$wrong_section" 'serde alpha' ''
expect_fail 'a tool listed under the crates section fails' \
  "$wrong_section" "tool 'alpha'"

no_registry=$tmp/no-registry
new_fixture "$no_registry"
rm "$no_registry/docs/DEPENDENCIES.md"
expect_fail 'a missing registry fails' "$no_registry" 'missing docs/DEPENDENCIES.md'

no_lock=$tmp/no-lock
new_fixture "$no_lock"
rm "$no_lock/.devsecops/tools.lock"
expect_fail 'a missing tools.lock fails' "$no_lock" 'missing .devsecops/tools.lock'

expect_pass 'the plinth registry matches the repository' "$root"

runner=$(tr '\n' ' ' <"$root/.devsecops/runner.sh")
total=$((total + 1))
if grep -Eq "register_step 'pre-push ci' dependencies .*steps/dependencies.sh" \
  <<<"$runner"; then
  ok 'the runner registers the step in pre-push and ci'
else
  bad 'the runner does not register the step in pre-push and ci'
fi

printf '%d checks, %d failed\n' "$total" "$failures"
((failures == 0))
