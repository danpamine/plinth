#!/usr/bin/env bash
# Self-tests for the root Makefile using offline make -n, make -pn,
# stubbed install-tools.sh runs, and failing Makefile fixtures.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
makefile=$root/Makefile
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-makefile.XXXXXX") || exit 1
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

assert_not_contains() {
  local name=$1 haystack=$2 needle=$3
  total=$((total + 1))
  if [[ $haystack != *"$needle"* ]]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: unexpected %s\n' "$name" "$needle"
    printf '%s\n' "$haystack" | sed 's/^/    /' >&2
    failures=$((failures + 1))
  fi
}

# validate_makefile <path>: parses make -rR -pn output and enforces:
# SHELL, .SHELLFLAGS, .DEFAULT_GOAL, no verify target, every target in .PHONY,
# and every target documented with a ## description.
validate_makefile() {
  local mf=$1 mf_dir mf_name db ok=0 target
  local phony_raw targets_raw
  mf_dir=$(dirname "$mf")
  mf_name=$(basename "$mf")
  db=$(make -C "$mf_dir" -rR -pn -f "$mf_name" 2>&1)

  if ! grep -Eq '^SHELL[[:space:]]*:?=[[:space:]]*/bin/bash$' <<<"$db"; then
    printf 'validate: SHELL is not /bin/bash\n'
    ok=1
  fi
  if ! grep -Eq '^\.SHELLFLAGS[[:space:]]*:?=[[:space:]]*-eu -o pipefail -c$' \
    <<<"$db"; then
    printf 'validate: .SHELLFLAGS is not -eu -o pipefail -c\n'
    ok=1
  fi
  if ! grep -Eq '^\.DEFAULT_GOAL[[:space:]]*:?=[[:space:]]*help$' <<<"$db"; then
    printf 'validate: .DEFAULT_GOAL is not help\n'
    ok=1
  fi

  phony_raw=$(awk '
    /^# Files$/ { in_files = 1; next }
    /^# (VPATH Search Paths|Implicit Rules|files hash-table stats)/ {
      in_files = 0
    }
    in_files && /^\.PHONY:/ {
      sub(/^\.PHONY:[[:space:]]*/, "")
      for (i = 1; i <= NF; i++) print $i
    }
  ' <<<"$db" | sort -u)

  targets_raw=$(awk -v mf_name="$mf_name" -v mf_path="$mf" '
    /^# Files$/ { in_files = 1; next }
    /^# (VPATH Search Paths|Implicit Rules|files hash-table stats)/ {
      in_files = 0
    }
    in_files {
      if ($0 == "# Not a target:") { skip_next = 1; next }
      if ($0 ~ /^#/) { next }
      if ($0 ~ /^[[:space:]]*$/) { skip_next = 0; next }
      if ($0 ~ /^\.PHONY:/) { next }
      if ($0 ~ /^[A-Za-z0-9][A-Za-z0-9_-]*:[^=]*$/) {
        if (skip_next) { skip_next = 0; next }
        name = $0
        sub(/:.*$/, "", name)
        if (name != mf_name && name != mf_path) {
          print name
        }
      }
    }
  ' <<<"$db" | sort -u)

  if [[ -z $targets_raw ]]; then
    printf 'validate: no targets found\n'
    return 1
  fi

  if grep -Fxq 'verify' <<<"$targets_raw" ||
    grep -Fxq 'verify' <<<"$phony_raw"; then
    printf 'validate: forbidden verify target exists\n'
    ok=1
  fi

  for mode in pre-commit pre-push ci; do
    if grep -Fxq "$mode" <<<"$targets_raw" ||
      grep -Fxq "$mode" <<<"$phony_raw"; then
      printf 'validate: forbidden %s target exists\n' "$mode"
      ok=1
    fi
  done

  while IFS= read -r target; do
    [[ -n $target ]] || continue
    if ! grep -Fxq "$target" <<<"$phony_raw"; then
      printf 'validate: target %s is missing from .PHONY\n' "$target"
      ok=1
    fi
    if ! grep -Eq "^${target}:[^#]*##[[:space:]]+.+" "$mf"; then
      printf 'validate: target %s has no ## description\n' "$target"
      ok=1
    fi
  done <<<"$targets_raw"

  return "$ok"
}

check 'root Makefile exists' \
  "$([[ -f $makefile ]] && printf yes || printf no)" yes

if [[ -f $makefile ]]; then
  val_out=$(validate_makefile "$makefile")
  val_rc=$?
  check 'root Makefile passes rule validation' "$val_rc" 0
  if [[ $val_rc -ne 0 ]]; then
    printf '%s\n' "$val_out" | sed 's/^/    /' >&2
  fi

  help_out=$(make -C "$root" --no-print-directory 2>&1)
  help_rc=$?
  check 'default make target succeeds' "$help_rc" 0
  for target in help install build run test coverage clean; do
    assert_contains "help lists $target" "$help_out" "  $target "
  done
  for target in verify pre-commit pre-push ci; do
    assert_not_contains "help does not list $target" "$help_out" "  $target "
  done

  install_n=$(make -C "$root" -n install 2>&1)
  check 'make -n install succeeds' "$?" 0
  assert_contains 'install checks git work tree' "$install_n" \
    'git rev-parse --is-inside-work-tree'
  assert_contains 'install configures hooksPath' "$install_n" \
    'git config core.hooksPath hooks'
  assert_contains 'install configures fetch refspec when missing' "$install_n" \
    'remote.origin.fetch'
  assert_contains 'install runs install-tools.sh' "$install_n" \
    '.devsecops/install-tools.sh'
  assert_contains 'install mentions hooks and retry on failure' "$install_n" \
    'make install'
  assert_not_contains 'install prints no export PATH line' "$install_n" \
    'export PATH'

  build_n=$(make -C "$root" -n build 2>&1)
  check 'make -n build succeeds' "$?" 0
  assert_contains 'build outputs bin/plinth from ./cmd/plinth' "$build_n" \
    'go build -o bin/plinth ./cmd/plinth'

  run_n=$(make -C "$root" -n run ARGS='new demo --dry-run' 2>&1)
  check 'make -n run succeeds' "$?" 0
  assert_contains 'run invokes go run with ARGS' "$run_n" \
    'go run ./cmd/plinth new demo --dry-run'

  test_n=$(make -C "$root" -n test 2>&1)
  check 'make -n test succeeds' "$?" 0
  assert_contains 'test runs go-test pipeline step' "$test_n" \
    '.devsecops/steps/go-test.sh'
  assert_contains 'test passes PROJECT_ROOT' "$test_n" 'PROJECT_ROOT='
  assert_not_contains 'test does not duplicate go test flags' "$test_n" \
    'go test'

  cov_n=$(make -C "$root" -n coverage 2>&1)
  check 'make -n coverage succeeds' "$?" 0
  assert_contains 'coverage runs go-coverage pipeline step' "$cov_n" \
    '.devsecops/steps/go-coverage.sh'
  assert_contains 'coverage passes PROJECT_ROOT' "$cov_n" 'PROJECT_ROOT='
  assert_not_contains 'coverage does not duplicate go test flags' "$cov_n" \
    'go test'

  for mode in pre-commit pre-push ci; do
    mode_n=$(make -C "$root" -n "$mode" 2>&1)
    mode_rc=$?
    check_failure "make -n $mode fails" "$mode_rc"
    assert_contains "$mode failure reports no rule" "$mode_n" "$mode"
  done

  verify_n=$(make -C "$root" -n verify 2>&1)
  verify_rc=$?
  check_failure 'make -n verify fails (R-010)' "$verify_rc"
  assert_contains 'verify failure reports no rule' "$verify_n" 'verify'

  clean_n=$(make -C "$root" --no-print-directory -n clean 2>&1)
  check 'make -n clean succeeds' "$?" 0
  check 'clean removes bin/ and nothing else' "$clean_n" 'rm -rf bin/'

  git -C "$root" check-ignore -q bin/plinth
  check 'bin/plinth is ignored by git' "$?" 0

  # Offline behavioral checks for make install.
  no_git=$tmp/no-git
  mkdir -p "$no_git/.devsecops" || exit 1
  cp "$makefile" "$no_git/Makefile" || exit 1
  cat > "$no_git/.devsecops/install-tools.sh" <<'EOF'
#!/usr/bin/env bash
printf 'stub should not run\n' >&2
exit 0
EOF
  chmod +x "$no_git/.devsecops/install-tools.sh" || exit 1
  no_git_out=$(GIT_CEILING_DIRECTORIES="$tmp" make -C "$no_git" install 2>&1)
  no_git_rc=$?
  check_failure 'install fails outside a git work tree' "$no_git_rc"
  assert_contains 'outside git message explains work tree' "$no_git_out" \
    'git work tree'
  assert_not_contains 'install-tools is not run outside git' "$no_git_out" \
    'stub should not run'

  ok_repo=$tmp/ok-repo
  mkdir -p "$ok_repo/.devsecops" || exit 1
  git init -q "$ok_repo" || exit 1
  cp "$makefile" "$ok_repo/Makefile" || exit 1
  cat > "$ok_repo/.devsecops/install-tools.sh" <<'EOF'
#!/usr/bin/env bash
printf 'install-tools: binaries in /stub/tools/bin\n'
EOF
  chmod +x "$ok_repo/.devsecops/install-tools.sh" || exit 1
  ok_out=$(make -C "$ok_repo" install 2>&1)
  ok_rc=$?
  check 'install succeeds in a git work tree' "$ok_rc" 0
  check 'install sets core.hooksPath to hooks' \
    "$(git -C "$ok_repo" config --get core.hooksPath)" hooks
  assert_contains 'install prints where the tools went' "$ok_out" \
    '/stub/tools/bin'
  assert_not_contains 'install output has no export PATH' "$ok_out" \
    'export PATH'

  fail_repo=$tmp/fail-repo
  mkdir -p "$fail_repo/.devsecops" || exit 1
  git init -q "$fail_repo" || exit 1
  cp "$makefile" "$fail_repo/Makefile" || exit 1
  cat > "$fail_repo/.devsecops/install-tools.sh" <<'EOF'
#!/usr/bin/env bash
printf 'install-tools: download failed\n' >&2
exit 1
EOF
  chmod +x "$fail_repo/.devsecops/install-tools.sh" || exit 1
  fail_out=$(make -C "$fail_repo" install 2>&1)
  fail_rc=$?
  check_failure 'install fails when install-tools.sh fails' "$fail_rc"
  assert_contains 'failure message mentions hooks' "$fail_out" 'hooks'
  assert_contains 'failure message tells user to run make install again' \
    "$fail_out" 'make install'
fi

# Failing fixtures for the validator itself.
no_desc_dir=$tmp/no-desc
mkdir -p "$no_desc_dir" || exit 1
cat > "$no_desc_dir/Makefile" <<'EOF'
SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help
.PHONY: help orphan

help: ## Show help
	@true

orphan:
	@true
EOF
no_desc_out=$(validate_makefile "$no_desc_dir/Makefile")
no_desc_rc=$?
check_failure 'validator rejects target without ## description' "$no_desc_rc"
assert_contains 'validator names undocumented target' "$no_desc_out" \
  'target orphan has no ## description'

no_phony_dir=$tmp/no-phony
mkdir -p "$no_phony_dir" || exit 1
cat > "$no_phony_dir/Makefile" <<'EOF'
SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help
.PHONY: help

help: ## Show help
	@true

unphony: ## Missing from phony
	@true
EOF
no_phony_out=$(validate_makefile "$no_phony_dir/Makefile")
no_phony_rc=$?
check_failure 'validator rejects target missing from .PHONY' "$no_phony_rc"
assert_contains 'validator names non-phony target' "$no_phony_out" \
  'target unphony is missing from .PHONY'

readme=$root/README.md
readme_text=$(cat "$readme" 2>/dev/null || true)
assert_contains 'README has a set-up section' "$readme_text" '## Set up'
assert_contains 'README tells users to run make install' "$readme_text" \
  'make install'

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[[ $failures -eq 0 ]]
