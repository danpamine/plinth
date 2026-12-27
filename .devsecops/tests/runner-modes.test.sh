#!/usr/bin/env bash
# Self-tests for the step-to-mode matrix of the runner. The runner is copied
# next to stub steps, so this test needs no tool and never runs a real step.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-modes.XXXXXX") || exit 1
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

# Same layout as the repository: .devsecops/{runner,engine,logging}.sh and
# one stub per real step, so a step added to the runner without a matching
# file in steps/ fails here too.
mkdir -p "$tmp/.devsecops/steps" || exit 1
cp "$root/.devsecops/runner.sh" "$root/.devsecops/engine.sh" \
  "$root/.devsecops/logging.sh" "$tmp/.devsecops/" || exit 1
for step in "$root"/.devsecops/steps/*.sh; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/.devsecops/steps/${step##*/}"
done

# steps_of <mode>: the step ids the runner registered, in order.
steps_of() {
  RUNNER_COLOR=never "$tmp/.devsecops/runner.sh" "$1" 2>&1 |
    awk '/^ [a-z]/ { print $1 }' | tr '\n' ' ' | sed 's/ $//'
}

pre_commit=$(steps_of pre-commit)
pre_push=$(steps_of pre-push)
ci=$(steps_of ci)

check 'pre-commit holds the fast checks of the commit' "$pre_commit" \
  'rust-format go-format markdown astgrep ast-rules-catalog secrets'
check 'pre-push holds the heavier checks' "$pre_push" \
  'self-tests rust-build go-build dependencies rust-clippy go-vet go-lint go-test rust-deny go-licenses go-coverage guard'
check 'ci runs every step' "$ci" \
  'self-tests rust-build go-build rust-format go-format tools-lock dependencies markdown astgrep ast-rules-catalog rust-clippy go-vet go-lint go-test rust-deny go-licenses go-coverage secrets sbom vulnerability guard'

repeated=''
for id in $pre_commit; do
  case " $pre_push " in
    *" $id "*) repeated="$repeated $id" ;;
  esac
done
check 'pre-push never repeats a pre-commit step' "$repeated" ''

missing=''
for id in $pre_commit $pre_push; do
  case " $ci " in
    *" $id "*) ;;
    *) missing="$missing $id" ;;
  esac
done
check 'ci contains every pre-commit and pre-push step' "$missing" ''

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
