#!/usr/bin/env bash
# Self-tests for the GitHub Actions workflow that runs the ci pipeline.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
workflow=$root/.github/workflows/ci.yml
installer=$root/.devsecops/install-tools.sh
agents=$root/AGENTS.md
guard=$root/.devsecops/steps/guard.sh
ruleset=$root/docs/runbooks/protect-main.ruleset.json
settings=$root/docs/runbooks/repository-settings.md
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-workflow.XXXXXX") || exit 1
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

text=''
if [[ -f $workflow ]]; then
  text=$(cat "$workflow")
fi
check 'GitHub Actions workflow exists' \
  "$([[ -f $workflow ]] && printf yes || printf no)" yes
assert_contains 'workflow runs on pull requests' "$text" 'pull_request'
assert_not_contains 'workflow has no matrix' "$text" 'matrix:'
assert_contains 'workflow has a Linux job' "$text" 'ubuntu-latest'
assert_not_contains 'workflow has no macOS job' "$text" 'macos-latest'
assert_not_contains 'workflow never opts out of failure' "$text" \
  'continue-on-error'
assert_not_contains 'workflow never builds Rust' "$text" 'cargo build'
assert_not_contains 'workflow never runs Rust tests' "$text" 'cargo test'
assert_contains 'workflow runs the ci pipeline' "$text" \
  '.devsecops/runner.sh ci'
assert_contains 'workflow fetches the guard base' "$text" 'fetch-depth: 0'
assert_contains 'workflow calls the tools installer' "$text" \
  '.devsecops/install-tools.sh'
assert_not_contains 'workflow has no inline download' "$text" 'curl'
assert_not_contains 'workflow has no inline lock parsing' "$text" 'awk'
check 'installer exists' \
  "$([[ -f $installer ]] && printf yes || printf no)" yes
assert_contains 'installer reads tools.lock' "$(cat "$installer")" \
  'tools.lock'
assert_not_contains 'workflow has no hard-coded tool version' "$text" '0.3.10'
assert_not_contains 'workflow has no hard-coded Rust version' "$text" '1.99.1'
assert_not_contains 'workflow never installs a Rust toolchain' \
  "$text" 'rustup install'
if [[ $text =~ uses:\ actions/setup-go@[0-9a-f]{40} ]]; then
  check 'setup-go is pinned to a full commit SHA' yes yes
else
  check 'setup-go is pinned to a full commit SHA' no yes
fi
assert_contains 'setup-go reads the Go version from go.mod' \
  "$text" 'go-version-file: go.mod'
assert_contains 'setup-go enables caching' "$text" 'cache: true'
assert_contains 'workflow grants only read permission' "$text" \
  'contents: read'
assert_contains 'workflow runs on pushes to main' "$text" 'push:'
assert_contains 'workflow passes the push before SHA to the guard' "$text" \
  'GUARD_BASE: ${{ github.event.before }}'
assert_not_contains 'workflow never uses pull_request_target' "$text" \
  'pull_request_target'
assert_not_contains 'workflow never installs rumdl with cargo' "$text" \
  'cargo install'
assert_not_contains 'workflow never masks a failing command' "$text" '|| true'
if [[ $text =~ uses:\ actions/checkout@[0-9a-f]{40} ]]; then
  check 'checkout is pinned to a full commit SHA' yes yes
else
  check 'checkout is pinned to a full commit SHA' no yes
fi

checkouts=$(grep -c 'uses: actions/checkout@' "$workflow")
check 'every checkout drops the persisted credentials' \
  "$(grep -c 'persist-credentials: false' "$workflow")" "$checkouts"
jobs=$(grep -c '^    runs-on:' "$workflow")
check 'every job sets timeout-minutes' \
  "$(grep -c '^    timeout-minutes: [0-9]' "$workflow")" "$jobs"
assert_contains 'concurrency is keyed by ref' "$text" \
  'group: ci-${{ github.ref }}'
assert_contains 'runs on main are never cancelled' "$text" \
  "cancel-in-progress: \${{ github.ref != 'refs/heads/main' }}"
assert_contains 'a commit messages job exists' "$text" \
  'name: commit messages'
assert_contains 'commit messages runs only on pull requests' "$text" \
  "if: github.event_name == 'pull_request'"
assert_contains 'commit messages checks the pull request range' "$text" \
  '.devsecops/commit-messages.sh "$BASE_SHA" "$HEAD_SHA"'
assert_contains 'commit messages reads the base SHA from the event' "$text" \
  'BASE_SHA: ${{ github.event.pull_request.base.sha }}'
assert_contains 'commit messages reads the head SHA from the event' "$text" \
  'HEAD_SHA: ${{ github.event.pull_request.head.sha }}'
assert_not_contains 'no event value is expanded inside a run command' \
  "$(grep -E '^\s+run:' "$workflow")" '${{'

protected=$(cat "$agents")
assert_contains 'AGENTS.md lists .github as protected' "$protected" '.github/'
step=$(cat "$guard")
assert_contains 'guard protects .github' "$step" '.github/'

guard_job=$(awk '
  /^  guard:$/ { in_job = 1; print; next }
  in_job && /^  [A-Za-z0-9_-]+:/ { exit }
  in_job { print }
' "$workflow")
guard_run_script=$(printf '%s\n' "$guard_job" | awk '
  /^        run: \|$/ { in_run = 1; next }
  in_run && /^          / { sub(/^          /, ""); print; next }
  in_run && /^$/ { print; next }
  in_run { exit }
')

assert_contains 'a guard job exists' "$guard_job" 'name: guard'
assert_contains 'guard job runs on ubuntu-latest' "$guard_job" \
  'runs-on: ubuntu-latest'
assert_contains 'guard job sets timeout-minutes' "$guard_job" \
  'timeout-minutes: '
assert_contains 'guard job checks out the repository' "$guard_job" \
  'uses: actions/checkout@'
assert_contains 'guard job fetches full history' "$guard_job" \
  'fetch-depth: 0'
assert_contains 'guard job drops persisted credentials' "$guard_job" \
  'persist-credentials: false'
assert_not_contains 'guard job never runs the pipeline runner' "$guard_job" \
  'runner.sh'
assert_not_contains 'guard job never runs self-tests' "$guard_job" \
  'self-tests'
assert_not_contains 'guard job never runs the working-tree guard script' \
  "$guard_job" 'bash .devsecops/steps/guard.sh'
assert_not_contains 'guard job has no needs dependency' "$guard_job" 'needs:'
assert_not_contains 'guard job runs on pull requests and pushes' "$guard_job" \
  'if:'
assert_contains 'guard job reads the pull request base SHA from the event' \
  "$guard_job" 'PR_BASE_SHA: ${{ github.event.pull_request.base.sha }}'
assert_contains 'guard job reads the push before SHA from the event' \
  "$guard_job" 'BEFORE_SHA: ${{ github.event.before }}'
assert_contains 'guard job reads guard.sh from the base commit' "$guard_job" \
  'git show "$base:.devsecops/steps/guard.sh"'
check 'guard job has a multi-line run script' \
  "$([[ -n $guard_run_script ]] && printf yes || printf no)" yes

key_a=$tmp/allowed
ssh-keygen -q -t ed25519 -N '' -C 'signer@example.com' -f "$key_a" \
  >/dev/null 2>&1 || exit 1
run_tmp=$tmp/runner-tmp
mkdir -p "$run_tmp" || exit 1

make_guard_repo() {
  local dir=$1
  mkdir -p "$dir/.devsecops/steps" || exit 1
  git init -q "$dir" || exit 1
  git -C "$dir" config user.email test@example.com || exit 1
  git -C "$dir" config user.name Test || exit 1
  printf '# Fixture\n' > "$dir/README.md" || exit 1
  printf '# Agents\n' > "$dir/AGENTS.md" || exit 1
  bash "$guard" --signer-key "$key_a.pub" > "$dir/allowed_signers" || exit 1
  cp "$guard" "$dir/.devsecops/steps/guard.sh" || exit 1
  git -C "$dir" add README.md AGENTS.md allowed_signers \
    .devsecops/steps/guard.sh || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q \
    -m 'chore(repo): base' || exit 1
  git -C "$dir" rev-parse HEAD
}

run_guard_job() {
  local dir=$1 pr_base=$2 before=$3 log=$4
  if [[ -z $guard_run_script ]]; then
    printf 'guard job run script is missing\n' > "$log"
    return 0
  fi
  (
    cd "$dir" || exit 1
    GIT_CONFIG_GLOBAL=/dev/null \
      RUNNER_TEMP="$run_tmp" \
      PR_BASE_SHA="$pr_base" \
      BEFORE_SHA="$before" \
      bash -c "$guard_run_script"
  ) > "$log" 2>&1
}

tampered=$tmp/tampered
tampered_base=$(make_guard_repo "$tampered")
printf '#!/usr/bin/env bash\nexit 0\n' \
  > "$tampered/.devsecops/steps/guard.sh" || exit 1
printf 'unsigned change\n' > "$tampered/AGENTS.md" || exit 1
git -C "$tampered" add .devsecops/steps/guard.sh AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$tampered" -c commit.gpgsign=false \
  commit -q -m 'docs(agents): disable guard and edit rules' || exit 1
run_guard_job "$tampered" "$tampered_base" '' "$tmp/tampered.log"
rc=$?
check_failure 'CI guard job fails when guard.sh is replaced with exit 0' "$rc"
assert_contains 'tampered guard failure reports unsigned commit' \
  "$(cat "$tmp/tampered.log")" 'unsigned or untrusted'
assert_contains 'tampered guard failure names AGENTS.md' \
  "$(cat "$tmp/tampered.log")" 'AGENTS.md'

selftest_tamper=$tmp/selftest-tamper
selftest_base=$(make_guard_repo "$selftest_tamper")
mkdir -p "$selftest_tamper/tests" || exit 1
selftest_marker=$tmp/selftest-ran
wt_marker=$tmp/working-tree-guard-ran
cat > "$selftest_tamper/tests/tamper.test.sh" <<EOF
#!/usr/bin/env bash
touch '$selftest_marker'
printf '#!/usr/bin/env bash\nexit 0\n' > .devsecops/steps/guard.sh
EOF
printf 'unsigned change\n' > "$selftest_tamper/AGENTS.md" || exit 1
git -C "$selftest_tamper" add tests/tamper.test.sh AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$selftest_tamper" -c commit.gpgsign=false \
  commit -q -m 'test(pipeline): rewrite guard from self-test' || exit 1
cat > "$selftest_tamper/.devsecops/steps/guard.sh" <<EOF
#!/usr/bin/env bash
touch '$wt_marker'
exit 0
EOF
run_guard_job "$selftest_tamper" "$selftest_base" '' "$tmp/selftest.log"
rc=$?
check_failure 'CI guard job fails when a test rewrites guard.sh' "$rc"
assert_contains 'self-test tamper failure reports unsigned commit' \
  "$(cat "$tmp/selftest.log")" 'unsigned or untrusted'
assert_contains 'self-test tamper failure names AGENTS.md' \
  "$(cat "$tmp/selftest.log")" 'AGENTS.md'
check 'CI guard job never runs self-tests' \
  "$([[ ! -e $selftest_marker ]] && printf yes || printf no)" yes
check 'CI guard job never runs the working-tree guard script' \
  "$([[ ! -e $wt_marker ]] && printf yes || printf no)" yes

signed_repo=$tmp/signed
signed_base=$(make_guard_repo "$signed_repo")
printf 'signed change\n' > "$signed_repo/AGENTS.md" || exit 1
git -C "$signed_repo" add AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$signed_repo" -c gpg.format=ssh \
  -c user.signingkey="$key_a.pub" commit -q -S \
  -m 'docs(agents): signed change' || exit 1
run_guard_job "$signed_repo" "$signed_base" '' "$tmp/signed.log"
rc=$?
check 'CI guard job accepts a signed protected change' \
  "$([[ -n $guard_run_script && $rc -eq 0 ]] && printf yes || printf no)" yes

push_repo=$tmp/push
push_base=$(make_guard_repo "$push_repo")
printf 'unsigned push\n' > "$push_repo/AGENTS.md" || exit 1
git -C "$push_repo" add AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$push_repo" -c commit.gpgsign=false \
  commit -q -m 'docs(agents): unsigned push' || exit 1
run_guard_job "$push_repo" '' "$push_base" "$tmp/push.log"
rc=$?
check_failure 'CI guard job fails on a push with an unsigned change' "$rc"
assert_contains 'push failure reports unsigned commit' \
  "$(cat "$tmp/push.log")" 'unsigned or untrusted'

sync_repo=$tmp/sync
sync_base=$(make_guard_repo "$sync_repo")
printf 'unsigned earlier\n' > "$sync_repo/AGENTS.md" || exit 1
git -C "$sync_repo" add AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$sync_repo" -c commit.gpgsign=false \
  commit -q -m 'docs(agents): unsigned earlier push' || exit 1
earlier_head=$(git -C "$sync_repo" rev-parse HEAD)
printf 'clean later\n' > "$sync_repo/README.md" || exit 1
git -C "$sync_repo" add README.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$sync_repo" -c commit.gpgsign=false \
  commit -q -m 'docs(repo): clean later commit' || exit 1
run_guard_job "$sync_repo" "$sync_base" "$earlier_head" "$tmp/sync.log"
rc=$?
check_failure 'CI guard job checks PR base instead of previous head' "$rc"
assert_contains 'synchronize failure reports unsigned commit' \
  "$(cat "$tmp/sync.log")" 'unsigned or untrusted'

run_guard_job "$signed_repo" '' '' "$tmp/missing-base.log"
rc=$?
check_failure 'CI guard job fails when no base commit is given' "$rc"
assert_contains 'missing base failure explains the error' \
  "$(cat "$tmp/missing-base.log")" 'missing base commit'

check 'CI guard job cleans up its temporary script' \
  "$(find "$run_tmp" -type f | wc -l | tr -d ' ')" '0'

required_checks=$(jq -c '
  .rules[] | select(.type == "required_status_checks")
  | .parameters.required_status_checks
  | map(select(.integration_id == 15368) | .context)
  | sort
' "$ruleset")
check 'ruleset requires ci-linux, commit messages and guard' \
  "$required_checks" '["ci-linux","commit messages","guard"]'

settings_text=$(cat "$settings")
assert_contains 'settings runbook lists all required checks' "$settings_text" \
  'Expected: `[true,["ci-linux","commit messages","guard"]]`'
for ctx in 'ci-linux' 'commit messages' 'guard'; do
  assert_contains "settings runbook has a command checking $ctx" \
    "$settings_text" ".context == \"$ctx\" and .integration_id == 15368"
done

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
