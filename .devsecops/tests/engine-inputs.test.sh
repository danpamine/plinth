#!/usr/bin/env bash
# Self-tests for input-based step and test-file skipping: engine matching,
# implicit inputs, unknown changed paths, runner mode git sources, self-tests
# `# inputs:` declarations and workflow PIPELINE_BASE.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
runner=$root/.devsecops/runner.sh
logging=$root/.devsecops/logging.sh
engine=$root/.devsecops/engine.sh
self_tests_step=$root/.devsecops/steps/self-tests.sh
workflow=$root/.github/workflows/ci.yml
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-inputs.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

failures=0
total=0

fail() {
  printf '  %s\n' "$*" >&2
  exit 1
}

assert_status() {
  if [ "$1" -ne "$2" ]; then
    fail "expected exit $1, got $2"
  fi
}

assert_contains() {
  case $1 in
    *"$2"*) ;;
    *)
      printf '%s\n' "$1" | sed 's/^/    /' >&2
      fail "missing: $2"
      ;;
  esac
}

assert_not_contains() {
  case $1 in
    *"$2"*)
      printf '%s\n' "$1" | sed 's/^/    /' >&2
      fail "unexpected: $2"
      ;;
  esac
}

assert_file_present() {
  [ -f "$1" ] || fail "missing file: $1"
}

assert_file_absent() {
  [ ! -e "$1" ] || fail "unexpected file: $1"
}

nul_file_contains() {
  local file=$1 needle=$2 entry
  while IFS= read -r -d '' entry; do
    if [[ $entry == "$needle" ]]; then
      return 0
    fi
  done <"$file"
  return 1
}

assert_nul_contains() {
  nul_file_contains "$1" "$2" || fail "missing NUL-separated path: $2"
}

assert_nul_not_contains() {
  if nul_file_contains "$1" "$2"; then
    fail "unexpected NUL-separated path: $2"
  fi
}

mkdir -p "$tmp/steps"
cat >"$tmp/steps/mark-a.sh" <<'STEP'
#!/usr/bin/env bash
: >"$MARKER_A"
exit 0
STEP
cat >"$tmp/steps/mark-b.sh" <<'STEP'
#!/usr/bin/env bash
: >"$MARKER_B"
exit 0
STEP
cat >"$tmp/steps/mark-c.sh" <<'STEP'
#!/usr/bin/env bash
: >"$MARKER_C"
exit 0
STEP

run_engine_fixture() {
  local changed_mode=$1 inputs_a=$2
  shift 2
  rm -f "$tmp/marker-a" "$tmp/marker-b" "$tmp/marker-c" "$tmp/changed"
  export RUNNER_COLOR=never
  export PROJECT_ROOT=$root
  export RUNNER_MODE=ci
  export MARKER_A="$tmp/marker-a"
  export MARKER_B="$tmp/marker-b"
  export MARKER_C="$tmp/marker-c"
  case $changed_mode in
    file)
      : >"$tmp/changed"
      if (($# > 0)); then
        printf '%s\0' "$@" >"$tmp/changed"
      fi
      export PIPELINE_CHANGED_FILE="$tmp/changed"
      ;;
    missing)
      export PIPELINE_CHANGED_FILE="$tmp/does-not-exist"
      ;;
    unset)
      unset PIPELINE_CHANGED_FILE
      ;;
  esac
  # shellcheck source=../logging.sh
  source "$logging"
  # shellcheck source=../engine.sh
  source "$engine"
  engine_add_step step-a "Step A" "" "$tmp/steps/mark-a.sh" "$inputs_a"
  engine_add_step step-b "Step B" "" "$tmp/steps/mark-b.sh" ""
  engine_add_step after-a "After A" "step-a" "$tmp/steps/mark-c.sh" ""
  engine_run
}

test_skips_when_no_input_changed() {
  local out status
  out=$(run_engine_fixture file 'internal/ *.go' 'README.md')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[SKIP] Step A: no input changed (0s)'
  assert_contains "$out" 'step-a         SKIP     no input changed'
  assert_file_absent "$tmp/marker-a"
  assert_file_present "$tmp/marker-b"
  assert_file_present "$tmp/marker-c"

  out=$(run_engine_fixture file 'internal/ *.go')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[SKIP] Step A: no input changed (0s)'
  assert_file_absent "$tmp/marker-a"
  assert_file_present "$tmp/marker-b"
}

test_runs_on_matching_pathspecs() {
  local out status
  out=$(run_engine_fixture file 'docs/guide.md' 'docs/guide.md')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Step A ('
  assert_file_present "$tmp/marker-a"

  out=$(run_engine_fixture file 'internal/' 'internal/domain/a.go')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Step A ('
  assert_file_present "$tmp/marker-a"

  out=$(run_engine_fixture file 'internal/' 'internal-other/a.go')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[SKIP] Step A: no input changed (0s)'
  assert_file_absent "$tmp/marker-a"

  out=$(run_engine_fixture file '*.go' 'internal/domain/a.go')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Step A ('
  assert_file_present "$tmp/marker-a"
}

test_runs_on_special_filenames() {
  local out status path non_ascii
  non_ascii=$(printf 'internal/domain/caf\303\251.go')
  for path in \
    $'internal/domain/a\tb.go' \
    $'internal/domain/a\nb.go' \
    'internal/domain/a"b.go' \
    "$non_ascii"; do
    out=$(run_engine_fixture file '*.go' "$path")
    status=$?
    assert_status 0 "$status"
    assert_contains "$out" '[ OK ] Step A ('
    assert_file_present "$tmp/marker-a"

    out=$(run_engine_fixture file 'internal/' "$path")
    status=$?
    assert_status 0 "$status"
    assert_contains "$out" '[ OK ] Step A ('
    assert_file_present "$tmp/marker-a"
  done

  out=$(run_engine_fixture file 'internal/ *.go' $'docs/a\nb.md')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[SKIP] Step A: no input changed (0s)'
  assert_file_absent "$tmp/marker-a"

  out=$(run_engine_fixture file '*.go' $'docs/a\nb.md' $'internal/domain/a\tb.go')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Step A ('
  assert_file_present "$tmp/marker-a"
}

test_implicit_inputs_run_the_step() {
  local out status path
  for path in \
    .devsecops/runner.sh \
    .devsecops/engine.sh \
    .devsecops/logging.sh \
    .devsecops/lib/go.sh; do
    out=$(run_engine_fixture file 'docs/' "$path")
    status=$?
    assert_status 0 "$status"
    assert_contains "$out" '[ OK ] Step A ('
    assert_file_present "$tmp/marker-a"
  done

  mkdir -p "$tmp/repo/.devsecops/steps"
  cat >"$tmp/repo/.devsecops/steps/own.sh" <<'STEP'
#!/usr/bin/env bash
: >"$MARKER_OWN"
exit 0
STEP
  out=$(
    export RUNNER_COLOR=never
    export PROJECT_ROOT="$tmp/repo"
    export RUNNER_MODE=ci
    export MARKER_OWN="$tmp/marker-own"
    printf '.devsecops/steps/own.sh\0' >"$tmp/changed-own"
    export PIPELINE_CHANGED_FILE="$tmp/changed-own"
    rm -f "$tmp/marker-own"
    source "$logging"
    source "$engine"
    engine_add_step own "Own" "" "$tmp/repo/.devsecops/steps/own.sh" "docs/"
    engine_run
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Own ('
  assert_file_present "$tmp/marker-own"
}

test_unknown_changed_paths_run_every_step() {
  local out status
  out=$(run_engine_fixture unset 'docs/')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Step A ('
  assert_file_present "$tmp/marker-a"

  out=$(run_engine_fixture missing 'docs/')
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Step A ('
  assert_file_present "$tmp/marker-a"
}

make_runner_git_repo() {
  local repo=$1
  mkdir -p "$repo/.devsecops/steps"
  cp "$runner" "$engine" "$logging" "$repo/.devsecops/"
  for step in "$root"/.devsecops/steps/*.sh; do
    printf '#!/usr/bin/env bash\nexit 0\n' \
      >"$repo/.devsecops/steps/${step##*/}"
  done
  cat >"$repo/.devsecops/steps/guard.sh" <<'STEP'
#!/usr/bin/env bash
if [[ -n ${PIPELINE_CHANGED_FILE:-} && -r $PIPELINE_CHANGED_FILE ]]; then
  cat "$PIPELINE_CHANGED_FILE" >"$CAPTURE_CHANGED"
else
  printf '<UNSET>\n' >"$CAPTURE_CHANGED"
fi
exit 0
STEP
  cat >"$repo/.devsecops/steps/secrets.sh" <<'STEP'
#!/usr/bin/env bash
if [[ -n ${PIPELINE_CHANGED_FILE:-} && -r $PIPELINE_CHANGED_FILE ]]; then
  cat "$PIPELINE_CHANGED_FILE" >"$CAPTURE_CHANGED"
else
  printf '<UNSET>\n' >"$CAPTURE_CHANGED"
fi
exit 0
STEP
  chmod +x "$repo/.devsecops/steps/"*.sh
  git -C "$repo" init -q -b main
  git -C "$repo" config user.email test@example.invalid
  git -C "$repo" config user.name Test
  printf 'hello\n' >"$repo/README.md"
  printf 'module example.invalid/test\n' >"$repo/go.mod"
  git -C "$repo" add .
  git -C "$repo" commit -q -m 'initial commit'
}

test_runner_changed_paths_per_mode() {
  local repo=$tmp/git-repo out status captured=$tmp/captured base_sha
  make_runner_git_repo "$repo"
  export CAPTURE_CHANGED="$captured"

  printf 'changed\n' >>"$repo/README.md"
  git -C "$repo" add README.md
  rm -f "$captured"
  out=$(
    env -u PIPELINE_BASE -u PIPELINE_CHANGED_FILE \
      RUNNER_COLOR=never "$repo/.devsecops/runner.sh" pre-commit 2>&1
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Markdown lint ('
  assert_contains "$out" '[SKIP] Go format: no input changed (0s)'
  assert_nul_contains "$captured" 'README.md'

  git -C "$repo" commit -q -m 'update readme'
  rm -f "$captured"
  out=$(
    env -u PIPELINE_BASE -u PIPELINE_CHANGED_FILE \
      RUNNER_COLOR=never "$repo/.devsecops/runner.sh" pre-push 2>&1
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Go build ('
  [ "$(cat "$captured")" = '<UNSET>' ] ||
    fail "expected unset PIPELINE_CHANGED_FILE without origin/main"

  base_sha=$(git -C "$repo" rev-parse HEAD~1)
  git -C "$repo" update-ref refs/remotes/origin/main "$base_sha"
  printf 'untracked\n' >"$repo/docs-note.txt"
  rm -f "$captured"
  out=$(
    env -u PIPELINE_BASE -u PIPELINE_CHANGED_FILE \
      RUNNER_COLOR=never "$repo/.devsecops/runner.sh" pre-push 2>&1
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[SKIP] Go build: no input changed (0s)'
  assert_nul_contains "$captured" 'README.md'
  assert_nul_contains "$captured" 'docs-note.txt'

  rm -f "$captured"
  out=$(
    env -u PIPELINE_BASE -u PIPELINE_CHANGED_FILE \
      RUNNER_COLOR=never "$repo/.devsecops/runner.sh" ci 2>&1
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Go build ('
  [ "$(cat "$captured")" = '<UNSET>' ] ||
    fail "expected unset PIPELINE_CHANGED_FILE without PIPELINE_BASE"

  rm -f "$captured"
  out=$(
    PIPELINE_BASE=nonexistent-commit-ref \
      RUNNER_COLOR=never "$repo/.devsecops/runner.sh" ci 2>&1
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Go build ('
  [ "$(cat "$captured")" = '<UNSET>' ] ||
    fail "expected unset PIPELINE_CHANGED_FILE with invalid PIPELINE_BASE"

  rm -f "$captured"
  out=$(
    PIPELINE_BASE="$base_sha" \
      RUNNER_COLOR=never "$repo/.devsecops/runner.sh" ci 2>&1
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Markdown lint ('
  assert_contains "$out" '[SKIP] Go build: no input changed (0s)'
  assert_nul_contains "$captured" 'README.md'
  assert_nul_not_contains "$captured" 'docs-note.txt'
}

test_runner_special_filenames() {
  local repo=$tmp/special-repo out status captured=$tmp/special-captured
  local non_ascii fname idx=0 base_sha real_git fake_bin=$tmp/fake-git-bin
  non_ascii=$(printf 'caf\303\251.go')
  make_runner_git_repo "$repo"
  export CAPTURE_CHANGED="$captured"

  for fname in \
    $'a\tb.go' \
    $'a\nb.go' \
    'a"b.go' \
    "$non_ascii"; do
    idx=$((idx + 1))
    base_sha=$(git -C "$repo" rev-parse HEAD)
    git -C "$repo" update-ref refs/remotes/origin/main "$base_sha"
    printf 'package main\n' >"$repo/$fname"
    git -C "$repo" add -- "$fname"

    rm -f "$captured"
    out=$(
      env -u PIPELINE_BASE -u PIPELINE_CHANGED_FILE \
        RUNNER_COLOR=never "$repo/.devsecops/runner.sh" pre-commit 2>&1
    )
    status=$?
    assert_status 0 "$status"
    assert_contains "$out" '[ OK ] Go format ('
    assert_contains "$out" '[ OK ] ast-grep ('
    assert_contains "$out" '[SKIP] Markdown lint: no input changed (0s)'
    assert_nul_contains "$captured" "$fname"

    git -C "$repo" commit -q -m "add special $idx"
    rm -f "$captured"
    out=$(
      env -u PIPELINE_BASE -u PIPELINE_CHANGED_FILE \
        RUNNER_COLOR=never "$repo/.devsecops/runner.sh" pre-push 2>&1
    )
    status=$?
    assert_status 0 "$status"
    assert_contains "$out" '[ OK ] Go build ('
    assert_contains "$out" '[ OK ] Go coverage ('
    assert_nul_contains "$captured" "$fname"

    rm -f "$captured"
    out=$(
      PIPELINE_BASE="$base_sha" \
        RUNNER_COLOR=never "$repo/.devsecops/runner.sh" ci 2>&1
    )
    status=$?
    assert_status 0 "$status"
    assert_contains "$out" '[ OK ] Go build ('
    assert_contains "$out" '[ OK ] Go coverage ('
    assert_contains "$out" '[ OK ] ast-grep ('
    assert_contains "$out" '[SKIP] Markdown lint: no input changed (0s)'
    assert_nul_contains "$captured" "$fname"
  done

  base_sha=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" update-ref refs/remotes/origin/main "$base_sha"
  printf 'package main\n' >"$repo/"$'untracked\tfile.go'
  rm -f "$captured"
  out=$(
    env -u PIPELINE_BASE -u PIPELINE_CHANGED_FILE \
      RUNNER_COLOR=never "$repo/.devsecops/runner.sh" pre-push 2>&1
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Go build ('
  assert_nul_contains "$captured" $'untracked\tfile.go'

  real_git=$(command -v git)
  mkdir -p "$fake_bin"
  cat >"$fake_bin/git" <<GITWRAP
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ \$arg == ls-files ]]; then
    exit 1
  fi
done
exec "$real_git" "\$@"
GITWRAP
  chmod +x "$fake_bin/git"
  rm -f "$captured"
  out=$(
    env -u PIPELINE_BASE -u PIPELINE_CHANGED_FILE \
      PATH="$fake_bin:$PATH" \
      RUNNER_COLOR=never "$repo/.devsecops/runner.sh" pre-push 2>&1
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Go build ('
  [ "$(cat "$captured")" = '<UNSET>' ] ||
    fail "expected unset PIPELINE_CHANGED_FILE when ls-files fails"

  local nogit=$tmp/nogit-repo
  mkdir -p "$nogit/.devsecops/steps"
  cp "$runner" "$engine" "$logging" "$nogit/.devsecops/"
  for step in "$root"/.devsecops/steps/*.sh; do
    printf '#!/usr/bin/env bash\nexit 0\n' \
      >"$nogit/.devsecops/steps/${step##*/}"
  done
  cat >"$nogit/.devsecops/steps/secrets.sh" <<'STEP'
#!/usr/bin/env bash
if [[ -n ${PIPELINE_CHANGED_FILE:-} && -r $PIPELINE_CHANGED_FILE ]]; then
  cat "$PIPELINE_CHANGED_FILE" >"$CAPTURE_CHANGED"
else
  printf '<UNSET>\n' >"$CAPTURE_CHANGED"
fi
exit 0
STEP
  chmod +x "$nogit/.devsecops/steps/"*.sh
  rm -f "$captured"
  out=$(
    env -u PIPELINE_BASE -u PIPELINE_CHANGED_FILE \
      RUNNER_COLOR=never "$nogit/.devsecops/runner.sh" pre-commit 2>&1
  )
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" '[ OK ] Go format ('
  [ "$(cat "$captured")" = '<UNSET>' ] ||
    fail "expected unset PIPELINE_CHANGED_FILE when pre-commit git diff fails"
}

test_self_tests_step_skips_by_inputs() {
  local fix=$tmp/st-fix out status changed=$tmp/st-changed
  mkdir -p "$fix/tests"
  cat >"$fix/tests/declared.test.sh" <<'TEST'
#!/usr/bin/env bash
# inputs: docs/
printf 'declared ran\n'
exit 0
TEST
  cat >"$fix/tests/undeclared.test.sh" <<'TEST'
#!/usr/bin/env bash
printf 'always-on ran\n'
exit 0
TEST
  {
    printf '#!/usr/bin/env bash\n'
    for _ in $(seq 1 19); do
      printf '# filler\n'
    done
    printf '# inputs: docs/\n'
    printf "printf 'late ran\\\\n'\n"
    printf 'exit 0\n'
  } >"$fix/tests/late.test.sh"

  printf 'README.md\0' >"$changed"
  out=$(SELF_TESTS_ROOT="$fix" PIPELINE_CHANGED_FILE="$changed" \
    bash "$self_tests_step" 2>&1)
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" \
    'self-tests: tests/declared.test.sh skipped: no input changed'
  assert_not_contains "$out" 'declared ran'
  assert_contains "$out" 'always-on ran'
  assert_contains "$out" 'late ran'
  assert_contains "$out" 'self-tests: 2 test file(s) passed, 1 skipped'

  local trigger
  for trigger in \
    docs/guide.md \
    $'docs/a\tb.md' \
    $'docs/a\nb.md' \
    'docs/a"b.md' \
    "$(printf 'docs/caf\303\251.md')" \
    tests/declared.test.sh \
    .devsecops/steps/self-tests.sh \
    .devsecops/runner.sh \
    .devsecops/engine.sh \
    .devsecops/logging.sh \
    .devsecops/lib/go.sh; do
    printf '%s\0' "$trigger" >"$changed"
    out=$(SELF_TESTS_ROOT="$fix" PIPELINE_CHANGED_FILE="$changed" \
      bash "$self_tests_step" 2>&1)
    status=$?
    assert_status 0 "$status"
    assert_contains "$out" 'declared ran'
  done

  out=$(SELF_TESTS_ROOT="$fix" PIPELINE_CHANGED_FILE="$tmp/no-such-file" \
    bash "$self_tests_step" 2>&1)
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" 'declared ran'

  rm -f "$fix/tests/undeclared.test.sh" "$fix/tests/late.test.sh"
  printf 'README.md\0' >"$changed"
  out=$(SELF_TESTS_ROOT="$fix" PIPELINE_CHANGED_FILE="$changed" \
    bash "$self_tests_step" 2>&1)
  status=$?
  assert_status 0 "$status"
  assert_contains "$out" 'self-tests: 0 test file(s) passed, 1 skipped'
}

test_workflow_sets_pipeline_base() {
  local text
  text=$(cat "$workflow")
  assert_contains "$text" \
    "PIPELINE_BASE: \${{ github.event_name == 'pull_request' && format('refs/remotes/origin/{0}', github.event.repository.default_branch) || '' }}"
}

run_test() {
  local name=$1 fn=$2
  total=$((total + 1))
  if ("$fn"); then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s\n' "$name" >&2
    failures=$((failures + 1))
  fi
}

run_test "skips a step when no input changed" test_skips_when_no_input_changed
run_test "runs a step on matching pathspecs" test_runs_on_matching_pathspecs
run_test "runs a step on special filenames" test_runs_on_special_filenames
run_test "implicit inputs run the step" test_implicit_inputs_run_the_step
run_test "unknown changed paths run every step" \
  test_unknown_changed_paths_run_every_step
run_test "runner collects changed paths per mode" \
  test_runner_changed_paths_per_mode
run_test "runner handles special filenames and listing failures" \
  test_runner_special_filenames
run_test "self-tests step skips test files by inputs" \
  test_self_tests_step_skips_by_inputs
run_test "workflow sets PIPELINE_BASE for pull requests" \
  test_workflow_sets_pipeline_base

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
