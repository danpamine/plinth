#!/bin/sh
# Self-tests for hooks/pre-commit and hooks/pre-push.
# Uses a self-contained fixture runner so the hook tests pass independently
# of the pipeline steps. Real git operations confirm that failing hooks
# block commits and pushes.
set -u
LC_ALL=C
export LC_ALL

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd) || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/project-pipeline-hooks.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

failures=0
total=0

check() {
  name=$1
  actual=$2
  expected=$3
  total=$((total + 1))
  if [ "$actual" = "$expected" ]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: expected %s, got %s\n' "$name" "$expected" "$actual"
    failures=$((failures + 1))
  fi
}

assert_file() {
  name=$1
  path=$2
  expected=$3
  if [ -f "$path" ]; then
    actual=$(cat "$path")
  else
    actual='<missing>'
  fi
  check "$name" "$actual" "$expected"
}

assert_contains() {
  name=$1
  haystack=$2
  needle=$3
  total=$((total + 1))
  case $haystack in
    *"$needle"*)
      printf '[ OK ] %s\n' "$name"
      ;;
    *)
      printf '[FAIL] %s: missing %s\n' "$name" "$needle"
      failures=$((failures + 1))
      ;;
  esac
}

work=$tmp/work
mkdir -p "$work/hooks" "$work/.devsecops" "$work/config" "$tmp/gitconfig" ||
  exit 1
git init -q "$work" || exit 1
for name in commit-msg pre-commit pre-push; do
  if [ ! -f "$root/hooks/$name" ]; then
    printf '[FAIL] hooks/%s does not exist\n' "$name"
    exit 1
  fi
  install -m 755 "$root/hooks/$name" "$work/hooks/$name" || exit 1
done
install -m 644 "$root/config/commit-scopes.txt" \
  "$work/config/commit-scopes.txt" || exit 1

cat > "$tmp/runner.sh" <<'RUNNER'
#!/bin/sh
set -u
MODE=${1:-}
case $MODE in
  pre-commit | pre-push | ci) ;;
  *)
    printf 'usage: fixture <pre-commit|pre-push|ci>\n' >&2
    exit 2
    ;;
esac
if [ -n "${FIXTURE_MODE_FILE:-}" ]; then
  printf '%s\n' "$MODE" > "$FIXTURE_MODE_FILE"
fi
if [ -n "${FIXTURE_PWD_FILE:-}" ]; then
  printf '%s\n' "$PWD" > "$FIXTURE_PWD_FILE"
fi
if [ "${FIXTURE_RESULT:-pass}" = pass ]; then
  printf '[ OK ] Fixture pass\n'
  exit 0
fi
printf '[FAIL] Fixture fail: exit 1\n' >&2
exit 1
RUNNER
install -m 755 "$tmp/runner.sh" "$work/.devsecops/runner.sh" || exit 1

for hook_name in pre-commit pre-push; do
  for result in pass fail; do
    mode_file=$tmp/$hook_name-$result.mode
    pwd_file=$tmp/$hook_name-$result.pwd
    logfile=$tmp/$hook_name-$result.log
    rm -f "$mode_file" "$pwd_file"
    (
      cd "$work" || exit 1
      FIXTURE_RESULT=$result FIXTURE_MODE_FILE=$mode_file \
        FIXTURE_PWD_FILE=$pwd_file "./hooks/$hook_name"
    ) >"$logfile" 2>&1
    rc=$?
    expected_rc=0
    [ "$result" = fail ] && expected_rc=1
    check "$hook_name with $result runner exits $expected_rc" \
      "$rc" "$expected_rc"
    assert_file "$hook_name uses mode $hook_name" "$mode_file" "$hook_name"
    assert_file "$hook_name runs from the repo root" "$pwd_file" "$work"
    if [ "$result" = pass ]; then
      assert_contains "$hook_name with pass runner reports OK" \
        "$(cat "$logfile")" '[ OK ] Fixture pass'
    else
      assert_contains "$hook_name with fail runner reports FAIL" \
        "$(cat "$logfile")" '[FAIL] Fixture fail: exit 1'
    fi
  done
done

missing=$tmp/missing
mkdir -p "$missing/hooks" || exit 1
for hook_name in pre-commit pre-push; do
  install -m 755 "$root/hooks/$hook_name" "$missing/hooks/$hook_name" || exit 1
  (cd "$missing" && "./hooks/$hook_name") >"$tmp/missing-$hook_name.log" 2>&1
  rc=$?
  check "$hook_name without runner exits 1" "$rc" '1'
  assert_contains "$hook_name without runner reports FAIL" \
    "$(cat "$tmp/missing-$hook_name.log")" "[FAIL] $hook_name: runner not found"
done

printf '[core]\n\thooksPath = hooks\n' > "$tmp/gitconfig/config"
GIT_CONFIG_GLOBAL=$tmp/gitconfig/config
GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
hooks_path=$(git -C "$work" config --get core.hooksPath) || exit 1
check 'core.hooksPath points at hooks' "$hooks_path" 'hooks'
git -C "$work" config user.email test@example.invalid || exit 1
git -C "$work" config user.name Test || exit 1

commit_mode=$tmp/commit.mode
commit_pwd=$tmp/commit.pwd
printf 'first\n' > "$work/file.txt"
git -C "$work" add file.txt || exit 1

FIXTURE_RESULT=pass FIXTURE_MODE_FILE=$commit_mode \
  FIXTURE_PWD_FILE=$commit_pwd git -C "$work" commit \
  -m 'wip(docs): bad message' >"$tmp/invalid-message.log" 2>&1
rc=$?
check 'commit-msg rejects an invalid type' "$rc" '1'
assert_contains 'commit-msg hook is active' \
  "$(cat "$tmp/invalid-message.log")" '[FAIL] commit-msg: unknown type: wip'

FIXTURE_RESULT=pass FIXTURE_MODE_FILE=$commit_mode \
  FIXTURE_PWD_FILE=$commit_pwd git -C "$work" commit \
  -m 'feat(unknown): bad scope' >"$tmp/invalid-scope.log" 2>&1
rc=$?
check 'commit-msg rejects an invalid scope' "$rc" '1'
assert_contains 'commit-msg reports disallowed scope' \
  "$(cat "$tmp/invalid-scope.log")" '[FAIL] commit-msg: scope not allowed: unknown'

FIXTURE_RESULT=pass FIXTURE_MODE_FILE=$commit_mode \
  FIXTURE_PWD_FILE=$commit_pwd git -C "$work" commit \
  -m 'feat(docs): body test' -m 'Explain the change.' \
  >"$tmp/body.log" 2>&1
rc=$?
check 'commit-msg rejects a body' "$rc" '1'
assert_contains 'commit-msg reports body rejection' \
  "$(cat "$tmp/body.log")" \
  '[FAIL] commit-msg: commit message must have no body or trailers'

FIXTURE_RESULT=pass FIXTURE_MODE_FILE=$commit_mode \
  FIXTURE_PWD_FILE=$commit_pwd git -C "$work" commit \
  -m 'feat(docs): trailer test' \
  -m 'Co-Authored-By: Someone <someone@example.invalid>' \
  >"$tmp/trailer.log" 2>&1
rc=$?
check 'commit-msg rejects a trailer' "$rc" '1'

FIXTURE_RESULT=pass FIXTURE_MODE_FILE=$commit_mode \
  FIXTURE_PWD_FILE=$commit_pwd git -C "$work" commit \
  -m 'feat(docs): add git hooks' >"$tmp/commit-pass.log" 2>&1
rc=$?
check 'commit with a passing runner succeeds' "$rc" '0'
assert_file 'pre-commit ran during commit' "$commit_mode" 'pre-commit'
assert_file 'pre-commit ran from the repo root' "$commit_pwd" "$work"
head_before=$(git -C "$work" rev-parse HEAD) || exit 1

printf 'second\n' > "$work/file.txt"
git -C "$work" add file.txt || exit 1
FIXTURE_RESULT=fail FIXTURE_MODE_FILE=$commit_mode \
  FIXTURE_PWD_FILE=$commit_pwd git -C "$work" commit \
  -m 'feat(infra): second change' >"$tmp/commit-fail.log" 2>&1
rc=$?
check 'failing pre-commit blocks the commit' "$rc" '1'
head_after=$(git -C "$work" rev-parse HEAD) || exit 1
check 'blocked commit did not change HEAD' "$head_after" "$head_before"
assert_contains 'failing pre-commit reported FAIL' \
  "$(cat "$tmp/commit-fail.log")" '[FAIL] Fixture fail: exit 1'

git init -q --bare "$tmp/remote.git" || exit 1
git -C "$work" remote add origin "$tmp/remote.git" || exit 1
push_mode=$tmp/push.mode
FIXTURE_RESULT=pass FIXTURE_MODE_FILE=$push_mode \
  FIXTURE_PWD_FILE=$commit_pwd git -C "$work" push origin HEAD:refs/heads/main \
  >"$tmp/push-pass.log" 2>&1
rc=$?
check 'push with a passing runner succeeds' "$rc" '0'
assert_file 'pre-push ran during push' "$push_mode" 'pre-push'
remote_before=$(git -C "$tmp/remote.git" rev-parse refs/heads/main) || exit 1

printf 'third\n' > "$work/file.txt"
git -C "$work" add file.txt || exit 1
FIXTURE_RESULT=pass git -C "$work" commit \
  -m 'feat(specs): third change' >"$tmp/commit-third.log" 2>&1
rc=$?
check 'third commit succeeds for the push test' "$rc" '0'

FIXTURE_RESULT=fail FIXTURE_MODE_FILE=$push_mode \
  FIXTURE_PWD_FILE=$commit_pwd git -C "$work" push origin HEAD:refs/heads/main \
  >"$tmp/push-fail.log" 2>&1
rc=$?
check 'failing pre-push blocks the push' "$rc" '1'
remote_after=$(git -C "$tmp/remote.git" rev-parse refs/heads/main) || exit 1
check 'blocked push did not change the remote' "$remote_after" "$remote_before"
assert_contains 'failing pre-push reported FAIL' \
  "$(cat "$tmp/push-fail.log")" '[FAIL] Fixture fail: exit 1'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
