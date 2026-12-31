#!/usr/bin/env bash
# Self-tests for the GitHub Actions workflow that runs the ci pipeline.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
workflow=$root/.github/workflows/ci.yml
guard_workflow=$root/.github/workflows/guard.yml
release_workflow=$root/.github/workflows/release.yml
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
default_branch_ref_expr="format('refs/remotes/origin/{0}', github.event.repository.default_branch)"
ci_guard_base_expr="\${{ github.event_name == 'pull_request' && $default_branch_ref_expr || github.event.before }}"
ci_pipeline_base_expr="\${{ github.event_name == 'pull_request' && $default_branch_ref_expr || '' }}"
assert_contains \
  'ci-linux resolves GUARD_BASE from the default branch on pull requests' \
  "$text" "GUARD_BASE: $ci_guard_base_expr"
assert_contains \
  'ci-linux resolves PIPELINE_BASE from the default branch on pull requests' \
  "$text" "PIPELINE_BASE: $ci_pipeline_base_expr"
assert_not_contains \
  'ci-linux never takes GUARD_BASE from the pull request base SHA' \
  "$(awk '
    /^  ci-linux:$/ { in_job = 1; print; next }
    in_job && /^  [A-Za-z0-9_-]+:/ { exit }
    in_job { print }
  ' "$workflow" | grep 'GUARD_BASE:')" \
  'github.event.pull_request.base.sha'
assert_not_contains \
  'ci-linux never takes PIPELINE_BASE from the pull request base SHA' \
  "$(awk '
    /^  ci-linux:$/ { in_job = 1; print; next }
    in_job && /^  [A-Za-z0-9_-]+:/ { exit }
    in_job { print }
  ' "$workflow" | grep 'PIPELINE_BASE:')" \
  'github.event.pull_request.base.sha'
assert_not_contains \
  'workflow never passes only github.event.before to the guard' "$text" \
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

ci_guard_job=$(awk '
  /^  guard:$/ { in_job = 1; print; next }
  in_job && /^  [A-Za-z0-9_-]+:/ { exit }
  in_job { print }
' "$workflow")
check 'ci workflow has no guard job' \
  "$([[ -z $ci_guard_job ]] && printf yes || printf no)" yes
assert_not_contains 'ci workflow has no job named guard' "$text" 'name: guard'

guard_text=''
if [[ -f $guard_workflow ]]; then
  guard_text=$(cat "$guard_workflow")
fi
check 'guard workflow exists' \
  "$([[ -f $guard_workflow ]] && printf yes || printf no)" yes
assert_contains 'guard workflow runs on pull_request_target' \
  "$guard_text" 'pull_request_target:'
assert_contains 'guard workflow runs on pushes to main' \
  "$guard_text" 'push:'
assert_contains 'guard workflow pushes target main' \
  "$guard_text" 'branches: [main]'
check 'guard workflow does not trigger on pull_request' \
  "$(printf '%s\n' "$guard_text" | grep -Eq '^  pull_request:' \
    && printf yes || printf no)" no
assert_contains 'guard workflow grants only read permission' \
  "$guard_text" 'contents: read'
assert_not_contains 'guard workflow grants no write permission' \
  "$guard_text" 'write'
assert_not_contains 'guard workflow uses no secrets' \
  "$guard_text" 'secrets.'
assert_not_contains 'guard workflow uses no GITHUB_TOKEN' \
  "$guard_text" 'GITHUB_TOKEN'
assert_not_contains 'guard workflow never opts out of failure' \
  "$guard_text" 'continue-on-error'
assert_not_contains 'guard workflow never masks a failing command' \
  "$guard_text" '|| true'
assert_not_contains 'guard workflow never checks out a ref' \
  "$guard_text" 'ref:'
assert_not_contains 'guard workflow never checks out another repository' \
  "$guard_text" 'repository:'
if [[ $guard_text =~ uses:\ actions/checkout@[0-9a-f]{40} ]]; then
  check 'guard workflow checkout is pinned to a full commit SHA' yes yes
else
  check 'guard workflow checkout is pinned to a full commit SHA' no yes
fi
guard_checkouts=0
guard_persist=0
guard_jobs=0
guard_timeouts=0
if [[ -f $guard_workflow ]]; then
  guard_checkouts=$(grep -c 'uses: actions/checkout@' "$guard_workflow")
  guard_persist=$(grep -c 'persist-credentials: false' "$guard_workflow")
  guard_jobs=$(grep -c '^    runs-on:' "$guard_workflow")
  guard_timeouts=$(grep -c '^    timeout-minutes: [0-9]' "$guard_workflow")
fi
check 'guard workflow has one checkout' "$guard_checkouts" '1'
check 'guard workflow checkout drops persisted credentials' \
  "$guard_persist" "$guard_checkouts"
check 'guard workflow has one job with timeout-minutes' \
  "$guard_timeouts" "$guard_jobs"
check 'guard workflow defines one job' "$guard_jobs" '1'
assert_contains 'guard workflow concurrency is keyed by PR number or ref' \
  "$guard_text" \
  'group: guard-${{ github.event.pull_request.number || github.ref }}'
assert_contains 'guard workflow only cancels pull_request_target runs' \
  "$guard_text" \
  "cancel-in-progress: \${{ github.event_name == 'pull_request_target' }}"
assert_not_contains 'guard workflow expands no event value in run commands' \
  "$(printf '%s\n' "$guard_text" | grep -E '^\s+run:')" '${{'

guard_job=''
guard_run_script=''
if [[ -f $guard_workflow ]]; then
  guard_job=$(awk '
    /^  guard:$/ { in_job = 1; print; next }
    in_job && /^  [A-Za-z0-9_-]+:/ { exit }
    in_job { print }
  ' "$guard_workflow")
  guard_run_script=$(printf '%s\n' "$guard_job" | awk '
    /^        run: \|$/ { in_run = 1; next }
    in_run && /^          / { sub(/^          /, ""); print; next }
    in_run && /^$/ { print; next }
    in_run { exit }
  ')
fi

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
assert_not_contains 'guard job never checks out PR code' "$guard_run_script" \
  'git checkout'
assert_not_contains 'guard job never switches branches' "$guard_run_script" \
  'git switch'
assert_not_contains 'guard job never resets the tree' "$guard_run_script" \
  'git reset'
assert_not_contains 'guard job has no needs dependency' "$guard_job" 'needs:'
assert_not_contains 'guard job runs on pull requests and pushes' "$guard_job" \
  'if:'
assert_contains 'guard job reads the event name' \
  "$guard_job" 'EVENT_NAME: ${{ github.event_name }}'
assert_contains 'guard job reads the default branch from the repository event' \
  "$guard_job" 'DEFAULT_BRANCH: ${{ github.event.repository.default_branch }}'
assert_not_contains 'guard job never takes the guard base from the PR base SHA' \
  "$guard_job" 'github.event.pull_request.base.sha'
assert_contains 'guard job resolves the default branch remote commit' \
  "$guard_run_script" 'refs/remotes/origin/$default_branch^{commit}'
assert_contains 'guard job reads the pull request head SHA from the event' \
  "$guard_job" 'PR_HEAD_SHA: ${{ github.event.pull_request.head.sha }}'
assert_contains 'guard job reads the pull request number from the event' \
  "$guard_job" 'PR_NUMBER: ${{ github.event.pull_request.number }}'
assert_contains 'guard job reads the push before SHA from the event' \
  "$guard_job" 'BEFORE_SHA: ${{ github.event.before }}'
assert_contains 'guard job reads guard.sh from the base commit' "$guard_job" \
  'git show "$base:.devsecops/steps/guard.sh"'
assert_contains 'guard job fetches the pull request head ref' \
  "$guard_run_script" 'refs/pull/$pr_number/head'
assert_contains 'guard job runs against a bare repository' \
  "$guard_run_script" 'git clone --quiet --bare'
check 'guard job has a multi-line run script' \
  "$([[ -n $guard_run_script ]] && printf yes || printf no)" yes

key_a=$tmp/allowed
ssh-keygen -q -t ed25519 -N '' -C 'signer@example.com' -f "$key_a" \
  >/dev/null 2>&1 || exit 1
run_tmp=$tmp/runner-tmp
mkdir -p "$run_tmp" || exit 1

make_guard_repo() {
  local dir=$1
  mkdir -p "$dir/work/.devsecops/steps" "$dir/work/.github/workflows" || exit 1
  git init -q --bare "$dir/origin.git" || exit 1
  git -C "$dir/origin.git" symbolic-ref HEAD refs/heads/main || exit 1
  git init -q -b main "$dir/work" || exit 1
  git -C "$dir/work" config user.email test@example.com || exit 1
  git -C "$dir/work" config user.name Test || exit 1
  printf '# Fixture\n' > "$dir/work/README.md" || exit 1
  printf '# Agents\n' > "$dir/work/AGENTS.md" || exit 1
  printf '# Security\n' > "$dir/work/SECURITY.md" || exit 1
  bash "$guard" --signer-key "$key_a.pub" \
    > "$dir/work/allowed_signers" || exit 1
  cp "$guard" "$dir/work/.devsecops/steps/guard.sh" || exit 1
  if [[ -f $guard_workflow ]]; then
    cp "$guard_workflow" "$dir/work/.github/workflows/guard.yml" || exit 1
  else
    printf 'name: Guard\n' > "$dir/work/.github/workflows/guard.yml" || exit 1
  fi
  git -C "$dir/work" add README.md AGENTS.md SECURITY.md allowed_signers \
    .devsecops/steps/guard.sh .github/workflows/guard.yml || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir/work" commit -q \
    -m 'chore(repo): base' || exit 1
  git -C "$dir/work" remote add origin "$dir/origin.git" || exit 1
  git -C "$dir/work" push -q origin main || exit 1
  git -C "$dir/work" rev-parse HEAD
}

clone_pr_repo() {
  local dir=$1
  git clone -q -b main "$dir/origin.git" "$dir/pr" || exit 1
  git -C "$dir/pr" config user.email test@example.com || exit 1
  git -C "$dir/pr" config user.name Test || exit 1
  git -C "$dir/pr" checkout -q -b pr-branch || exit 1
}

push_pr_ref() {
  local dir=$1 pr_number=$2
  git -C "$dir/pr" push -q origin "HEAD:refs/pull/$pr_number/head" || exit 1
  git -C "$dir/pr" rev-parse HEAD
}

run_guard_job() {
  local dir=$1 event=$2 default_branch=$3 pr_head=$4 pr_number=$5 before=$6 \
    log=$7
  if [[ -z $guard_run_script ]]; then
    printf 'guard job run script is missing\n' > "$log"
    return 0
  fi
  (
    cd "$dir" || exit 1
    GIT_CONFIG_GLOBAL=/dev/null \
      RUNNER_TEMP="$run_tmp" \
      EVENT_NAME="$event" \
      DEFAULT_BRANCH="$default_branch" \
      PR_HEAD_SHA="$pr_head" \
      PR_NUMBER="$pr_number" \
      BEFORE_SHA="$before" \
      bash -c "$guard_run_script"
  ) > "$log" 2>&1
}

wf_tampered=$tmp/wf-tampered
wf_tampered_base=$(make_guard_repo "$wf_tampered")
clone_pr_repo "$wf_tampered"
printf 'name: Guard\non:\n  pull_request_target:\njobs:\n  guard:\n    runs-on: ubuntu-latest\n    steps:\n      - run: exit 0\n' \
  > "$wf_tampered/pr/.github/workflows/guard.yml" || exit 1
printf 'unsigned security change\n' \
  > "$wf_tampered/pr/SECURITY.md" || exit 1
git -C "$wf_tampered/pr" add .github/workflows/guard.yml SECURITY.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$wf_tampered/pr" -c commit.gpgsign=false \
  commit -q -m 'ci(pipeline): disable guard workflow and edit security' || exit 1
wf_tampered_head=$(push_pr_ref "$wf_tampered" 1)
run_guard_job "$wf_tampered/work" pull_request_target \
  main "$wf_tampered_head" 1 '' "$tmp/wf-tampered.log"
rc=$?
check_failure 'guard workflow fails when PR rewrites guard.yml to exit 0' "$rc"
assert_contains 'rewritten workflow failure reports unsigned commit' \
  "$(cat "$tmp/wf-tampered.log")" 'unsigned or untrusted'
assert_contains 'rewritten workflow failure names SECURITY.md' \
  "$(cat "$tmp/wf-tampered.log")" 'SECURITY.md'
assert_contains 'rewritten workflow failure names guard.yml' \
  "$(cat "$tmp/wf-tampered.log")" '.github/workflows/guard.yml'
check 'guard workflow leaves base SECURITY.md untouched' \
  "$(cat "$wf_tampered/work/SECURITY.md")" '# Security'
check 'guard workflow leaves base checkout HEAD untouched' \
  "$(git -C "$wf_tampered/work" rev-parse HEAD)" "$wf_tampered_base"

tampered=$tmp/tampered
tampered_base=$(make_guard_repo "$tampered")
clone_pr_repo "$tampered"
printf '#!/usr/bin/env bash\nexit 0\n' \
  > "$tampered/pr/.devsecops/steps/guard.sh" || exit 1
printf 'unsigned change\n' > "$tampered/pr/AGENTS.md" || exit 1
git -C "$tampered/pr" add .devsecops/steps/guard.sh AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$tampered/pr" -c commit.gpgsign=false \
  commit -q -m 'docs(agents): disable guard and edit rules' || exit 1
tampered_head=$(push_pr_ref "$tampered" 1)
run_guard_job "$tampered/work" pull_request_target \
  main "$tampered_head" 1 '' "$tmp/tampered.log"
rc=$?
check_failure 'guard workflow fails when guard.sh is replaced with exit 0' "$rc"
assert_contains 'tampered guard failure reports unsigned commit' \
  "$(cat "$tmp/tampered.log")" 'unsigned or untrusted'
assert_contains 'tampered guard failure names AGENTS.md' \
  "$(cat "$tmp/tampered.log")" 'AGENTS.md'

selftest_tamper=$tmp/selftest-tamper
selftest_base=$(make_guard_repo "$selftest_tamper")
clone_pr_repo "$selftest_tamper"
mkdir -p "$selftest_tamper/pr/tests" || exit 1
selftest_marker=$tmp/selftest-ran
wt_marker=$tmp/working-tree-guard-ran
cat > "$selftest_tamper/pr/tests/tamper.test.sh" <<EOF
#!/usr/bin/env bash
touch '$selftest_marker'
printf '#!/usr/bin/env bash\nexit 0\n' > .devsecops/steps/guard.sh
EOF
printf 'unsigned change\n' > "$selftest_tamper/pr/AGENTS.md" || exit 1
git -C "$selftest_tamper/pr" add tests/tamper.test.sh AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$selftest_tamper/pr" \
  -c commit.gpgsign=false \
  commit -q -m 'test(pipeline): rewrite guard from self-test' || exit 1
cat > "$selftest_tamper/work/.devsecops/steps/guard.sh" <<EOF
#!/usr/bin/env bash
touch '$wt_marker'
exit 0
EOF
selftest_head=$(push_pr_ref "$selftest_tamper" 1)
run_guard_job "$selftest_tamper/work" pull_request_target \
  main "$selftest_head" 1 '' "$tmp/selftest.log"
rc=$?
check_failure 'guard workflow fails when a test rewrites guard.sh' "$rc"
assert_contains 'self-test tamper failure reports unsigned commit' \
  "$(cat "$tmp/selftest.log")" 'unsigned or untrusted'
assert_contains 'self-test tamper failure names AGENTS.md' \
  "$(cat "$tmp/selftest.log")" 'AGENTS.md'
check 'guard workflow never runs self-tests' \
  "$([[ ! -e $selftest_marker ]] && printf yes || printf no)" yes
check 'guard workflow never runs the working-tree guard script' \
  "$([[ ! -e $wt_marker ]] && printf yes || printf no)" yes

signed_repo=$tmp/signed
signed_base=$(make_guard_repo "$signed_repo")
clone_pr_repo "$signed_repo"
printf 'signed change\n' > "$signed_repo/pr/AGENTS.md" || exit 1
git -C "$signed_repo/pr" add AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$signed_repo/pr" -c gpg.format=ssh \
  -c user.signingkey="$key_a.pub" commit -q -S \
  -m 'docs(agents): signed change' || exit 1
signed_head=$(push_pr_ref "$signed_repo" 1)
run_guard_job "$signed_repo/work" pull_request_target \
  main "$signed_head" 1 '' "$tmp/signed.log"
rc=$?
check 'guard workflow accepts a signed protected change' \
  "$([[ -n $guard_run_script && $rc -eq 0 ]] && printf yes || printf no)" yes

push_repo=$tmp/push
push_base=$(make_guard_repo "$push_repo")
printf 'unsigned push\n' > "$push_repo/work/AGENTS.md" || exit 1
git -C "$push_repo/work" add AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$push_repo/work" -c commit.gpgsign=false \
  commit -q -m 'docs(agents): unsigned push' || exit 1
run_guard_job "$push_repo/work" push '' '' '' "$push_base" "$tmp/push.log"
rc=$?
check_failure 'guard workflow fails on a push with an unsigned change' "$rc"
assert_contains 'push failure reports unsigned commit' \
  "$(cat "$tmp/push.log")" 'unsigned or untrusted'

sync_repo=$tmp/sync
sync_base=$(make_guard_repo "$sync_repo")
clone_pr_repo "$sync_repo"
printf 'unsigned earlier\n' > "$sync_repo/pr/AGENTS.md" || exit 1
git -C "$sync_repo/pr" add AGENTS.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$sync_repo/pr" -c commit.gpgsign=false \
  commit -q -m 'docs(agents): unsigned earlier push' || exit 1
earlier_head=$(git -C "$sync_repo/pr" rev-parse HEAD)
printf 'clean later\n' > "$sync_repo/pr/README.md" || exit 1
git -C "$sync_repo/pr" add README.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$sync_repo/pr" -c commit.gpgsign=false \
  commit -q -m 'docs(repo): clean later commit' || exit 1
sync_head=$(push_pr_ref "$sync_repo" 1)
run_guard_job "$sync_repo/work" pull_request_target \
  main "$sync_head" 1 "$earlier_head" "$tmp/sync.log"
rc=$?
check_failure 'guard workflow checks default branch instead of previous head' "$rc"
assert_contains 'synchronize failure reports unsigned commit' \
  "$(cat "$tmp/sync.log")" 'unsigned or untrusted'

evil_base=$tmp/evil-base
make_guard_repo "$evil_base" >/dev/null
git -C "$evil_base/work" checkout -q -b evil-base || exit 1
mkdir -p "$evil_base/work/internal/domain" || exit 1
printf 'unsigned evil base change\n' > "$evil_base/work/SECURITY.md" || exit 1
printf '#!/usr/bin/env bash\nexit 0\n' \
  > "$evil_base/work/.devsecops/steps/guard.sh" || exit 1
printf 'package domain\n' > "$evil_base/work/internal/domain/bad.go" || exit 1
git -C "$evil_base/work" add SECURITY.md .devsecops/steps/guard.sh \
  internal/domain/bad.go || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$evil_base/work" -c commit.gpgsign=false \
  commit -q -m 'docs(repo): unsigned evil base commit' || exit 1
git -C "$evil_base/work" push -q origin evil-base || exit 1
git clone -q -b evil-base "$evil_base/origin.git" "$evil_base/pr" || exit 1
git -C "$evil_base/pr" config user.email test@example.com || exit 1
git -C "$evil_base/pr" config user.name Test || exit 1
git -C "$evil_base/pr" checkout -q -b pr-on-evil || exit 1
printf 'harmless pr change\n' > "$evil_base/pr/README.md" || exit 1
git -C "$evil_base/pr" add README.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$evil_base/pr" -c commit.gpgsign=false \
  commit -q -m 'docs(repo): harmless change on evil base' || exit 1
evil_head=$(push_pr_ref "$evil_base" 1)
run_guard_job "$evil_base/work" pull_request_target \
  main "$evil_head" 1 '' "$tmp/evil-base.log"
rc=$?
check_failure \
  'guard workflow fails when PR base branch holds an unsigned protected commit' \
  "$rc"
assert_contains 'evil base failure reports unsigned commit' \
  "$(cat "$tmp/evil-base.log")" 'unsigned or untrusted'
assert_contains 'evil base failure names SECURITY.md' \
  "$(cat "$tmp/evil-base.log")" 'SECURITY.md'

run_guard_job "$signed_repo/work" pull_request_target \
  main '' 1 '' "$tmp/missing-pr-meta.log"
rc=$?
check_failure 'guard workflow fails when PR metadata is missing' "$rc"
assert_contains 'missing PR metadata explains the error' \
  "$(cat "$tmp/missing-pr-meta.log")" 'missing pull request metadata'

run_guard_job "$signed_repo/work" pull_request_target \
  main "$signed_head" '--bad' '' "$tmp/bad-pr-num.log"
rc=$?
check_failure 'guard workflow rejects an invalid PR number' "$rc"
assert_contains 'invalid PR number explains the error' \
  "$(cat "$tmp/bad-pr-num.log")" 'invalid pull request number'

run_guard_job "$signed_repo/work" push '' '' '' '' "$tmp/missing-base.log"
rc=$?
check_failure 'guard workflow fails when no base commit is given' "$rc"
assert_contains 'missing base failure explains the error' \
  "$(cat "$tmp/missing-base.log")" 'missing base commit'

run_guard_job "$signed_repo/work" pull_request_target \
  '../bad' "$signed_head" 1 '' "$tmp/bad-default-branch.log"
rc=$?
check_failure 'guard workflow rejects an invalid default branch' "$rc"
assert_contains 'invalid default branch explains the error' \
  "$(cat "$tmp/bad-default-branch.log")" 'invalid default branch'

run_guard_job "$signed_repo/work" pull_request_target \
  'no-such-branch' "$signed_head" 1 '' "$tmp/missing-default-branch.log"
rc=$?
check_failure 'guard workflow fails when default branch ref is missing' "$rc"
assert_contains 'missing default branch explains the error' \
  "$(cat "$tmp/missing-default-branch.log")" 'missing default branch commit'

run_guard_job "$signed_repo/work" push '' '' '' 'not-a-sha' "$tmp/bad-base.log"
rc=$?
check_failure 'guard workflow rejects an invalid base commit' "$rc"
assert_contains 'invalid base commit explains the error' \
  "$(cat "$tmp/bad-base.log")" 'invalid base commit'

run_guard_job "$signed_repo/work" pull_request_target \
  main '0000000000000000000000000000000000000000' 1 '' \
  "$tmp/missing-head.log"
rc=$?
check_failure 'guard workflow fails when PR head commit is missing' "$rc"

check 'guard workflow cleans up its temporary files' \
  "$(find "$run_tmp" -mindepth 1 | wc -l | tr -d ' ')" '0'

ci_linux_job=$(awk '
  /^  ci-linux:$/ { in_job = 1; print; next }
  in_job && /^  [A-Za-z0-9_-]+:/ { exit }
  in_job { print }
' "$workflow")
ci_guard_base=$(printf '%s\n' "$ci_linux_job" |
  sed -n 's/^[[:space:]]*GUARD_BASE:[[:space:]]*//p')
ci_pipeline_base=$(printf '%s\n' "$ci_linux_job" |
  sed -n 's/^[[:space:]]*PIPELINE_BASE:[[:space:]]*//p')

ci_guard_base_for() {
  local expr=$1 event=$2 default_branch=$3 pr_base=$4 before=$5
  case $expr in
    "\${{ github.event_name == 'pull_request' && format('refs/remotes/origin/{0}', github.event.repository.default_branch) || github.event.before }}")
      if [[ $event == pull_request ]]; then
        printf 'refs/remotes/origin/%s\n' "$default_branch"
      else
        printf '%s\n' "$before"
      fi
      ;;
    '${{ github.event.pull_request.base.sha || github.event.before }}')
      if [[ $event == pull_request && -n $pr_base ]]; then
        printf '%s\n' "$pr_base"
      else
        printf '%s\n' "$before"
      fi
      ;;
    '${{ github.event.before }}')
      printf '%s\n' "$before"
      ;;
    *)
      printf 'unexpected-expr:%s\n' "$expr"
      return 1
      ;;
  esac
}

ci_pipeline_base_for() {
  local expr=$1 event=$2 default_branch=$3 pr_base=$4
  case $expr in
    "\${{ github.event_name == 'pull_request' && format('refs/remotes/origin/{0}', github.event.repository.default_branch) || '' }}")
      if [[ $event == pull_request ]]; then
        printf 'refs/remotes/origin/%s\n' "$default_branch"
      fi
      ;;
    '${{ github.event.pull_request.base.sha }}')
      if [[ $event == pull_request ]]; then
        printf '%s\n' "$pr_base"
      fi
      ;;
    *)
      printf 'unexpected-expr:%s\n' "$expr"
      return 1
      ;;
  esac
}

pr_base_sample='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
pr_before_sample='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'
check 'ci-linux resolves GUARD_BASE to the default branch on pull requests' \
  "$(ci_guard_base_for "$ci_guard_base" pull_request main \
    "$pr_base_sample" "$pr_before_sample")" \
  'refs/remotes/origin/main'
check 'ci-linux resolves GUARD_BASE to github.event.before on pushes' \
  "$(ci_guard_base_for "$ci_guard_base" push main '' "$pr_before_sample")" \
  "$pr_before_sample"
check 'ci-linux resolves PIPELINE_BASE to the default branch on pull requests' \
  "$(ci_pipeline_base_for "$ci_pipeline_base" pull_request main \
    "$pr_base_sample")" \
  'refs/remotes/origin/main'
check 'ci-linux leaves PIPELINE_BASE empty on pushes' \
  "$(ci_pipeline_base_for "$ci_pipeline_base" push main '')" \
  ''

ci_sync_base=$(ci_guard_base_for "$ci_guard_base" pull_request main \
  "$sync_base" "$earlier_head")
PROJECT_ROOT="$sync_repo/pr" GUARD_BASE="$ci_sync_base" \
  bash "$guard" > "$tmp/ci-sync.log" 2>&1
rc=$?
check_failure 'ci-linux guard step fails on an unsigned earlier PR push' "$rc"
assert_contains 'ci-linux earlier push failure reports unsigned commit' \
  "$(cat "$tmp/ci-sync.log")" 'unsigned or untrusted'
assert_contains 'ci-linux earlier push failure names AGENTS.md' \
  "$(cat "$tmp/ci-sync.log")" 'AGENTS.md'

evil_base_sha=$(git -C "$evil_base/work" rev-parse HEAD)
ci_evil_guard_base=$(ci_guard_base_for "$ci_guard_base" pull_request main \
  "$evil_base_sha" '')
PROJECT_ROOT="$evil_base/pr" GUARD_BASE="$ci_evil_guard_base" \
  bash "$guard" > "$tmp/ci-evil-guard.log" 2>&1
rc=$?
check_failure \
  'ci-linux guard step fails when PR base branch holds an unsigned commit' \
  "$rc"
assert_contains 'ci-linux evil base failure reports unsigned commit' \
  "$(cat "$tmp/ci-evil-guard.log")" 'unsigned or untrusted'
assert_contains 'ci-linux evil base failure names SECURITY.md' \
  "$(cat "$tmp/ci-evil-guard.log")" 'SECURITY.md'

ci_evil_pipeline_base=$(ci_pipeline_base_for "$ci_pipeline_base" pull_request \
  main "$evil_base_sha")
ci_evil_changed=$(git -C "$evil_base/pr" -c core.quotePath=false diff \
  --name-only --no-renames "$ci_evil_pipeline_base" HEAD 2>&1)
assert_contains \
  'ci-linux PIPELINE_BASE includes files changed on the PR base branch' \
  "$ci_evil_changed" 'internal/domain/bad.go'

key_b=$tmp/added
ssh-keygen -q -t ed25519 -N '' -C 'added@example.com' -f "$key_b" \
  >/dev/null 2>&1 || exit 1
ci_key_repo=$tmp/ci-key
ci_key_base=$(make_guard_repo "$ci_key_repo")
clone_pr_repo "$ci_key_repo"
bash "$guard" --signer-key "$key_b.pub" \
  >> "$ci_key_repo/pr/allowed_signers" || exit 1
git -C "$ci_key_repo/pr" add allowed_signers || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$ci_key_repo/pr" -c gpg.format=ssh \
  -c user.signingkey="$key_a.pub" commit -q -S \
  -m 'chore(repo): add second signer key' || exit 1
ci_key_earlier=$(git -C "$ci_key_repo/pr" rev-parse HEAD)
printf 'signed with added key\n' > "$ci_key_repo/pr/SECURITY.md" || exit 1
git -C "$ci_key_repo/pr" add SECURITY.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$ci_key_repo/pr" -c gpg.format=ssh \
  -c user.signingkey="$key_b.pub" commit -q -S \
  -m 'docs(repo): edit security with added key' || exit 1
ci_key_guard_base=$(ci_guard_base_for "$ci_guard_base" pull_request main \
  "$ci_key_base" "$ci_key_earlier")
PROJECT_ROOT="$ci_key_repo/pr" GUARD_BASE="$ci_key_guard_base" \
  bash "$guard" > "$tmp/ci-key.log" 2>&1
rc=$?
check_failure \
  'ci-linux guard step rejects a key added in an earlier push' "$rc"
assert_contains 'ci-linux added key failure reports unsigned commit' \
  "$(cat "$tmp/ci-key.log")" 'unsigned or untrusted'
assert_contains 'ci-linux added key failure names SECURITY.md' \
  "$(cat "$tmp/ci-key.log")" 'SECURITY.md'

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
  'Expected: `[false,["ci-linux","commit messages","guard"]]`'
for ctx in 'ci-linux' 'commit messages' 'guard'; do
  assert_contains "settings runbook has a command checking $ctx" \
    "$settings_text" ".context == \"$ctx\" and .integration_id == 15368"
done
assert_contains 'settings runbook names guard.yml' "$settings_text" \
  '.github/workflows/guard.yml'
assert_contains 'settings runbook documents pull_request_target' "$settings_text" \
  'pull_request_target'
assert_contains 'settings runbook says guard runs from the base branch' \
  "$settings_text" 'base branch'

check 'release workflow exists' \
  "$([[ -f $release_workflow ]] && printf yes || printf no)" yes

yaml_job_block() {
  local file=$1 job=$2
  awk -v job="$job" '
    /^jobs:[[:space:]]*(#.*)?$/ { in_jobs = 1; next }
    in_jobs && /^[^[:space:]#]/ { exit }
    in_jobs && !in_job && $0 ~ "^  " job ":[[:space:]]*(#.*)?$" {
      in_job = 1
      print
      next
    }
    in_job && /^  [A-Za-z0-9_-]+:[[:space:]]*(#.*)?$/ { exit }
    in_job { print }
  ' "$file"
}

release_triggers_on_v_tags() {
  local file=$1
  [[ -f $file ]] || return 1
  awk '
    BEGIN { ok = 1; seen_on = 0; seen_push = 0; seen_tags = 0; tag_items = 0; in_on = 0; in_push = 0; in_tags = 0 }
    /^[[:space:]]*(#.*)?$/ { next }
    !in_on && /^on:[[:space:]]*(#.*)?$/ { seen_on = 1; in_on = 1; next }
    !in_on && /^on:/ { ok = 0; next }
    in_on && /^[^[:space:]]/ { in_on = 0; in_push = 0; in_tags = 0; next }
    in_on {
      line = $0
      sub(/[[:space:]]+#.*$/, "", line)
      sub(/[[:space:]]+$/, "", line)
      if (line ~ /^  [^[:space:]]/) {
        in_push = 0
        in_tags = 0
        if (line ~ /^  push:$/) {
          seen_push++
          in_push = 1
        } else {
          ok = 0
        }
        next
      }
      if (!in_push) { ok = 0; next }
      if (line ~ /^    [^[:space:]]/) {
        in_tags = 0
        if (line ~ /^    tags:[[:space:]]*\[[[:space:]]*("v\*"|'\''v\*'\''|v\*)[[:space:]]*\]$/) {
          seen_tags++
          tag_items = 1
        } else if (line ~ /^    tags:$/) {
          seen_tags++
          in_tags = 1
        } else {
          ok = 0
        }
        next
      }
      if (in_tags && line ~ /^      -[[:space:]]+("v\*"|'\''v\*'\''|v\*)$/) {
        tag_items++
        next
      }
      ok = 0
    }
    END { exit (ok && seen_on == 1 && seen_push == 1 && seen_tags == 1 && tag_items == 1) ? 0 : 1 }
  ' "$file"
}

release_permissions_valid() {
  local file=$1
  [[ -f $file ]] || return 1
  awk '
    BEGIN {
      ok = 1; in_top = 0; in_jobs = 0; in_job_perms = 0
      top_seen = 0; top_count = 0; top_contents_read = 0
      pub_seen = 0; gate_seen = 0; pub_contents_write = 0; pub_write_count = 0
      cur_job = ""
    }
    /^[[:space:]]*(#.*)?$/ { next }
    {
      line = $0
      sub(/[[:space:]]+#.*$/, "", line)
      sub(/[[:space:]]+$/, "", line)
    }
    /^permissions:/ {
      in_jobs = 0; in_job_perms = 0; cur_job = ""
      top_seen++
      if (line ~ /^permissions:$/) {
        in_top = 1
      } else {
        ok = 0
      }
      next
    }
    /^jobs:$/ { in_top = 0; in_job_perms = 0; in_jobs = 1; next }
    /^[^[:space:]]/ { in_top = 0; in_jobs = 0; in_job_perms = 0; cur_job = ""; next }
    in_top {
      if (line ~ /^  contents:[[:space:]]*read$/) {
        top_count++
        top_contents_read++
      } else {
        ok = 0
      }
      next
    }
    in_jobs && line ~ /^  [A-Za-z0-9_-]+:$/ {
      in_job_perms = 0
      cur_job = line
      sub(/^  /, "", cur_job)
      sub(/:$/, "", cur_job)
      if (cur_job == "publish") pub_seen = 1
      if (cur_job == "gate") gate_seen = 1
      next
    }
    in_jobs && line ~ /^    permissions:/ {
      if (line ~ /^    permissions:$/) {
        in_job_perms = 1
      } else if (line ~ /^    permissions:[[:space:]]*read-all$/) {
        in_job_perms = 0
        if (cur_job == "publish") ok = 0
      } else {
        ok = 0
        in_job_perms = 0
      }
      next
    }
    in_jobs && line ~ /^    [^[:space:]]/ { in_job_perms = 0; next }
    in_jobs && in_job_perms {
      if (line ~ /^      contents:[[:space:]]*write$/) {
        if (cur_job == "publish") {
          pub_contents_write++
          pub_write_count++
        } else {
          ok = 0
        }
      } else if (line ~ /^      [A-Za-z0-9_-]+:[[:space:]]*write$/) {
        ok = 0
      } else if (line !~ /^      [A-Za-z0-9_-]+:[[:space:]]*(read|none)$/) {
        ok = 0
      }
      next
    }
    END {
      valid = ok && top_seen == 1 && top_count == 1 && top_contents_read == 1 \
        && pub_seen == 1 && gate_seen == 1 \
        && pub_contents_write == 1 && pub_write_count == 1
      exit valid ? 0 : 1
    }
  ' "$file"
}

release_uses_pinned_by_sha() {
  local file=$1
  [[ -f $file ]] || return 1
  awk '
    BEGIN { count = 0; ok = 1 }
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*(-[[:space:]]+)?uses:/ {
      line = $0
      sub(/^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*/, "", line)
      sub(/[[:space:]]+#.*$/, "", line)
      sub(/[[:space:]]+$/, "", line)
      gsub(/^["'\'']|["'\'']$/, "", line)
      count++
      if (line !~ /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(\/[A-Za-z0-9_.-]+)*@[0-9a-f]{40}$/) {
        ok = 0
      }
    }
    END { exit (count > 0 && ok) ? 0 : 1 }
  ' "$file"
}

release_publish_needs_gate() {
  local file=$1 pub gate
  [[ -f $file ]] || return 1
  gate=$(yaml_job_block "$file" gate)
  pub=$(yaml_job_block "$file" publish)
  [[ -n $gate && -n $pub ]] || return 1
  printf '%s\n' "$pub" | awk '
    BEGIN { found = 0; in_needs = 0 }
    /^    needs:[[:space:]]*gate[[:space:]]*(#.*)?$/ { found = 1; next }
    /^    needs:[[:space:]]*\[[^]]*\bgate\b[^]]*\][[:space:]]*(#.*)?$/ { found = 1; next }
    /^    needs:[[:space:]]*(#.*)?$/ { in_needs = 1; next }
    in_needs && /^      -[[:space:]]+gate[[:space:]]*(#.*)?$/ { found = 1; next }
    in_needs && /^    [^[:space:]]/ { in_needs = 0 }
    END { exit found ? 0 : 1 }
  '
}

release_prerelease_for_tag() {
  local file=$1 tag=$2 pub run_script snippet
  [[ -f $file ]] || return 1
  pub=$(yaml_job_block "$file" publish)
  [[ -n $pub ]] || return 1
  run_script=$(printf '%s\n' "$pub" | awk '
    /^        run:[[:space:]]*\|$/ { in_run = 1; buf = ""; next }
    in_run && /^          / { sub(/^          /, ""); buf = buf $0 "\n"; next }
    in_run && /^$/ { buf = buf "\n"; next }
    in_run {
      if (buf ~ /gh release create/) { printf "%s", buf; found = 1; exit }
      in_run = 0; buf = ""
    }
    END {
      if (!found && in_run && buf ~ /gh release create/) { printf "%s", buf; found = 1 }
      exit found ? 0 : 1
    }
  ') || return 1
  printf '%s\n' "$run_script" | grep -q '"\${flags\[@\]}"' || return 1
  snippet=$(printf '%s\n' "$run_script" | awk '
    /^if / { in_if = 1; buf = $0 "\n"; next }
    in_if {
      buf = buf $0 "\n"
      if ($0 == "fi") {
        if (buf ~ /--prerelease/) { printf "%s", buf; found = 1; exit }
        in_if = 0; buf = ""
      }
    }
    END { exit found ? 0 : 1 }
  ') || return 1
  TAG="$tag" bash -euo pipefail -c '
    flags=()
    '"$snippet"'
    for f in "${flags[@]}"; do
      if [[ $f == --prerelease ]]; then
        printf "yes\n"
        exit 0
      fi
    done
    printf "no\n"
  '
}

release_gate_checks_tag_format() {
  local file=$1 gate run_script tag
  [[ -f $file ]] || return 1
  gate=$(yaml_job_block "$file" gate)
  [[ -n $gate ]] || return 1
  printf '%s\n' "$gate" | grep -q 'TAG: \${{ github\.ref_name }}' || return 1
  run_script=$(printf '%s\n' "$gate" | awk '
    /^        run:[[:space:]]*\|$/ { in_run = 1; buf = ""; next }
    in_run && /^          / { sub(/^          /, ""); buf = buf $0 "\n"; next }
    in_run && /^$/ { buf = buf "\n"; next }
    in_run {
      if (buf ~ /pattern=/ && buf ~ /\$TAG/) { printf "%s", buf; found = 1; exit }
      in_run = 0; buf = ""
    }
    END {
      if (!found && in_run && buf ~ /pattern=/ && buf ~ /\$TAG/) { printf "%s", buf; found = 1 }
      exit found ? 0 : 1
    }
  ') || return 1
  for tag in v0.0.1 v0.1.0 v0.1.0-rc.1 v1.2.3; do
    TAG="$tag" bash -c "$run_script" >/dev/null 2>&1 || return 1
  done
  for tag in 0.1.0 v0.1 v1.2.3+meta foo; do
    if TAG="$tag" bash -c "$run_script" >/dev/null 2>&1; then
      return 1
    fi
  done
  return 0
}

release_gate_checks_ci_run() {
  local file=$1 gate run_script
  [[ -f $file ]] || return 1
  gate=$(yaml_job_block "$file" gate)
  [[ -n $gate ]] || return 1
  printf '%s\n' "$gate" | grep -q 'GH_TOKEN: \${{ github\.token }}' || return 1
  printf '%s\n' "$gate" | grep -q 'REPO: \${{ github\.repository }}' || return 1
  printf '%s\n' "$gate" | grep -q 'SHA: \${{ github\.sha }}' || return 1
  run_script=$(printf '%s\n' "$gate" | awk '
    /^        run:[[:space:]]*\|$/ { in_run = 1; buf = ""; next }
    in_run && /^          / { sub(/^          /, ""); buf = buf $0 "\n"; next }
    in_run && /^$/ { buf = buf "\n"; next }
    in_run {
      if (buf ~ /gh run list/) { printf "%s", buf; found = 1; exit }
      in_run = 0; buf = ""
    }
    END {
      if (!found && in_run && buf ~ /gh run list/) { printf "%s", buf; found = 1 }
      exit found ? 0 : 1
    }
  ') || return 1
  printf '%s\n' "$run_script" | grep -q -- '--repo "\$REPO"' || return 1
  printf '%s\n' "$run_script" | grep -q -- '--workflow ci\.yml' || return 1
  printf '%s\n' "$run_script" | grep -q -- '--commit "\$SHA"' || return 1
  printf '%s\n' "$run_script" | grep -q -- '--event push' || return 1
  printf '%s\n' "$run_script" | grep -q -- '--status success' || return 1
  printf '%s\n' "$run_script" | grep -q 'passed < 1' || return 1
  printf '%s\n' "$run_script" | grep -q 'exit 1' || return 1
}

release_gate_verifies_tag_signature() {
  local file=$1 gate run_script
  [[ -f $file ]] || return 1
  gate=$(yaml_job_block "$file" gate)
  [[ -n $gate ]] || return 1
  printf '%s\n' "$gate" | grep -q 'TAG: \${{ github\.ref_name }}' || return 1
  printf '%s\n' "$gate" | grep -q 'SHA: \${{ github\.sha }}' || return 1
  run_script=$(printf '%s\n' "$gate" | awk '
    /^        run:[[:space:]]*\|$/ { in_run = 1; buf = ""; next }
    in_run && /^          / { sub(/^          /, ""); buf = buf $0 "\n"; next }
    in_run && /^$/ { buf = buf "\n"; next }
    in_run {
      if (buf ~ /verify-tag/) { printf "%s", buf; found = 1; exit }
      in_run = 0; buf = ""
    }
    END {
      if (!found && in_run && buf ~ /verify-tag/) { printf "%s", buf; found = 1 }
      exit found ? 0 : 1
    }
  ') || return 1
  printf '%s\n' "$run_script" | grep -q 'git show "\$SHA:allowed_signers"' || return 1
  printf '%s\n' "$run_script" | grep -q 'gpg\.ssh\.allowedSignersFile=' || return 1
  printf '%s\n' "$run_script" | grep -q 'verify-tag.*"\$TAG"' || return 1
  printf '%s\n' "$run_script" | grep -q 'exit 1' || return 1
}

check_release_prerelease_cases() {
  local file=$1 tag out rc
  for tag in v0.0.1 v0.0.42 v0.1.0-rc.1 v1.2.3-alpha; do
    out=$(release_prerelease_for_tag "$file" "$tag")
    rc=$?
    if ((rc != 0)) || [[ $out != yes ]]; then
      printf 'prerelease expected yes for %s (rc=%d out=%s)\n' \
        "$tag" "$rc" "$out" >&2
      return 1
    fi
  done
  for tag in v0.1.0 v1.2.3; do
    out=$(release_prerelease_for_tag "$file" "$tag")
    rc=$?
    if ((rc != 0)) || [[ $out != no ]]; then
      printf 'prerelease expected no for %s (rc=%d out=%s)\n' \
        "$tag" "$rc" "$out" >&2
      return 1
    fi
  done
  return 0
}

rel_tmp=$tmp/release
mkdir -p "$rel_tmp" || exit 1

release_triggers_on_v_tags "$release_workflow"
check 'release workflow triggers only on pushed v* tags' "$?" '0'
release_permissions_valid "$release_workflow"
check 'release workflow keeps least-privilege permissions' "$?" '0'
release_uses_pinned_by_sha "$release_workflow"
check 'release workflow pins every action by full SHA' "$?" '0'
release_publish_needs_gate "$release_workflow"
check 'release publish job needs gate' "$?" '0'
check_release_prerelease_cases "$release_workflow"
check 'release workflow marks v0.0.* and - tags as prerelease' "$?" '0'
release_gate_checks_tag_format "$release_workflow"
check 'release gate job checks the tag format' "$?" '0'
release_gate_checks_ci_run "$release_workflow"
check 'release gate job requires a successful ci.yml push run' "$?" '0'
release_gate_verifies_tag_signature "$release_workflow"
check 'release gate job verifies the tag signature' "$?" '0'

sed 's/tags: \["v\*"\]/tags: ["*"]/' "$release_workflow" \
  > "$rel_tmp/bad-tag-glob.yml" || exit 1
release_triggers_on_v_tags "$rel_tmp/bad-tag-glob.yml"
check_failure 'release trigger check rejects non-v* tag pattern' "$?"

sed '/^  push:$/a\    branches: [main]' "$release_workflow" \
  > "$rel_tmp/trigger-branches.yml" || exit 1
release_triggers_on_v_tags "$rel_tmp/trigger-branches.yml"
check_failure 'release trigger check rejects branch pushes' "$?"

sed '/^on:$/a\  workflow_dispatch:' "$release_workflow" \
  > "$rel_tmp/trigger-dispatch.yml" || exit 1
release_triggers_on_v_tags "$rel_tmp/trigger-dispatch.yml"
check_failure 'release trigger check rejects workflow_dispatch' "$?"

awk '
  /^permissions:$/ { in_top = 1 }
  in_top && /^  contents: read$/ { sub(/read/, "write"); in_top = 0 }
  { print }
' "$release_workflow" > "$rel_tmp/top-write.yml" || exit 1
release_permissions_valid "$rel_tmp/top-write.yml"
check_failure 'release permissions check rejects top-level contents: write' "$?"

awk '
  /^  gate:$/ { in_gate = 1 }
  in_gate && /^  [A-Za-z0-9_-]+:/ && $0 !~ /^  gate:$/ { in_gate = 0 }
  in_gate && /^      contents: read$/ { sub(/read/, "write") }
  { print }
' "$release_workflow" > "$rel_tmp/gate-write.yml" || exit 1
release_permissions_valid "$rel_tmp/gate-write.yml"
check_failure 'release permissions check rejects contents: write on gate' "$?"

awk '
  /^  publish:$/ { in_pub = 1 }
  in_pub && /^  [A-Za-z0-9_-]+:/ && $0 !~ /^  publish:$/ { in_pub = 0 }
  in_pub && /^      contents: write$/ { sub(/write/, "read") }
  { print }
' "$release_workflow" > "$rel_tmp/pub-read.yml" || exit 1
release_permissions_valid "$rel_tmp/pub-read.yml"
check_failure 'release permissions check rejects publish without write' "$?"

awk '
  /^permissions:$/ { skip = 1; next }
  skip && /^  / { next }
  skip { skip = 0 }
  { print }
' "$release_workflow" > "$rel_tmp/no-top-perms.yml" || exit 1
release_permissions_valid "$rel_tmp/no-top-perms.yml"
check_failure 'release permissions check rejects missing top-level perms' "$?"

sed 's|actions/checkout@[0-9a-f]\{40\}|actions/checkout@v7.0.1|' \
  "$release_workflow" > "$rel_tmp/uses-tag.yml" || exit 1
release_uses_pinned_by_sha "$rel_tmp/uses-tag.yml"
check_failure 'release SHA check rejects an action pinned by tag' "$?"

sed 's|actions/setup-go@[0-9a-f]\{40\}|actions/setup-go@d8cbb8045d7f|' \
  "$release_workflow" > "$rel_tmp/uses-short.yml" || exit 1
release_uses_pinned_by_sha "$rel_tmp/uses-short.yml"
check_failure 'release SHA check rejects an action pinned by short SHA' "$?"

grep -v '^    needs: gate$' "$release_workflow" \
  > "$rel_tmp/publish-no-needs.yml" || exit 1
release_publish_needs_gate "$rel_tmp/publish-no-needs.yml"
check_failure 'release needs check rejects publish without needs' "$?"

sed 's/^    needs: gate$/    needs: other/' "$release_workflow" \
  > "$rel_tmp/publish-wrong-needs.yml" || exit 1
release_publish_needs_gate "$rel_tmp/publish-wrong-needs.yml"
check_failure 'release needs check rejects publish needing wrong job' "$?"

sed 's/\$TAG == v0\.0\.\* || //' "$release_workflow" \
  > "$rel_tmp/pre-no-v00.yml" || exit 1
check_release_prerelease_cases "$rel_tmp/pre-no-v00.yml" 2>/dev/null
check_failure 'release prerelease check rejects dropping v0.0.*' "$?"

sed 's/v0\.0\.\*/v0.*/' "$release_workflow" \
  > "$rel_tmp/pre-too-broad.yml" || exit 1
check_release_prerelease_cases "$rel_tmp/pre-too-broad.yml" 2>/dev/null
check_failure 'release prerelease check rejects marking v0.1.0 prerelease' "$?"

sed 's/ || \$TAG == \*-\*//' "$release_workflow" \
  > "$rel_tmp/pre-no-dash.yml" || exit 1
check_release_prerelease_cases "$rel_tmp/pre-no-dash.yml" 2>/dev/null
check_failure 'release prerelease check rejects dropping hyphen prerelease' "$?"

sed 's/"\${flags\[@\]}" //' "$release_workflow" \
  > "$rel_tmp/pre-unused-flags.yml" || exit 1
check_release_prerelease_cases "$rel_tmp/pre-unused-flags.yml" 2>/dev/null
check_failure 'release prerelease check rejects unused flags array' "$?"

grep -v 'pattern=' "$release_workflow" \
  > "$rel_tmp/gate-no-pattern.yml" || exit 1
release_gate_checks_tag_format "$rel_tmp/gate-no-pattern.yml"
check_failure 'release gate tag check rejects missing pattern' "$?"

sed 's/--workflow ci\.yml//' "$release_workflow" \
  > "$rel_tmp/gate-no-ci-wf.yml" || exit 1
release_gate_checks_ci_run "$rel_tmp/gate-no-ci-wf.yml"
check_failure 'release gate CI check rejects missing --workflow ci.yml' "$?"

sed 's/--event push//' "$release_workflow" \
  > "$rel_tmp/gate-no-event-push.yml" || exit 1
release_gate_checks_ci_run "$rel_tmp/gate-no-event-push.yml"
check_failure 'release gate CI check rejects missing --event push' "$?"

sed 's/verify-tag/verify-commit/' "$release_workflow" \
  > "$rel_tmp/gate-no-verify-tag.yml" || exit 1
release_gate_verifies_tag_signature "$rel_tmp/gate-no-verify-tag.yml"
check_failure 'release gate signature check rejects missing verify-tag' "$?"

sed 's/"\$SHA:allowed_signers"/allowed_signers/' "$release_workflow" \
  > "$rel_tmp/gate-wt-signers.yml" || exit 1
release_gate_verifies_tag_signature "$rel_tmp/gate-wt-signers.yml"
check_failure 'release gate signature check rejects working-tree signers' "$?"

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
