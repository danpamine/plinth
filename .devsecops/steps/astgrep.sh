#!/usr/bin/env bash
# Pipeline step: run ast-grep rule tests and scan the workspace.
# The scan globs are relative to the repository root (see sgconfig.yml).
set -u -o pipefail
root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
cd "$root" || exit 1
symlinks=$(find . -path './.git' -prune -o -type l -print) || {
  printf 'astgrep: failed to scan for symbolic links\n' >&2
  exit 1
}
if [[ -n $symlinks ]]; then
  printf '%s\n' "$symlinks" | LC_ALL=C sort >&2
  printf 'astgrep: symbolic links are not allowed\n' >&2
  exit 1
fi
# shellcheck source=../lib/staged.sh
source "$root/.devsecops/lib/staged.sh"
staged_skip_unless 'Go files' '\.go$' '\.sh$' '\.ya?ml$' \
  '^hooks/' '^sgconfig\.yml$' '^config/ast-grep/.*$' \
  '^\.github/workflows/.*$'
config=config/ast-grep/sgconfig.yml
rules_dir=config/ast-grep/rules
tests_dir=config/ast-grep/tests

if ! command -v ast-grep >/dev/null 2>&1; then
  printf 'astgrep: ast-grep is not installed\n' >&2
  exit 1
fi
[[ -f $config ]] || {
  printf 'astgrep: %s does not exist\n' "$config" >&2
  exit 1
}

problems=''
for rule in "$rules_dir"/*.yml; do
  [[ -e $rule ]] || continue
  id=$(basename "$rule" .yml)
  grep -qxF "id: $id" "$rule" ||
    problems+="rule $rule: id must be $id"$'\n'
  test="$tests_dir/$id-test.yml"
  if [[ ! -f $test ]]; then
    problems+="rule $id has no test file ($test)"$'\n'
    continue
  fi
  grep -qxF "id: $id" "$test" ||
    problems+="test $test: id must be $id"$'\n'
  counts=$(awk '
    /^valid:/ { sec="valid"; next }
    /^invalid:/ { sec="invalid"; next }
    /^[^ ]/ { sec="" }
    sec != "" && /^  - / { n[sec]++ }
    END { printf "%d %d\n", n["valid"], n["invalid"] }
  ' "$test")
  [[ ${counts% *} -ge 1 ]] ||
    problems+="test $id has no valid example"$'\n'
  [[ ${counts#* } -ge 1 ]] ||
    problems+="test $id has no invalid example"$'\n'
done
for test in "$tests_dir"/*-test.yml; do
  [[ -e $test ]] || continue
  id=$(basename "$test" -test.yml)
  [[ -f $rules_dir/$id.yml ]] ||
    problems+="test $test has no rule ($rules_dir/$id.yml)"$'\n'
done
if [[ -n $problems ]]; then
  printf '%s' "$problems" >&2
  printf 'astgrep: every rule needs a passing and a failing example\n' >&2
  exit 1
fi

ast-grep test --config "$config" --skip-snapshot-tests || exit 1
ignore_marker='ast-grep''-ignore'
if [[ -d cmd || -d internal || -d .github/workflows ]]; then
  suppressions=$(
    find . -path './.git' -prune -o -type f \
      \( -name '*.go' -o -name '*.sh' -o -name '*.yml' -o -name '*.yaml' \
         -o -path './hooks/*' \) \
      -exec grep -HanF "$ignore_marker" {} +
  )
  if [[ -n $suppressions ]]; then
    printf '%s\n' "$suppressions" >&2
    printf 'astgrep: %s is not allowed\n' "$ignore_marker" >&2
    exit 1
  fi
  # Hidden directories are skipped by default; workflows live in .github.
  ast-grep scan --config "$config" \
    --no-ignore hidden --no-ignore dot --no-ignore exclude \
    --no-ignore global --no-ignore parent --no-ignore vcs \
    --globs '!.git' . || exit 1
else
  printf 'astgrep: nothing to scan\n'
fi
