#!/usr/bin/env bash
# Self-tests for normal and bare clones with one git worktree per agent:
# normal clones resolve origin/main and run hooks/guard without make install;
# bare clones get remote.origin.fetch from make install only when missing,
# git fetch origin creates origin/main, hooks run against each worktree, and
# guard resolves its base or explains how to create origin/main.
set -u -o pipefail
LC_ALL=C
export LC_ALL
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GUARD_BASE GITHUB_BASE_REF

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
makefile=$root/Makefile
guard_step=$root/.devsecops/steps/guard.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-worktrees.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1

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
  if [[ $actual -ne 0 ]]; then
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

key=$tmp/signer
ssh-keygen -q -t ed25519 -N '' -C 'signer@example.com' -f "$key" \
  >/dev/null 2>&1 || exit 1

origin=$tmp/origin
mkdir -p "$origin/hooks" "$origin/.devsecops/steps" "$origin/config" || exit 1
git init -q -b main "$origin" || exit 1
git -C "$origin" config user.email test@example.com || exit 1
git -C "$origin" config user.name Test || exit 1

cp "$makefile" "$origin/Makefile" || exit 1
for hook in commit-msg pre-commit pre-push post-commit; do
  install -m 755 "$root/hooks/$hook" "$origin/hooks/$hook" || exit 1
done
install -m 644 "$root/.devsecops/engine.sh" "$origin/.devsecops/engine.sh" \
  || exit 1
install -m 644 "$root/.devsecops/logging.sh" "$origin/.devsecops/logging.sh" \
  || exit 1
install -m 755 "$guard_step" "$origin/.devsecops/steps/guard.sh" || exit 1
install -m 644 "$root/config/commit-scopes.txt" \
  "$origin/config/commit-scopes.txt" || exit 1

cat > "$origin/.devsecops/install-tools.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod 755 "$origin/.devsecops/install-tools.sh" || exit 1

cat > "$origin/.devsecops/runner.sh" <<'EOF'
#!/usr/bin/env bash
set -u -o pipefail
MODE=${1:-}
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
export PROJECT_ROOT
export RUNNER_MODE=$MODE
if [[ -n ${FIXTURE_LOG:-} ]]; then
  printf 'mode=%s pwd=%s root=%s\n' "$MODE" "$PWD" "$PROJECT_ROOT" \
    >> "$FIXTURE_LOG"
fi
if [[ $MODE == pre-push ]]; then
  exec bash "$SCRIPT_DIR/steps/guard.sh"
fi
exit 0
EOF
chmod 755 "$origin/.devsecops/runner.sh" || exit 1

bash "$guard_step" --signer-key "$key.pub" > "$origin/allowed_signers" \
  || exit 1
printf '# Fixture\n' > "$origin/README.md" || exit 1
printf '# Rules\n' > "$origin/AGENTS.md" || exit 1

git -C "$origin" add -A || exit 1
git -C "$origin" commit -q -m 'chore(docs): initial fixture' || exit 1
origin_main=$(git -C "$origin" rev-parse main) || exit 1

normal=$tmp/normal
git clone -q "$origin" "$normal" || exit 1
git -C "$normal" config core.hooksPath hooks || exit 1

nwt1=$tmp/nwt-1
nwt2=$tmp/nwt-2
git -C "$normal" worktree add -q --no-track -b normal-1 "$nwt1" origin/main \
  || exit 1
git -C "$normal" worktree add -q --no-track -b normal-2 "$nwt2" origin/main \
  || exit 1
for wt in "$nwt1" "$nwt2"; do
  git -C "$wt" config user.email test@example.com || exit 1
  git -C "$wt" config user.name Test || exit 1
done

for pair in "nwt1:$nwt1" "nwt2:$nwt2"; do
  name=${pair%%:*}
  wt=${pair#*:}
  check "$name resolves origin/main without make install" \
    "$(git -C "$wt" rev-parse --verify origin/main 2>/dev/null || true)" \
    "$origin_main"
done

nlog1=$tmp/nwt1.hooks.log
nlog2=$tmp/nwt2.hooks.log
printf 'update in nwt1\n' >> "$nwt1/README.md" || exit 1
git -C "$nwt1" add README.md || exit 1
FIXTURE_LOG="$nlog1" git -C "$nwt1" commit -q -m 'docs(docs): update readme' \
  >"$tmp/nwt1.commit.log" 2>&1
check 'commit in nwt1 succeeds' "$?" '0'
assert_contains 'pre-commit ran in nwt1' "$(cat "$nlog1" 2>/dev/null || true)" \
  "mode=pre-commit pwd=$nwt1 root=$nwt1"

printf 'unsigned edit\n' >> "$nwt2/AGENTS.md" || exit 1
git -C "$nwt2" add AGENTS.md || exit 1
FIXTURE_LOG="$nlog2" git -C "$nwt2" commit -q -m 'docs(agents): edit rules' \
  >"$tmp/nwt2.commit.log" 2>&1
check 'commit in nwt2 completes (post-commit warns only)' "$?" '0'
assert_contains 'pre-commit ran in nwt2' "$(cat "$nlog2" 2>/dev/null || true)" \
  "mode=pre-commit pwd=$nwt2 root=$nwt2"
assert_contains 'post-commit warns on unsigned protected edit in nwt2' \
  "$(cat "$tmp/nwt2.commit.log")" '[FAIL] post-commit:'

nwt1_guard=$(PROJECT_ROOT="$nwt1" bash "$guard_step" 2>&1)
check 'guard passes for clean nwt1 against origin/main' "$?" '0'
assert_contains 'guard reports protected changes are signed in nwt1' \
  "$nwt1_guard" 'protected changes are signed'

nwt2_guard=$(PROJECT_ROOT="$nwt2" bash "$guard_step" 2>&1)
nwt2_guard_rc=$?
check_failure 'guard fails for unsigned protected edit in nwt2' "$nwt2_guard_rc"
assert_contains 'guard names AGENTS.md in nwt2' "$nwt2_guard" 'AGENTS.md'

FIXTURE_LOG="$nlog1" git -C "$nwt1" push -q origin HEAD:refs/heads/normal-1 \
  >"$tmp/nwt1.push.log" 2>&1
check 'pre-push allows clean push from nwt1' "$?" '0'
assert_contains 'pre-push ran in nwt1' "$(cat "$nlog1" 2>/dev/null || true)" \
  "mode=pre-push pwd=$nwt1 root=$nwt1"

FIXTURE_LOG="$nlog2" git -C "$nwt2" push -q origin HEAD:refs/heads/normal-2 \
  >"$tmp/nwt2.push.log" 2>&1
nwt2_push_rc=$?
check_failure 'pre-push blocks unsigned protected push from nwt2' "$nwt2_push_rc"
assert_contains 'pre-push ran in nwt2' "$(cat "$nlog2" 2>/dev/null || true)" \
  "mode=pre-push pwd=$nwt2 root=$nwt2"
assert_contains 'pre-push in nwt2 reports guard failure' \
  "$(cat "$tmp/nwt2.push.log")" 'unsigned or untrusted'

check 'nwt1 stayed on normal-1' \
  "$(git -C "$nwt1" symbolic-ref --short HEAD)" 'normal-1'
check 'nwt2 stayed on normal-2' \
  "$(git -C "$nwt2" symbolic-ref --short HEAD)" 'normal-2'

bare=$tmp/repo.git
git clone -q --bare "$origin" "$bare" || exit 1

wt1=$tmp/wt-1
wt2=$tmp/wt-2
git -C "$bare" worktree add -q --no-track -b issue-1 "$wt1" main || exit 1
git -C "$bare" worktree add -q --no-track -b issue-2 "$wt2" main || exit 1
for wt in "$wt1" "$wt2"; do
  git -C "$wt" config user.email test@example.com || exit 1
  git -C "$wt" config user.name Test || exit 1
done

no_base_out=$(PROJECT_ROOT="$wt1" bash "$guard_step" 2>&1)
no_base_rc=$?
check_failure 'guard fails when no base resolves' "$no_base_rc"
assert_contains 'guard error names origin/main' "$no_base_out" 'origin/main'
assert_contains 'guard error tells how to set fetch refspec' \
  "$no_base_out" 'remote.origin.fetch'
assert_contains 'guard error tells how to fetch origin' \
  "$no_base_out" 'git fetch origin'

install_out=$(make -C "$wt1" install 2>&1)
check 'make install succeeds in worktree 1' "$?" '0'
if [[ -n $install_out ]]; then
  printf '    %s\n' "$install_out"
fi

want_refspec='+refs/heads/*:refs/remotes/origin/*'
for pair in "wt1:$wt1" "wt2:$wt2"; do
  name=${pair%%:*}
  wt=${pair#*:}
  check "$name has remote.origin.fetch refspec" \
    "$(git -C "$wt" config --get remote.origin.fetch 2>/dev/null || true)" \
    "$want_refspec"
  check "$name has core.hooksPath hooks" \
    "$(git -C "$wt" config --get core.hooksPath 2>/dev/null || true)" \
    'hooks'
done

git -C "$wt1" fetch -q origin 2>"$tmp/fetch.err"
check 'git fetch origin succeeds in worktree 1' "$?" '0'

for pair in "wt1:$wt1" "wt2:$wt2"; do
  name=${pair%%:*}
  wt=${pair#*:}
  check "$name resolves origin/main" \
    "$(git -C "$wt" rev-parse --verify origin/main 2>/dev/null || true)" \
    "$origin_main"
done

custom=$tmp/custom
mkdir -p "$custom/.devsecops" || exit 1
git init -q -b main "$custom" || exit 1
git -C "$custom" remote add origin "$origin" || exit 1
custom_refspec='+refs/heads/main:refs/remotes/origin/main'
git -C "$custom" config remote.origin.fetch "$custom_refspec" || exit 1
cp "$makefile" "$custom/Makefile" || exit 1
cat > "$custom/.devsecops/install-tools.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod 755 "$custom/.devsecops/install-tools.sh" || exit 1
make -C "$custom" install >/dev/null 2>&1
check 'make install succeeds with custom fetch refspec' "$?" '0'
check 'make install preserves existing fetch refspec' \
  "$(git -C "$custom" config --get remote.origin.fetch 2>/dev/null || true)" \
  "$custom_refspec"

no_remote=$tmp/no-remote
mkdir -p "$no_remote/.devsecops" || exit 1
git init -q -b main "$no_remote" || exit 1
cp "$makefile" "$no_remote/Makefile" || exit 1
cat > "$no_remote/.devsecops/install-tools.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod 755 "$no_remote/.devsecops/install-tools.sh" || exit 1
make -C "$no_remote" install >/dev/null 2>&1
check 'make install succeeds without origin remote' "$?" '0'
check 'make install sets no fetch refspec without origin remote' \
  "$(git -C "$no_remote" config --get remote.origin.fetch 2>/dev/null || true)" \
  ''

log1=$tmp/wt1.hooks.log
log2=$tmp/wt2.hooks.log
printf 'update in wt1\n' >> "$wt1/README.md" || exit 1
git -C "$wt1" add README.md || exit 1
FIXTURE_LOG="$log1" git -C "$wt1" commit -q -m 'docs(docs): update readme' \
  >"$tmp/wt1.commit.log" 2>&1
check 'commit in wt1 succeeds' "$?" '0'
assert_contains 'pre-commit ran in wt1' "$(cat "$log1" 2>/dev/null || true)" \
  "mode=pre-commit pwd=$wt1 root=$wt1"

printf 'unsigned edit\n' >> "$wt2/AGENTS.md" || exit 1
git -C "$wt2" add AGENTS.md || exit 1
FIXTURE_LOG="$log2" git -C "$wt2" commit -q -m 'docs(agents): edit rules' \
  >"$tmp/wt2.commit.log" 2>&1
check 'commit in wt2 completes (post-commit warns only)' "$?" '0'
assert_contains 'pre-commit ran in wt2' "$(cat "$log2" 2>/dev/null || true)" \
  "mode=pre-commit pwd=$wt2 root=$wt2"
assert_contains 'post-commit warns on unsigned protected edit in wt2' \
  "$(cat "$tmp/wt2.commit.log")" '[FAIL] post-commit:'

wt1_guard=$(PROJECT_ROOT="$wt1" bash "$guard_step" 2>&1)
check 'guard passes for clean wt1 against origin/main' "$?" '0'
assert_contains 'guard reports protected changes are signed in wt1' \
  "$wt1_guard" 'protected changes are signed'

wt2_guard=$(PROJECT_ROOT="$wt2" bash "$guard_step" 2>&1)
wt2_guard_rc=$?
check_failure 'guard fails for unsigned protected edit in wt2' "$wt2_guard_rc"
assert_contains 'guard names AGENTS.md in wt2' "$wt2_guard" 'AGENTS.md'

FIXTURE_LOG="$log1" git -C "$wt1" push -q origin HEAD:refs/heads/issue-1 \
  >"$tmp/wt1.push.log" 2>&1
check 'pre-push allows clean push from wt1' "$?" '0'
assert_contains 'pre-push ran in wt1' "$(cat "$log1" 2>/dev/null || true)" \
  "mode=pre-push pwd=$wt1 root=$wt1"

FIXTURE_LOG="$log2" git -C "$wt2" push -q origin HEAD:refs/heads/issue-2 \
  >"$tmp/wt2.push.log" 2>&1
wt2_push_rc=$?
check_failure 'pre-push blocks unsigned protected push from wt2' "$wt2_push_rc"
assert_contains 'pre-push ran in wt2' "$(cat "$log2" 2>/dev/null || true)" \
  "mode=pre-push pwd=$wt2 root=$wt2"
assert_contains 'pre-push in wt2 reports guard failure' \
  "$(cat "$tmp/wt2.push.log")" 'unsigned or untrusted'

check 'wt1 stayed on issue-1' \
  "$(git -C "$wt1" symbolic-ref --short HEAD)" 'issue-1'
check 'wt2 stayed on issue-2' \
  "$(git -C "$wt2" symbolic-ref --short HEAD)" 'issue-2'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[[ $failures -eq 0 ]]
