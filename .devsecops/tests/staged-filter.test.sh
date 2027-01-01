#!/usr/bin/env bash
# Self-tests for the staged-file filter of pre-commit: the helper, the Go
# format step and the secret step. gofmt and gitleaks are stubs that record
# how they were called, so no tool needs to be installed.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-staged.XXXXXX") || exit 1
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
    printf '[FAIL] %s: missing "%s"\n' "$name" "$needle"
    failures=$((failures + 1))
  fi
}

assert_not_contains() {
  local name=$1 haystack=$2 needle=$3
  total=$((total + 1))
  if [[ $haystack != *"$needle"* ]]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: unexpected "%s"\n' "$name" "$needle"
    failures=$((failures + 1))
  fi
}

# Stubs. The calls file is the only side effect.
bin=$tmp/bin
mkdir -p "$bin" || exit 1
cat > "$bin/gofmt" <<'STUB'
#!/usr/bin/env bash
printf 'gofmt %s\n' "$*" >> "$STUB_CALLS"
STUB
cat > "$bin/gitleaks" <<'STUB'
#!/usr/bin/env bash
{
  printf 'gitleaks %s\n' "$*"
  find . -type f -not -path './.git/*' | LC_ALL=C sort | while read -r f; do
    printf 'file %s=%s\n' "${f#./}" "$(cat "$f")"
  done
} >> "$STUB_CALLS"
STUB
chmod +x "$bin/gofmt" "$bin/gitleaks"

# new_repo <name>: an empty git repository with one commit.
new_repo() {
  local dir=$tmp/$1
  mkdir -p "$dir" || exit 1
  (
    cd "$dir" || exit 1
    git init -q . || exit 1
    git config user.email test@example.com
    git config user.name test
    printf 'base\n' > base.txt
    git add base.txt
    git commit -q -m init
  ) || exit 1
  printf '%s' "$dir"
}

# helper <repo> <mode> <regex>...: runs staged_skip_unless in the repo and
# prints "<exit code>|<output>"; "reached" means the step would run.
helper() {
  local repo=$1 mode=$2 out rc
  shift 2
  out=$(
    cd "$repo" || exit 1
    if [[ $mode == none ]]; then unset RUNNER_MODE; else RUNNER_MODE=$mode; fi
    export RUNNER_MODE
    # shellcheck source=../lib/staged.sh
    source "$root/.devsecops/lib/staged.sh"
    staged_skip_unless 'Go files' "$@"
    printf 'reached\n'
  ) 2>&1
  rc=$?
  printf '%s|%s' "$rc" "$out"
}

repo=$(new_repo helper)
(cd "$repo" && printf '# t\n' > notes.md && git add notes.md)
check 'pre-commit skips when only Markdown is staged' \
  "$(helper "$repo" pre-commit '\.go$' '^go\.mod$')" \
  '10|no staged Go files'
check 'pre-push never skips for lack of staged files' \
  "$(helper "$repo" pre-push '\.go$' '^go\.mod$')" '0|reached'
check 'ci never skips for lack of staged files' \
  "$(helper "$repo" ci '\.go$' '^go\.mod$')" '0|reached'
check 'outside the runner a step runs whole' \
  "$(helper "$repo" none '\.go$' '^go\.mod$')" '0|reached'

(cd "$repo" && mkdir -p internal/domain && printf 'package domain\n' > internal/domain/a.go && git add internal)
check 'a nested Go file runs the step' \
  "$(helper "$repo" pre-commit '\.go$')" '0|reached'

repo=$(new_repo nested)
(cd "$repo" && mkdir -p sub && printf 'module sub\n' > sub/go.mod && git add sub)
check 'a nested manifest matches the nested pattern' \
  "$(helper "$repo" pre-commit '^go\.mod$' '^.*/go\.mod$')" '0|reached'
check 'a nested manifest does not match the root-only pattern' \
  "$(helper "$repo" pre-commit '^go\.mod$')" '10|no staged Go files'

special_non_ascii=$(printf 'caf\303\251.go')
for special_name in \
  $'a\tb.go' \
  $'a\nb.go' \
  'a"b.go' \
  "$special_non_ascii"; do
  repo=$(new_repo "special-${#special_name}-$(printf '%s' "$special_name" | cksum | awk '{ print $1 }')")
  (cd "$repo" && printf 'package main\n' > "$special_name" && git add -- "$special_name")
  check "a staged Go file with a special name runs the step ($special_name)" \
    "$(helper "$repo" pre-commit '\.go$')" '0|reached'
done

repo=$(new_repo deleted)
(cd "$repo" && git rm -q base.txt)
check 'a deleted file does not count as staged' \
  "$(helper "$repo" pre-commit '.*')" '10|no staged Go files'

repo=$(new_repo empty)
check 'nothing staged skips in pre-commit' \
  "$(helper "$repo" pre-commit '.*')" '10|no staged Go files'

notgit=$tmp/not-a-repo
mkdir -p "$notgit"
check 'when git cannot list the files the step runs' \
  "$(helper "$notgit" pre-commit '\.go$')" '0|reached'

repo=$(new_repo invalid-pattern)
(cd "$repo" && printf '# t\n' > notes.md && git add notes.md)
invalid=$(helper "$repo" pre-commit '(')
check 'an invalid pattern runs the step' "${invalid%%|*}" '0'
assert_contains 'an invalid pattern reaches the step' "$invalid" 'reached'

# run_step <repo> <mode> <step>: runs a real step with the stubs.
run_step() {
  local repo=$1 mode=$2 step=$3 out rc
  : > "$tmp/calls"
  out=$(
    cd "$repo" || exit 1
    env -u GUARD_BASE -u PIPELINE_BASE -u GITHUB_BASE_REF \
      PATH="$bin:$PATH" PROJECT_ROOT="$repo" RUNNER_MODE="$mode" \
      STUB_CALLS="$tmp/calls" bash "$root/.devsecops/steps/$step.sh" 2>&1
  )
  rc=$?
  printf '%s|%s' "$rc" "$out"
}

repo=$(new_repo format)
(cd "$repo" && printf 'module fixture\n\ngo 1.27.5\n' > go.mod && git add go.mod &&
  git commit -q -m 'add go.mod')
(cd "$repo" && printf '# t\n' > notes.md && git add notes.md)
check 'format step is skipped in pre-commit with only Markdown staged' \
  "$(run_step "$repo" pre-commit go-format)" '10|no staged Go files'
check 'format step did not call gofmt' "$(cat "$tmp/calls")" ''
check 'format step runs in pre-push with only Markdown staged' \
  "$(run_step "$repo" pre-push go-format)" '0|'
check 'format step called gofmt' "$(cat "$tmp/calls")" \
  'gofmt -l .'
(cd "$repo" && printf 'package a\n' > a.go && git add a.go)
check 'format step runs in pre-commit with a Go file staged' \
  "$(run_step "$repo" pre-commit go-format)" '0|'
check 'format step called gofmt for the staged Go file' \
  "$(cat "$tmp/calls")" 'gofmt -l .'

repo=$(new_repo secrets)
check 'secret step is skipped in pre-commit with nothing staged' \
  "$(run_step "$repo" pre-commit secrets)" '10|no staged files'
check 'secret step did not call gitleaks with nothing staged' \
  "$(cat "$tmp/calls")" ''

(cd "$repo" && printf 'staged-v1\n' > s.txt && git add s.txt &&
  printf 'edited-after-staging\n' > s.txt &&
  printf 'never-added\n' > untracked.txt)
check 'secret step passes in pre-commit' \
  "$(run_step "$repo" pre-commit secrets)" '0|'
calls=$(cat "$tmp/calls")
assert_contains 'pre-commit scans the staged version' "$calls" \
  'file s.txt=staged-v1'
assert_not_contains 'pre-commit ignores unstaged edits' "$calls" \
  'edited-after-staging'
assert_not_contains 'pre-commit ignores untracked files' "$calls" \
  'untracked.txt'
assert_not_contains 'pre-commit does not scan committed files' "$calls" \
  'base.txt'
assert_contains 'pre-commit keeps redaction on' "$calls" '--redact'

check 'secret step passes in pre-push' \
  "$(run_step "$repo" pre-push secrets)" '0|'
calls=$(cat "$tmp/calls")
assert_contains 'pre-push scans the working tree' "$calls" \
  'file untracked.txt=never-added'
assert_contains 'pre-push scans committed files' "$calls" 'file base.txt=base'
check 'ci fails when no scan base is set' \
  "$(run_step "$repo" ci secrets)" '1|secrets: cannot determine the scan base; set GUARD_BASE'
base_sha=$(git -C "$repo" rev-parse HEAD) || exit 1
git -C "$repo" update-ref refs/remotes/origin/main "$base_sha" || exit 1
check 'ci passes with a scan base' \
  "$(run_step "$repo" ci secrets)" '0|'
calls=$(cat "$tmp/calls")
assert_contains 'ci scans the working tree' "$calls" \
  'file untracked.txt=never-added'
assert_contains 'ci scans git history from base to HEAD' "$calls" \
  "gitleaks git --no-banner --redact --ignore-gitleaks-allow --report-format json --report-path - --log-opts=$base_sha..HEAD ."

repo=$(new_repo astgrep)
mkdir -p "$repo/.devsecops/lib" "$repo/config/ast-grep/rules" \
  "$repo/config/ast-grep/tests" "$repo/internal/domain"
cp "$root/.devsecops/lib/staged.sh" "$repo/.devsecops/lib/staged.sh"
cat > "$repo/config/ast-grep/sgconfig.yml" <<'EOF'
ruleDirs:
  - rules
testConfigs:
  - testDir: tests
EOF
cp "$root/config/ast-grep/rules/no-comments.yml" \
  "$repo/config/ast-grep/rules/" || exit 1
cp "$root/config/ast-grep/tests/no-comments-test.yml" \
  "$repo/config/ast-grep/tests/" || exit 1
(cd "$repo" && git add config && git commit -q -m 'add ast-grep config')
(cd "$repo" && printf '# note\n' > notes.md && git add notes.md)
check 'astgrep is skipped in pre-commit with only Markdown staged' \
  "$(run_step "$repo" pre-commit astgrep)" '10|no staged Go files'
rc_out=$(run_step "$repo" ci astgrep)
total=$((total + 1))
if [[ ${rc_out%%|*} == "0" ]]; then
  printf '[ OK ] astgrep runs in ci with only Markdown staged\n'
else
  printf '[FAIL] astgrep runs in ci with only Markdown staged: got %s\n' "$rc_out"
  failures=$((failures + 1))
fi

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
