#!/usr/bin/env bash
# Self-tests for the guard step: protected changes need an allowed signature.
# Signing keys are generated inside the fixture; no owner private key is read.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
step=$root/.devsecops/steps/guard.sh
allowed=$root/allowed_signers
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-guard.XXXXXX") || exit 1
cleanup() {
  if [[ -d $tmp/gnupg ]]; then
    GNUPGHOME="$tmp/gnupg" gpgconf --kill gpg-agent >/dev/null 2>&1 || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT HUP INT TERM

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

check 'guard step exists' \
  "$([[ -f $step ]] && printf yes || printf no)" yes
check 'allowed_signers exists' \
  "$([[ -f $allowed ]] && printf yes || printf no)" yes
if [[ -f $allowed ]]; then
  check 'allowed_signers uses the owner principal' \
    "$(awk 'NR == 1 { print $1 }' "$allowed")" \
    '22007659+danpamine@users.noreply.github.com'
  check 'allowed_signers has one line' \
    "$(wc -l < "$allowed" | tr -d ' ')" '1'
  assert_not_contains 'allowed_signers has no private key marker' \
    "$(cat "$allowed")" 'PRIVATE KEY'
fi

key_a=$tmp/allowed
key_b=$tmp/other
ssh-keygen -q -t ed25519 -N '' -C 'signer@example.com' -f "$key_a" \
  >/dev/null 2>&1 || exit 1
ssh-keygen -q -t ed25519 -N '' -C 'other@example.com' -f "$key_b" \
  >/dev/null 2>&1 || exit 1

if [[ -f $step ]]; then
  derived=$("$step" --signer-key "$key_a.pub" 2>"$tmp/derive.err")
  rc=$?
  check 'signer key helper exits 0' "$rc" '0'
  expected="signer@example.com ssh-ed25519 $(awk '{print $2}' "$key_a.pub")"
  check 'signer key helper builds the allowed_signers line' \
    "$derived" "$expected"
  check 'signer key helper emits three fields' \
    "$(awk '{ print NF }' <<< "$derived")" '3'

  printf '%s\n' '-----BEGIN OPENSSH PRIVATE KEY-----' 'not-a-key' \
    > "$tmp/private"
  derived=$(bash "$step" --signer-key "$tmp/private" 2>"$tmp/private.err")
  rc=$?
  check_failure 'signer key helper rejects a private key' "$rc"
  assert_contains 'private key rejection explains the rule' \
    "$(cat "$tmp/private.err")" 'public key'
  assert_not_contains 'private key body is never emitted' "$derived" \
    'PRIVATE KEY'
fi

make_repo_no_signers() {
  local dir=$1
  mkdir -p "$dir" || exit 1
  git init -q "$dir" || exit 1
  git -C "$dir" config user.email test@example.com || exit 1
  git -C "$dir" config user.name Test || exit 1
  printf '# Fixture\n\nBase.\n' > "$dir/README.md" || exit 1
  git -C "$dir" add README.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q -m 'chore(repo): base' \
    || exit 1
  git -C "$dir" rev-parse HEAD
}

make_repo_with_signers() {
  local dir=$1
  mkdir -p "$dir" || exit 1
  git init -q "$dir" || exit 1
  git -C "$dir" config user.email test@example.com || exit 1
  git -C "$dir" config user.name Test || exit 1
  printf '# Fixture\n\nBase.\n' > "$dir/README.md" || exit 1
  bash "$step" --signer-key "$key_a.pub" > "$dir/allowed_signers" || exit 1
  git -C "$dir" add README.md allowed_signers || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q -m 'chore(repo): base' \
    || exit 1
  git -C "$dir" rev-parse HEAD
}

make_repo() {
  make_repo_with_signers "$@"
}

commit_signer_change() {
  local dir=$1 signer=$2
  bash "$step" --signer-key "$key_b.pub" >> "$dir/allowed_signers" || exit 1
  git -C "$dir" add allowed_signers || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
    -c user.signingkey="$signer" commit -q -S \
    -m 'docs(agents): add a second signer'
}

commit_protected() {
  local dir=$1 kind=$2
  printf 'changed\n' > "$dir/AGENTS.md" || exit 1
  git -C "$dir" add AGENTS.md || exit 1
  case $kind in
    unsigned)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c commit.gpgsign=false \
        commit -q -m 'docs(agents): change rules' ;;
    signed)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
        -c user.signingkey="$key_a.pub" commit -q -S \
        -m 'docs(agents): signed change' ;;
    wrong)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
        -c user.signingkey="$key_b.pub" commit -q -S \
        -m 'docs(agents): wrongly signed change' ;;
  esac
}

run_guard() {
  local dir=$1 base=$2 log=$3
  PROJECT_ROOT="$dir" GUARD_BASE="$base" bash "$step" > "$log" 2>&1
}

unsigned=$tmp/unsigned
unsigned_base=$(make_repo "$unsigned")
commit_protected "$unsigned" unsigned
run_guard "$unsigned" "$unsigned_base" "$tmp/unsigned.log"
rc=$?
check_failure 'unsigned protected change fails the guard' "$rc"
assert_contains 'unsigned change names the commit problem' \
  "$(cat "$tmp/unsigned.log")" 'unsigned or untrusted'
assert_contains 'unsigned change names the protected path' \
  "$(cat "$tmp/unsigned.log")" 'AGENTS.md'

signed=$tmp/signed
signed_base=$(make_repo "$signed")
commit_protected "$signed" signed
run_guard "$signed" "$signed_base" "$tmp/signed.log"
check 'signed protected change passes the guard' "$?" '0'

wrong=$tmp/wrong
wrong_base=$(make_repo "$wrong")
commit_protected "$wrong" wrong
run_guard "$wrong" "$wrong_base" "$tmp/wrong.log"
rc=$?
check_failure 'wrongly signed protected change fails the guard' "$rc"
assert_contains 'wrong signer is reported' \
  "$(cat "$tmp/wrong.log")" 'unsigned or untrusted'

gpghome=$tmp/gnupg
mkdir -m 700 "$gpghome" || exit 1
GNUPGHOME="$gpghome" gpg --batch --pinentry-mode loopback --passphrase '' \
  --quick-gen-key 'Other <other@example.com>' ed25519 sign never \
  >/dev/null 2>&1 || exit 1
pgp_fpr=$(GNUPGHOME="$gpghome" gpg --with-colons --list-secret-keys |
  awk -F: '$1 == "fpr" { print $10; exit }')
[[ -n $pgp_fpr ]] || exit 1

openpgp=$tmp/openpgp
openpgp_base=$(make_repo "$openpgp")
printf 'changed\n' > "$openpgp/AGENTS.md" || exit 1
git -C "$openpgp" add AGENTS.md || exit 1
GNUPGHOME="$gpghome" GIT_CONFIG_GLOBAL=/dev/null git -C "$openpgp" \
  -c gpg.format=openpgp -c user.signingkey="$pgp_fpr" commit -q -S \
  -m 'docs(agents): openpgp signed change' || exit 1
GNUPGHOME="$gpghome" GIT_CONFIG_GLOBAL=/dev/null git -C "$openpgp" \
  verify-commit HEAD >/dev/null 2>&1
check 'OpenPGP fixture commit is trusted by the local keyring' "$?" '0'
GNUPGHOME="$gpghome" PROJECT_ROOT="$openpgp" GUARD_BASE="$openpgp_base" \
  bash "$step" > "$tmp/openpgp.log" 2>&1
rc=$?
check_failure 'OpenPGP-signed protected change fails the guard' "$rc"
assert_contains 'OpenPGP signer is reported' \
  "$(cat "$tmp/openpgp.log")" 'unsigned or untrusted'

commit_nested() {
  local dir=$1 kind=$2 path=$3
  mkdir -p "$(dirname "$dir/$path")" || exit 1
  printf 'planted\n' > "$dir/$path" || exit 1
  git -C "$dir" add "$path" || exit 1
  case $kind in
    unsigned)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c commit.gpgsign=false \
        commit -q -m 'docs(agents): plant nested file' ;;
    signed)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
        -c user.signingkey="$key_a.pub" commit -q -S \
        -m 'docs(agents): signed nested file' ;;
  esac
}

n=0
for nested in cmd/plinth/AGENTS.md cmd/plinth/CLAUDE.md \
  cmd/plinth/.claude/settings.json cmd/plinth/.opencode/opencode.jsonc \
  apps/web/deep/.claude/agents/x.md apps/web/deep/AGENTS.md \
  .agents/agents/x.md apps/web/deep/.agents/rules/x.md \
  LICENSE OUTPUT-LICENSE.md CONTRIBUTING.md SECURITY.md .golangci.yml \
  tests/agents-parity.test.sh architecture_test.go; do
  n=$((n + 1))
  dir=$tmp/nested-unsigned-$n
  nested_base=$(make_repo "$dir")
  commit_nested "$dir" unsigned "$nested"
  run_guard "$dir" "$nested_base" "$tmp/nested-unsigned-$n.log"
  rc=$?
  check_failure "an unsigned $nested fails the guard" "$rc"
  assert_contains "an unsigned $nested is named" \
    "$(cat "$tmp/nested-unsigned-$n.log")" "$nested"

  dir=$tmp/nested-signed-$n
  nested_base=$(make_repo "$dir")
  commit_nested "$dir" signed "$nested"
  run_guard "$dir" "$nested_base" "$tmp/nested-signed-$n.log"
  check "a signed $nested passes the guard" "$?" '0'
done

make_repo_with_file() {
  local dir=$1 path=$2
  mkdir -p "$dir" || exit 1
  git init -q "$dir" || exit 1
  git -C "$dir" config user.email test@example.com || exit 1
  git -C "$dir" config user.name Test || exit 1
  mkdir -p "$(dirname "$dir/$path")" || exit 1
  printf '# Fixture\n\nBase.\n' > "$dir/README.md" || exit 1
  printf 'enforcing test\n' > "$dir/$path" || exit 1
  bash "$step" --signer-key "$key_a.pub" > "$dir/allowed_signers" || exit 1
  git -C "$dir" add README.md "$path" allowed_signers || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q -m 'chore(repo): base' \
    || exit 1
  git -C "$dir" rev-parse HEAD
}

commit_delete() {
  local dir=$1 kind=$2 path=$3
  git -C "$dir" rm -q "$path" || exit 1
  case $kind in
    unsigned)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c commit.gpgsign=false \
        commit -q -m 'test(pipeline): delete enforcing test' ;;
    signed)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
        -c user.signingkey="$key_a.pub" commit -q -S \
        -m 'test(pipeline): signed delete of enforcing test' ;;
  esac
}

d=0
for test_path in tests/agents-parity.test.sh architecture_test.go; do
  d=$((d + 1))
  dir=$tmp/delete-unsigned-$d
  delete_base=$(make_repo_with_file "$dir" "$test_path")
  commit_delete "$dir" unsigned "$test_path"
  run_guard "$dir" "$delete_base" "$tmp/delete-unsigned-$d.log"
  rc=$?
  check_failure "an unsigned deletion of $test_path fails the guard" "$rc"
  assert_contains "an unsigned deletion of $test_path is reported" \
    "$(cat "$tmp/delete-unsigned-$d.log")" 'unsigned or untrusted'
  assert_contains "an unsigned deletion of $test_path is named" \
    "$(cat "$tmp/delete-unsigned-$d.log")" "$test_path"

  dir=$tmp/delete-signed-$d
  delete_base=$(make_repo_with_file "$dir" "$test_path")
  commit_delete "$dir" signed "$test_path"
  run_guard "$dir" "$delete_base" "$tmp/delete-signed-$d.log"
  check "a signed deletion of $test_path passes the guard" "$?" '0'
done

other_test=$tmp/other-test
other_test_base=$(make_repo "$other_test")
commit_nested "$other_test" unsigned tests/new-feature.test.sh
run_guard "$other_test" "$other_test_base" "$tmp/other-test.log"
check 'an unsigned commit adding another file in tests/ passes' "$?" '0'

self_signed=$tmp/self-signed
self_signed_base=$(make_repo_with_signers "$self_signed")
commit_signer_change "$self_signed" "$key_b.pub"
run_guard "$self_signed" "$self_signed_base" "$tmp/self-signed.log"
rc=$?
check_failure 'a self-authorized signer change fails the guard' "$rc"
assert_contains 'self-authorized signer is reported' \
  "$(cat "$tmp/self-signed.log")" 'unsigned or untrusted'

trusted=$tmp/trusted
trusted_base=$(make_repo_with_signers "$trusted")
commit_signer_change "$trusted" "$key_a.pub"
run_guard "$trusted" "$trusted_base" "$tmp/trusted.log"
check 'the first key can add a second signer' "$?" '0'

bootstrap=$tmp/bootstrap
bootstrap_base=$(make_repo_no_signers "$bootstrap")
bash "$step" --signer-key "$key_a.pub" > "$bootstrap/allowed_signers" || exit 1
commit_protected "$bootstrap" signed
run_guard "$bootstrap" "$bootstrap_base" "$tmp/bootstrap.log"
rc=$?
check_failure 'an untracked working-tree allowed_signers is never read' "$rc"
assert_contains 'untracked trust list names the missing base list' \
  "$(cat "$tmp/bootstrap.log")" 'missing allowed_signers'

self_added=$tmp/self-added
self_added_base=$(make_repo_no_signers "$self_added")
bash "$step" --signer-key "$key_a.pub" > "$self_added/allowed_signers" || exit 1
git -C "$self_added" add allowed_signers || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$self_added" -c gpg.format=ssh \
  -c user.signingkey="$key_a.pub" commit -q -S \
  -m 'docs(agents): add own trust list' || exit 1
commit_protected "$self_added" signed
run_guard "$self_added" "$self_added_base" "$tmp/self-added.log"
rc=$?
check_failure 'a branch cannot authorize its own key' "$rc"
assert_contains 'self-added trust list names the base commit' \
  "$(cat "$tmp/self-added.log")" "${self_added_base:0:12}"
assert_contains 'self-added trust list names the missing list' \
  "$(cat "$tmp/self-added.log")" 'missing allowed_signers'

tmpdir=$tmp/guard-tmp
mkdir -p "$tmpdir" || exit 1
TMPDIR="$tmpdir" PROJECT_ROOT="$signed" GUARD_BASE="$signed_base" \
  bash "$step" > "$tmp/tmpdir.log" 2>&1
check 'guard cleans up its signers temp file' \
  "$(find "$tmpdir" -type f | wc -l | tr -d ' ')" '0'

no_signers=$tmp/no-signers
mkdir -p "$no_signers" || exit 1
git init -q "$no_signers" || exit 1
git -C "$no_signers" config user.email test@example.com || exit 1
git -C "$no_signers" config user.name Test || exit 1
printf '# Fixture\n' > "$no_signers/README.md" || exit 1
git -C "$no_signers" add README.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$no_signers" commit -q -m 'chore(repo): base' \
  || exit 1
no_signers_base=$(git -C "$no_signers" rev-parse HEAD)
run_guard "$no_signers" "$no_signers_base" "$tmp/no-signers.log"
rc=$?
check_failure 'a missing allowed_signers fails the guard' "$rc"
assert_contains 'missing allowed_signers is reported' \
  "$(cat "$tmp/no-signers.log")" 'missing allowed_signers'
assert_contains 'missing allowed_signers names the base commit' \
  "$(cat "$tmp/no-signers.log")" "${no_signers_base:0:12}"

make_clean_merge() {
  local dir=$1 branch=$2
  git -C "$dir" checkout -q -b feature || exit 1
  commit_protected "$dir" signed
  git -C "$dir" checkout -q "$branch" || exit 1
  printf 'main change\n' > "$dir/README.md" || exit 1
  git -C "$dir" add README.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q \
    -m 'docs(repo): main change' || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" merge --no-ff -q \
    -m 'merge(feature): keep signature history' feature || exit 1
}

make_evil_merge() {
  local dir=$1 branch=$2 kind=$3
  git -C "$dir" checkout -q -b feature || exit 1
  printf 'feature\n' > "$dir/README.md" || exit 1
  git -C "$dir" add README.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q \
    -m 'docs(repo): feature' || exit 1
  git -C "$dir" checkout -q "$branch" || exit 1
  printf 'main\n' > "$dir/README.md" || exit 1
  git -C "$dir" add README.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q \
    -m 'docs(repo): main' || exit 1
  if GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" merge --no-ff \
    -m 'merge(feature): protected edit' feature >/dev/null 2>&1; then
    printf 'expected a conflicted merge in %s\n' "$dir" >&2
    exit 1
  fi
  printf 'resolved\n' > "$dir/README.md" || exit 1
  printf 'changed by the merge\n' > "$dir/AGENTS.md" || exit 1
  git -C "$dir" add README.md AGENTS.md || exit 1
  if [[ $kind == signed ]]; then
    GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
      -c user.signingkey="$key_a.pub" commit -q -S --no-edit || exit 1
  else
    GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c commit.gpgsign=false \
      commit -q --no-edit || exit 1
  fi
}

make_wholesale_merge() {
  local dir=$1 branch=$2 kind=${3:-unsigned}
  git -C "$dir" checkout -q -b feature || exit 1
  printf '# Fixture\nfeature\n' > "$dir/AGENTS.md" || exit 1
  git -C "$dir" add AGENTS.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
    -c user.signingkey="$key_a.pub" commit -q -S \
    -m 'docs(agents): feature version' || exit 1
  git -C "$dir" checkout -q "$branch" || exit 1
  printf '# Fixture\nmain\n' > "$dir/AGENTS.md" || exit 1
  git -C "$dir" add AGENTS.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
    -c user.signingkey="$key_a.pub" commit -q -S \
    -m 'docs(agents): main version' || exit 1
  if GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" merge --no-ff \
    -m 'merge(feature): take one parent' feature >/dev/null 2>&1; then
    printf 'expected a conflicted merge in %s\n' "$dir" >&2
    exit 1
  fi
  printf '# Fixture\nfeature\n' > "$dir/AGENTS.md" || exit 1
  git -C "$dir" add AGENTS.md || exit 1
  if [[ $kind == signed ]]; then
    GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
      -c user.signingkey="$key_a.pub" commit -q -S --no-edit || exit 1
  else
    GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c commit.gpgsign=false \
      commit -q --no-edit || exit 1
  fi
}

make_root_delete_merge() {
  local dir=$1 root=$2
  printf 'policy\n' > "$dir/SECURITY.md" || exit 1
  git -C "$dir" add SECURITY.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
    -c user.signingkey="$key_a.pub" commit -q -S \
    -m 'docs(repo): add security policy' || exit 1
  local head merge_commit
  head=$(git -C "$dir" rev-parse HEAD) || exit 1
  merge_commit=$(GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" \
    -c commit.gpgsign=false commit-tree "$root^{tree}" -p "$head" -p "$root" \
    -m 'merge(root): delete security policy') || exit 1
  git -C "$dir" update-ref HEAD "$merge_commit" || exit 1
}

make_rollback_merge() {
  local dir=$1 branch=$2 old=$3
  printf 'new policy\n' > "$dir/SECURITY.md" || exit 1
  git -C "$dir" add SECURITY.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
    -c user.signingkey="$key_a.pub" commit -q -S \
    -m 'docs(repo): update security policy' || exit 1
  local head tree merge_commit
  head=$(git -C "$dir" rev-parse HEAD) || exit 1
  tree=$(git -C "$dir" rev-parse "$old^{tree}") || exit 1
  merge_commit=$(GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" \
    -c commit.gpgsign=false commit-tree "$tree" -p "$head" -p "$old" \
    -m 'merge(old): roll back security policy') || exit 1
  git -C "$dir" update-ref "refs/heads/$branch" "$merge_commit" || exit 1
}

make_unprotected_conflict_merge() {
  local dir=$1 branch=$2
  git -C "$dir" checkout -q -b feature || exit 1
  printf 'feature\n' > "$dir/README.md" || exit 1
  git -C "$dir" add README.md || exit 1
  commit_protected "$dir" signed
  git -C "$dir" checkout -q "$branch" || exit 1
  printf 'main\n' > "$dir/README.md" || exit 1
  git -C "$dir" add README.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q \
    -m 'docs(repo): main readme' || exit 1
  if GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" merge --no-ff \
    -m 'merge(feature): readme conflict only' feature >/dev/null 2>&1; then
    printf 'expected a conflicted merge in %s\n' "$dir" >&2
    exit 1
  fi
  printf 'resolved\n' > "$dir/README.md" || exit 1
  git -C "$dir" add README.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c commit.gpgsign=false \
    commit -q --no-edit || exit 1
}

make_octopus_delete_merge() {
  local dir=$1 branch=$2
  printf 'policy\n' > "$dir/SECURITY.md" || exit 1
  git -C "$dir" add SECURITY.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
    -c user.signingkey="$key_a.pub" commit -q -S \
    -m 'docs(repo): add security policy' || exit 1
  local base p1 p2 p3 tree merge_commit
  p1=$(git -C "$dir" rev-parse HEAD) || exit 1
  base=$(git -C "$dir" rev-parse HEAD^) || exit 1
  git -C "$dir" checkout -q -b side-a "$base" || exit 1
  printf 'side a\n' > "$dir/SIDE_A.md" || exit 1
  git -C "$dir" add SIDE_A.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q \
    -m 'docs(repo): side a' || exit 1
  p2=$(git -C "$dir" rev-parse HEAD) || exit 1
  git -C "$dir" checkout -q -b side-b "$base" || exit 1
  printf 'side b\n' > "$dir/SIDE_B.md" || exit 1
  git -C "$dir" add SIDE_B.md || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" commit -q \
    -m 'docs(repo): side b' || exit 1
  p3=$(git -C "$dir" rev-parse HEAD) || exit 1
  git -C "$dir" checkout -q "$branch" || exit 1
  tree=$(git -C "$dir" rev-parse "$base^{tree}") || exit 1
  merge_commit=$(GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" \
    -c commit.gpgsign=false commit-tree "$tree" -p "$p1" -p "$p2" -p "$p3" \
    -m 'merge(octopus): delete security policy') || exit 1
  git -C "$dir" update-ref "refs/heads/$branch" "$merge_commit" || exit 1
}

merge=$tmp/merge
merge_base=$(make_repo "$merge")
merge_branch=$(git -C "$merge" symbolic-ref --short HEAD) || exit 1
make_clean_merge "$merge" "$merge_branch"
run_guard "$merge" "$merge_base" "$tmp/merge.log"
check 'a clean unsigned merge needs no signature' "$?" '0'

evil=$tmp/evil-merge
evil_base=$(make_repo "$evil")
evil_branch=$(git -C "$evil" symbolic-ref --short HEAD) || exit 1
make_evil_merge "$evil" "$evil_branch" unsigned
run_guard "$evil" "$evil_base" "$tmp/evil-merge.log"
rc=$?
check_failure 'an unsigned merge with a protected edit fails the guard' "$rc"
assert_contains 'the merge edit names the protected path' \
  "$(cat "$tmp/evil-merge.log")" 'AGENTS.md'
assert_contains 'the merge edit names the unsigned commit' \
  "$(cat "$tmp/evil-merge.log")" 'unsigned or untrusted'

signed_merge=$tmp/signed-merge
signed_merge_base=$(make_repo "$signed_merge")
signed_merge_branch=$(git -C "$signed_merge" symbolic-ref --short HEAD) || exit 1
make_evil_merge "$signed_merge" "$signed_merge_branch" signed
run_guard "$signed_merge" "$signed_merge_base" "$tmp/signed-merge.log"
check 'a signed merge with a protected edit passes the guard' "$?" '0'

wholesale=$tmp/wholesale-merge
wholesale_base=$(make_repo "$wholesale")
wholesale_branch=$(git -C "$wholesale" symbolic-ref --short HEAD) || exit 1
make_wholesale_merge "$wholesale" "$wholesale_branch" unsigned
run_guard "$wholesale" "$wholesale_base" "$tmp/wholesale.log"
rc=$?
check_failure 'an unsigned resolution differing from merge-tree fails' "$rc"
assert_contains 'the wholesale merge names the protected path' \
  "$(cat "$tmp/wholesale.log")" 'AGENTS.md'
assert_contains 'the wholesale merge names the unsigned commit' \
  "$(cat "$tmp/wholesale.log")" 'unsigned or untrusted'

signed_wholesale=$tmp/signed-wholesale-merge
signed_wholesale_base=$(make_repo "$signed_wholesale")
signed_wholesale_branch=$(git -C "$signed_wholesale" \
  symbolic-ref --short HEAD) || exit 1
make_wholesale_merge "$signed_wholesale" "$signed_wholesale_branch" signed
run_guard "$signed_wholesale" "$signed_wholesale_base" \
  "$tmp/signed-wholesale.log"
check 'a signed resolution differing from merge-tree passes' "$?" '0'

root_delete=$tmp/root-delete-merge
root_delete_base=$(make_repo "$root_delete")
make_root_delete_merge "$root_delete" "$root_delete_base"
run_guard "$root_delete" "$root_delete_base" "$tmp/root-delete.log"
rc=$?
check_failure 'an unsigned merge deleting SECURITY.md via root fails' "$rc"
assert_contains 'the root delete merge names SECURITY.md' \
  "$(cat "$tmp/root-delete.log")" 'SECURITY.md'
assert_contains 'the root delete merge names the unsigned commit' \
  "$(cat "$tmp/root-delete.log")" 'unsigned or untrusted'

rollback=$tmp/rollback-merge
rollback_base=$(make_repo "$rollback")
printf 'old policy\n' > "$rollback/SECURITY.md" || exit 1
git -C "$rollback" add SECURITY.md || exit 1
GIT_CONFIG_GLOBAL=/dev/null git -C "$rollback" -c gpg.format=ssh \
  -c user.signingkey="$key_a.pub" commit -q -S \
  -m 'docs(repo): initial security policy' || exit 1
rollback_old=$(git -C "$rollback" rev-parse HEAD) || exit 1
rollback_branch=$(git -C "$rollback" symbolic-ref --short HEAD) || exit 1
make_rollback_merge "$rollback" "$rollback_branch" "$rollback_old"
run_guard "$rollback" "$rollback_base" "$tmp/rollback.log"
rc=$?
check_failure 'an unsigned merge rolling back SECURITY.md fails' "$rc"
assert_contains 'the rollback merge names SECURITY.md' \
  "$(cat "$tmp/rollback.log")" 'SECURITY.md'
assert_contains 'the rollback merge names the unsigned commit' \
  "$(cat "$tmp/rollback.log")" 'unsigned or untrusted'

unprot_conflict=$tmp/unprot-conflict-merge
unprot_conflict_base=$(make_repo "$unprot_conflict")
unprot_conflict_branch=$(git -C "$unprot_conflict" \
  symbolic-ref --short HEAD) || exit 1
make_unprotected_conflict_merge "$unprot_conflict" "$unprot_conflict_branch"
run_guard "$unprot_conflict" "$unprot_conflict_base" "$tmp/unprot-conflict.log"
check 'an unsigned merge matching merge-tree on protected paths passes' \
  "$?" '0'

octopus=$tmp/octopus-delete-merge
octopus_base=$(make_repo "$octopus")
octopus_branch=$(git -C "$octopus" symbolic-ref --short HEAD) || exit 1
make_octopus_delete_merge "$octopus" "$octopus_branch"
run_guard "$octopus" "$octopus_base" "$tmp/octopus.log"
rc=$?
check_failure 'an unsigned octopus merge deleting SECURITY.md fails' "$rc"
assert_contains 'the octopus delete merge names SECURITY.md' \
  "$(cat "$tmp/octopus.log")" 'SECURITY.md'
assert_contains 'the octopus delete merge names the unsigned commit' \
  "$(cat "$tmp/octopus.log")" 'unsigned or untrusted'

make_orphan_merge() {
  local dir=$1 branch=$2 kind=$3 path=$4
  git -C "$dir" checkout -q --orphan orphan || exit 1
  git -C "$dir" rm -rqf . || exit 1
  mkdir -p "$(dirname "$dir/$path")" || exit 1
  printf 'orphan\n' > "$dir/$path" || exit 1
  git -C "$dir" add "$path" || exit 1
  case $kind in
    unsigned)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c commit.gpgsign=false \
        commit -q -m 'chore(config): orphan protected file' || exit 1 ;;
    signed)
      GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c gpg.format=ssh \
        -c user.signingkey="$key_a.pub" commit -q -S \
        -m 'chore(config): signed orphan protected file' || exit 1 ;;
  esac
  git -C "$dir" checkout -q "$branch" || exit 1
  GIT_CONFIG_GLOBAL=/dev/null git -C "$dir" -c commit.gpgsign=false \
    merge --no-ff -q --allow-unrelated-histories \
    -m 'merge(orphan): unrelated history' orphan || exit 1
}

orphan_unsigned=$tmp/orphan-unsigned
orphan_unsigned_base=$(make_repo "$orphan_unsigned")
orphan_unsigned_branch=$(git -C "$orphan_unsigned" symbolic-ref --short HEAD) \
  || exit 1
make_orphan_merge "$orphan_unsigned" "$orphan_unsigned_branch" \
  unsigned config/evil.toml
run_guard "$orphan_unsigned" "$orphan_unsigned_base" "$tmp/orphan-unsigned.log"
rc=$?
check_failure 'an unsigned orphan commit with a protected file fails' "$rc"
assert_contains 'the orphan failure names the protected path' \
  "$(cat "$tmp/orphan-unsigned.log")" 'config/evil.toml'
assert_contains 'the orphan failure names the unsigned commit' \
  "$(cat "$tmp/orphan-unsigned.log")" 'unsigned or untrusted'

orphan_signed=$tmp/orphan-signed
orphan_signed_base=$(make_repo "$orphan_signed")
orphan_signed_branch=$(git -C "$orphan_signed" symbolic-ref --short HEAD) \
  || exit 1
make_orphan_merge "$orphan_signed" "$orphan_signed_branch" \
  signed config/good.toml
run_guard "$orphan_signed" "$orphan_signed_base" "$tmp/orphan-signed.log"
check 'a signed root commit with a protected file passes the guard' "$?" '0'

setup_runner() {
  local dir=$1 file
  mkdir -p "$dir/.devsecops/steps" || exit 1
  cp "$root/.devsecops/runner.sh" "$root/.devsecops/engine.sh" \
    "$root/.devsecops/logging.sh" "$dir/.devsecops/" || exit 1
  for file in "$root"/.devsecops/steps/*.sh; do
    printf '#!/usr/bin/env bash\nexit 0\n' \
      > "$dir/.devsecops/steps/${file##*/}" || exit 1
  done
  cp "$step" "$dir/.devsecops/steps/guard.sh" || exit 1
}
setup_runner "$unsigned"

for mode in pre-push ci; do
  output=$(
    cd "$unsigned" || exit 1
    RUNNER_COLOR=never GUARD_BASE="$unsigned_base" \
      .devsecops/runner.sh "$mode" 2>&1
  )
  rc=$?
  check_failure "$mode fails on an unsigned protected change" "$rc"
  assert_contains "$mode registers the guard step" "$output" 'Guard'
done

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
