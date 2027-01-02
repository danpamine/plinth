#!/usr/bin/env bash
# Pipeline step: protected files require a commit signed by an allowed key.
# Signatures are checked against the allowed_signers snapshot in the guard
# base, so a commit cannot authorize its own key. Only SSH signatures are
# accepted; OpenPGP and X.509 are disabled. The working-tree file is
# never read: a base without allowed_signers fails. With --signer-key it prints
# the allowed_signers line for a public key file.
# A two-parent merge is compared against `git merge-tree --write-tree` of its
# parents on the protected paths, so any deletion, rollback or conflict
# resolution that differs from the automatic merge needs an allowed signature.
# Clean merges whose protected paths match `merge-tree` stay unsigned, as
# GitHub creates them. Merges with three or more parents are compared against
# every parent.
set -u -o pipefail

fail() {
  printf 'guard: %s\n' "$1" >&2
  exit 1
}

if [[ ${1:-} == --signer-key ]]; then
  key=${2:-}
  [[ -n $key ]] || fail '--signer-key needs a public key file'
  [[ $key == *.pub ]] || fail 'expected a public key file ending in .pub'
  [[ -f $key ]] || fail "public key file not found: $key"
  line=''
  IFS= read -r line < "$key" || fail 'public key file is empty'
  [[ -n $line ]] || fail 'public key file is empty'
  case $line in
    *'PRIVATE KEY'* | *'-----BEGIN'*)
      fail 'expected an SSH public key, not a private key'
      ;;
  esac
  read -r type data principal _ <<< "$line"
  [[ -n $type && -n $data && -n $principal ]] ||
    fail 'public key needs "<type> <data> <comment>"'
  case $type in
    ssh-ed25519 | ssh-rsa | ecdsa-sha2-* | \
      sk-ssh-ed25519@openssh.com | sk-ecdsa-sha2-nistp256@openssh.com) ;;
    *) fail "unsupported public key type '$type'" ;;
  esac
  printf '%s %s %s\n' "$principal" "$type" "$data"
  exit 0
fi

[[ $# -eq 0 ]] || fail 'usage: guard.sh [--signer-key PUBLIC_KEY]'

root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
cd "$root" || exit 1

base=${GUARD_BASE:-}
if [[ -z $base ]]; then
  if [[ -n ${GITHUB_BASE_REF:-} ]] &&
    git rev-parse --verify --quiet "origin/$GITHUB_BASE_REF" >/dev/null; then
    base="origin/$GITHUB_BASE_REF"
  elif git rev-parse --verify --quiet '@{upstream}' >/dev/null; then
    base='@{upstream}'
  elif git rev-parse --verify --quiet origin/main >/dev/null; then
    base=origin/main
  else
    msg='cannot determine the guard base: origin/main is missing; run '
    msg+='git config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*" '
    msg+='and git fetch origin, or set GUARD_BASE'
    fail "$msg"
  fi
fi
base_commit=$(git rev-parse --verify "$base^{commit}" 2>/dev/null) ||
  fail "invalid guard base: $base"

allowed=$(mktemp "${TMPDIR:-/tmp}/plinth-guard-signers.XXXXXX") ||
  fail 'cannot create a temporary allowed_signers file'
trap 'rm -f "$allowed"' EXIT HUP INT TERM

if git cat-file -e "$base_commit:allowed_signers" 2>/dev/null; then
  git show "$base_commit:allowed_signers" > "$allowed" ||
    fail 'cannot read allowed_signers from the guard base'
else
  fail "missing allowed_signers at the guard base ${base_commit:0:12}"
fi

protected=(
  ':(glob)**/AGENTS.md'
  ':(glob)**/CLAUDE.md'
  docs/SPEC.md
  ':(glob)**/.claude/**'
  ':(glob)**/.opencode/**'
  ':(glob)**/.agents/**'
  .devsecops/
  hooks/
  config/
  .golangci.yml
  .github/
  allowed_signers
  LICENSE
  OUTPUT-LICENSE.md
  CONTRIBUTING.md
  SECURITY.md
  tests/agents-parity.test.sh
)

bad=0
while IFS= read -r commit; do
  [[ -n $commit ]] || continue
  parent_line=$(git rev-list --parents -n 1 "$commit") ||
    fail "cannot inspect commit $commit"
  read -r -a parents <<< "$parent_line"
  if (( ${#parents[@]} == 3 )); then
    merge_out=$(git merge-tree --write-tree --no-messages \
      --allow-unrelated-histories "${parents[1]}" "${parents[2]}")
    merge_rc=$?
    ((merge_rc == 0 || merge_rc == 1)) ||
      fail "cannot compute merge-tree for commit $commit"
    expected_tree=${merge_out%%$'\n'*}
    [[ -n $expected_tree ]] ||
      fail "cannot read merge-tree output for commit $commit"
    changed=$(git diff-tree --no-commit-id --name-only -r \
      "$expected_tree" "$commit" -- "${protected[@]}") ||
      fail "cannot inspect commit $commit"
  elif (( ${#parents[@]} > 3 )); then
    changed=$(git diff-tree -m --no-commit-id --name-only -r "$commit" \
      -- "${protected[@]}" | sort -u) || fail "cannot inspect commit $commit"
  else
    changed=$(git diff-tree --root --no-commit-id --name-only -r "$commit" \
      -- "${protected[@]}") || fail "cannot inspect commit $commit"
  fi
  [[ -n $changed ]] || continue
  if ! git -c gpg.openpgp.program=false -c gpg.x509.program=false \
    -c gpg.ssh.allowedSignersFile="$allowed" \
    verify-commit --raw "$commit" >/dev/null 2>&1; then
    printf 'guard: unsigned or untrusted commit %s touches protected files\n' \
      "${commit:0:12}" >&2
    printf '%s\n' "$changed" | sed 's/^/  /' >&2
    bad=1
  fi
done < <(git log --format=%H "$base_commit..HEAD")

((bad == 0)) || fail 'protected files require an allowed signature'
printf 'guard: protected changes are signed\n'
