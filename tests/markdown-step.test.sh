#!/usr/bin/env bash
# Self-tests for the Markdown lint step. The tool is stubbed so the step's
# own contract is checked without a network download or a preinstalled tool.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
step=$root/.devsecops/steps/markdown.sh
runner=$root/.devsecops/runner.sh
manifest=$root/.devsecops/tools.lock
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-markdown.XXXXXX") || exit 1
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

# Static checks: the step and its version pin must exist before any fixture.
check 'markdown step exists' "$([[ -f $step ]] && printf yes || printf no)" yes
check 'tools.lock exists' \
  "$([[ -f $manifest ]] && printf yes || printf no)" yes
check 'legacy versions manifest is removed' \
  "$([[ -f $root/versions.toml ]] && printf present || printf absent)" absent
if [[ -f $manifest ]]; then
  manifest_version=$(awk '
    /^\[tools\.rumdl\]$/ { in_section = 1; next }
    /^\[/ { in_section = 0 }
    in_section && /^version = / {
      value = $3
      gsub(/"/, "", value)
      print value
      exit
    }
  ' "$manifest")
  check 'tools.lock pins the accepted rumdl version' "$manifest_version" 0.3.10
  hash_count=$(awk '
    /^\[tools\.rumdl\.sha256\]$/ { in_section = 1; next }
    /^\[/ { in_section = 0 }
    in_section && / = "/ {
      value = $3
      gsub(/"/, "", value)
      if (length(value) == 64) count++
    }
    END { print count + 0 }
  ' "$manifest")
  check 'tools.lock has four platform hashes' "$hash_count" 4
fi

# Runner registration: derived from the real runner with stubbed steps.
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
check 'pre-commit registers markdown with the fast checks' \
  "$(steps_of pre-commit)" 'rust-format markdown astgrep ast-rules-catalog secrets'
check 'pre-push never repeats markdown' "$(steps_of pre-push)" \
  'self-tests rust-build dependencies rust-clippy rust-deny coverage guard'
check 'ci registers markdown with every step' "$(steps_of ci)" \
  'self-tests rust-build rust-format tools-lock dependencies markdown astgrep ast-rules-catalog rust-clippy rust-deny coverage secrets sbom vulnerability guard'

# The stub records arguments and reports any Markdown line over 80 columns.
bin=$tmp/bin
mkdir -p "$bin" || exit 1
cat > "$bin/rumdl" <<'EOF'
#!/usr/bin/env bash
set -u
: "${RUMDL_ARGS_FILE:?}"
printf '%s\n' "$@" > "$RUMDL_ARGS_FILE"
if [[ ${1:-} == version ]]; then
  printf 'rumdl 0.3.10\n'
  exit 0
fi
status=0
for arg in "$@"; do
  [[ -f $arg ]] || continue
  if awk 'length > 80 { found = 1 } END { exit found ? 0 : 1 }' "$arg"; then
    printf '%s:1:1: [MD013] line too long\n' "$arg"
    status=1
  fi
done
exit "$status"
EOF
chmod +x "$bin/rumdl" || exit 1

write_lock() {
  local dir=$1 version=${2:-0.3.10}
  mkdir -p "$dir/.devsecops" || exit 1
  cat > "$dir/.devsecops/tools.lock" <<EOF
version = 1

[tools.rumdl]
version = "$version"

[tools.rumdl.sha256]
x86_64-unknown-linux-gnu = "21d03418add1dee37337fab0efd956db6797454c28626978d104219b946616fd"
aarch64-unknown-linux-gnu = "6a2024ebd2841034e311e6447196a1a669ba089f1949fd3ae444305edd4b66c7"
x86_64-apple-darwin = "c454cfb398a05afd7485b6651040fbc92c1583b2a8c8f4f42b073aef7c4bc8f1"
aarch64-apple-darwin = "cc4980510625d9e676aa54608f0fdb3f50a157b7791cf4cef64994b11646bbe5"
EOF
}

prepare_fixture() {
  local dir=$1 version=${2:-0.3.10}
  mkdir -p "$dir/.devsecops/lib" "$dir/docs" || exit 1
  cp "$root/.devsecops/lib/staged.sh" "$dir/.devsecops/lib/" || exit 1
  write_lock "$dir" "$version"
}

run_step() {
  local fixture=$1 log=$2 args=$3
  : > "$args"
  RUMDL="$bin/rumdl" RUMDL_ARGS_FILE="$args" PROJECT_ROOT="$fixture" \
    bash "$step" > "$log" 2>&1
}

clean=$tmp/clean
prepare_fixture "$clean"
printf '# Clean\n\nShort line.\n' > "$clean/docs/guide.md"
args=$tmp/clean.args
run_step "$clean" "$tmp/clean.log" "$args"
check 'clean Markdown passes the step' "$?" 0
args_text=$(cat "$args")
assert_contains 'the tool runs on the Markdown file' "$args_text" \
  'docs/guide.md'
assert_contains 'config discovery is disabled' "$args_text" '--no-config'
assert_contains 'MD010 keeps markdownlint code blocks' "$args_text" \
  'MD010.code-blocks = true'
assert_contains 'MD027 keeps markdownlint list items' "$args_text" \
  'MD027.list-items = true'
assert_contains 'MD051 keeps markdownlint case sensitivity' "$args_text" \
  'MD051.ignore-case = false'

long=$tmp/long
prepare_fixture "$long"
printf '# Fixture\n\n' > "$long/docs/guide.md"
printf 'This line is deliberately longer than eighty columns so that the linter reports a violation.\n' >> "$long/docs/guide.md"
run_step "$long" "$tmp/long.log" "$tmp/long.args"
rc=$?
check_failure 'a long line fails the step' "$rc"
assert_contains 'a long line names MD013' \
  "$(cat "$tmp/long.log")" 'MD013'

suppressed=$tmp/suppressed
prepare_fixture "$suppressed"
cat > "$suppressed/docs/guide.md" <<'EOF'
# Fixture

<!-- rumdl-disable MD013 -->
Short line.
EOF
run_step "$suppressed" "$tmp/suppressed.log" "$tmp/suppressed.args"
rc=$?
check_failure 'a suppression comment fails the step' "$rc"
assert_contains 'suppression is reported' \
  "$(cat "$tmp/suppressed.log")" 'suppression comment'
assert_not_contains 'suppression stops the linter run' \
  "$(cat "$tmp/suppressed.args")" 'check'

relaxed=$tmp/relaxed
prepare_fixture "$relaxed"
printf '# Clean\n\nShort line.\n' > "$relaxed/docs/guide.md"
printf '[MD013]\nline-length = 120\n' > "$relaxed/.rumdl.toml"
run_step "$relaxed" "$tmp/relaxed.log" "$tmp/relaxed.args"
rc=$?
check_failure 'a relaxed rumdl config fails the step' "$rc"
assert_contains 'relaxed config is reported' \
  "$(cat "$tmp/relaxed.log")" 'relaxed config'

cli2=$tmp/cli2
prepare_fixture "$cli2"
printf '# Clean\n\nShort line.\n' > "$cli2/docs/guide.md"
printf '{"config": {"MD013": false}}\n' > "$cli2/.markdownlint-cli2.jsonc"
run_step "$cli2" "$tmp/cli2.log" "$tmp/cli2.args"
rc=$?
check_failure 'a relaxed markdownlint config fails the step' "$rc"
assert_contains 'relaxed config names the file' \
  "$(cat "$tmp/cli2.log")" '.markdownlint-cli2.jsonc'

mismatch=$tmp/mismatch
prepare_fixture "$mismatch" 0.3.9
printf '# Clean\n\nShort line.\n' > "$mismatch/docs/guide.md"
run_step "$mismatch" "$tmp/mismatch.log" "$tmp/mismatch.args"
rc=$?
check_failure 'a tool version mismatch fails the step' "$rc"
assert_contains 'the mismatch is reported' \
  "$(cat "$tmp/mismatch.log")" 'does not match tools.lock'

missing=$tmp/missing
mkdir -p "$missing/.devsecops/lib" "$missing/docs" || exit 1
cp "$root/.devsecops/lib/staged.sh" "$missing/.devsecops/lib/" || exit 1
printf '# Clean\n' > "$missing/docs/guide.md"
run_step "$missing" "$tmp/missing.log" "$tmp/missing.args"
rc=$?
check_failure 'a missing tools.lock fails the step' "$rc"
assert_contains 'the missing manifest is reported' \
  "$(cat "$tmp/missing.log")" 'missing tools.lock'

# The repository itself must satisfy MD013.
long_lines=''
while IFS= read -r file; do
  found=$(awk 'length > 80 { print FNR; exit }' "$file")
  [[ -n $found ]] && long_lines+="$file:$found "
done < <(
  find "$root" \( -name .git -o -name target -o -name node_modules \) -prune \
    -o -type f \( -name '*.md' -o -name '*.markdown' \) -print
)
check 'repository Markdown has no line over 80 columns' "$long_lines" ''

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
