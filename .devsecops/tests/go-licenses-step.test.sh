#!/usr/bin/env bash
# Self-tests for the Go license check step (go-licenses.sh). All fixtures
# run offline with local replace directives or stub go binaries.
set -u -o pipefail
LC_ALL=C
export LC_ALL
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GOFLAGS

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/go-licenses.sh
rules=$root/config/go-licence-detector.json
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-go-licenses.XXXXXX") || exit 1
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

write_unlicense() {
  cat > "$1" <<'EOF'
This is free and unencumbered software released into the public domain.

Anyone is free to copy, modify, publish, use, compile, sell, or
distribute this software, either in source code form or as a compiled
binary, for any purpose, commercial or non-commercial, and by any
means.

In jurisdictions that recognize copyright laws, the author or authors
of this software dedicate any and all copyright interest in the
software to the public domain. We make this dedication for the benefit
of the public at large and to the detriment of our heirs and
successors. We intend this dedication to be an overt act of
relinquishment in perpetuity of all present and future rights to this
software under copyright law.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS BE LIABLE FOR ANY CLAIM, DAMAGES OR
OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
OTHER DEALINGS IN THE SOFTWARE.

For more information, please refer to <https://unlicense.org>
EOF
}

copy_rules() {
  mkdir -p "$1/config" || exit 1
  cp "$rules" "$1/config/go-licence-detector.json" || exit 1
}

run_step() {
  local fixture=$1 extra_path=${2:-}
  if [[ -n $extra_path ]]; then
    output=$(PROJECT_ROOT="$fixture" GOPROXY=off PATH="$extra_path:$PATH" \
      bash "$step" 2>&1)
  else
    output=$(PROJECT_ROOT="$fixture" GOPROXY=off bash "$step" 2>&1)
  fi
  status=$?
}

clean=$tmp/clean
mkdir -p "$clean" || exit 1
copy_rules "$clean"
printf 'module example.test/clean\n\ngo 1.21\n' > "$clean/go.mod"
printf 'package main\n\nfunc main() {}\n' > "$clean/main.go"
run_step "$clean"
check 'passes on a clean module' "$status" '0'

allowed=$tmp/allowed
mkdir -p "$allowed/dep" || exit 1
copy_rules "$allowed"
cp "$root/LICENSE" "$allowed/dep/LICENSE" || exit 1
printf 'module example.test/dep\n\ngo 1.21\n' > "$allowed/dep/go.mod"
printf 'package dep\n\nfunc Value() int { return 1 }\n' > "$allowed/dep/dep.go"
cat > "$allowed/go.mod" <<'EOF'
module example.test/allowed

go 1.21

require example.test/dep v0.0.0

replace example.test/dep => ./dep
EOF
printf 'package main\n\nimport "example.test/dep"\n\nfunc main() { _ = dep.Value() }\n' \
  > "$allowed/main.go"
run_step "$allowed"
check 'passes on an allowed license' "$status" '0'

forbidden=$tmp/forbidden
mkdir -p "$forbidden/bad" || exit 1
copy_rules "$forbidden"
write_unlicense "$forbidden/bad/LICENSE"
printf 'module example.test/bad\n\ngo 1.21\n' > "$forbidden/bad/go.mod"
printf 'package bad\n\nfunc Value() int { return 1 }\n' > "$forbidden/bad/bad.go"
cat > "$forbidden/go.mod" <<'EOF'
module example.test/forbidden

go 1.21

require example.test/bad v0.0.0

replace example.test/bad => ./bad
EOF
printf 'package main\n\nimport "example.test/bad"\n\nfunc main() { _ = bad.Value() }\n' \
  > "$forbidden/main.go"
run_step "$forbidden"
check_failure 'fails on a forbidden direct license' "$status"
assert_contains 'names the forbidden direct module' "$output" 'example.test/bad'
assert_contains 'names the forbidden direct license' "$output" 'Unlicense'

indirect=$tmp/indirect
mkdir -p "$indirect/mid" "$indirect/bad" || exit 1
copy_rules "$indirect"
cp "$root/LICENSE" "$indirect/mid/LICENSE" || exit 1
printf 'module example.test/mid\n\ngo 1.21\n\nrequire example.test/bad v0.0.0\n' \
  > "$indirect/mid/go.mod"
printf 'package mid\n\nimport "example.test/bad"\n\nfunc Value() int { return bad.Value() }\n' \
  > "$indirect/mid/mid.go"
write_unlicense "$indirect/bad/LICENSE"
printf 'module example.test/bad\n\ngo 1.21\n' > "$indirect/bad/go.mod"
printf 'package bad\n\nfunc Value() int { return 1 }\n' > "$indirect/bad/bad.go"
cat > "$indirect/go.mod" <<'EOF'
module example.test/indirect

go 1.21

require (
	example.test/bad v0.0.0 // indirect
	example.test/mid v0.0.0
)

replace (
	example.test/bad => ./bad
	example.test/mid => ./mid
)
EOF
printf 'package main\n\nimport "example.test/mid"\n\nfunc main() { _ = mid.Value() }\n' \
  > "$indirect/main.go"
run_step "$indirect"
check_failure 'fails on a forbidden indirect license' "$status"
assert_contains 'names the forbidden indirect module' "$output" 'example.test/bad'
assert_contains 'names the forbidden indirect license' "$output" 'Unlicense'

missing_dir=$tmp/missing-dir
stub_missing=$tmp/stub-missing
mkdir -p "$missing_dir" "$stub_missing" || exit 1
copy_rules "$missing_dir"
printf 'module example.test/missing-dir\n\ngo 1.21\n' > "$missing_dir/go.mod"
cat > "$stub_missing/go" <<'EOF'
#!/usr/bin/env bash
set -u -o pipefail
case "${1:-} ${2:-} ${3:-}" in
  'mod download all') exit 0 ;;
  'list -m -json')
    printf '{"Path":"example.test/main","Main":true,"Dir":"/tmp/main"}\n'
    printf '{"Path":"example.test/ghost","Version":"v1.0.0"}\n'
    exit 0
    ;;
  'list -m -f')
    printf 'example.test/ghost\t\n'
    exit 0
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$stub_missing/go"
run_step "$missing_dir" "$stub_missing"
check_failure 'fails when a non-main module has no directory' "$status"
assert_contains 'names the module without a directory' "$output" 'example.test/ghost'

stub_download_fail=$tmp/stub-download-fail
mkdir -p "$stub_download_fail" || exit 1
cat > "$stub_download_fail/go" <<'EOF'
#!/usr/bin/env bash
set -u -o pipefail
if [[ ${1:-} == mod && ${2:-} == download ]]; then
  printf 'download failed\n' >&2
  exit 1
fi
exit 0
EOF
chmod +x "$stub_download_fail/go"
run_step "$clean" "$stub_download_fail"
check_failure 'fails when go mod download all fails' "$status"
assert_contains 'reports download failure' "$output" 'download failed'

stub_list_fail=$tmp/stub-list-fail
mkdir -p "$stub_list_fail" || exit 1
cat > "$stub_list_fail/go" <<'EOF'
#!/usr/bin/env bash
set -u -o pipefail
case "${1:-} ${2:-}" in
  'mod download') exit 0 ;;
  'list -m')
    printf 'list failed\n' >&2
    exit 1
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$stub_list_fail/go"
run_step "$clean" "$stub_list_fail"
check_failure 'fails when go list fails' "$status"
assert_contains 'reports go list failure' "$output" 'list failed'

stub_empty=$tmp/stub-empty
mkdir -p "$stub_empty" || exit 1
cat > "$stub_empty/go" <<'EOF'
#!/usr/bin/env bash
set -u -o pipefail
case "${1:-} ${2:-}" in
  'mod download') exit 0 ;;
  'list -m') exit 0 ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$stub_empty/go"
run_step "$clean" "$stub_empty"
check_failure 'fails when go list returns no module' "$status"
assert_contains 'reports empty module list' "$output" 'no module'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
