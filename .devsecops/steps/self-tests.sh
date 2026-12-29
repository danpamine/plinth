#!/usr/bin/env bash
# Pipeline step: run every shell self-test shipped by plinth in parallel.
# Exit 0 when all pass, 1 when any fails or none are found. Never SKIP.
# At most PIPELINE_JOBS files run at once (default nproc, 1 if unavailable).
# SELF_TESTS_ROOT overrides PROJECT_ROOT for the self-tests of this step.
#
# A test file may declare the paths it reads in a line `# inputs: <pathspec>
# ...` among its first 20 lines. When the runner knows the changed paths
# (PIPELINE_CHANGED_FILE) and none matches the inputs of a file, the file
# itself, the step, the runner, the engine, the logging helper or lib/, the
# file is skipped. A file with no such line always runs.
set -u -o pipefail

# shellcheck source=../engine.sh
source "$(dirname "${BASH_SOURCE[0]}")/../engine.sh"

root=${SELF_TESTS_ROOT:-${PROJECT_ROOT:-}}
if [[ -z $root ]]; then
  printf 'self-tests: PROJECT_ROOT is not set\n' >&2
  exit 1
fi

engine_load_changed
if [[ ${PIPELINE_CHANGED_FILE:-} == /dev/fd/3 ]]; then
  exec 3<&-
fi
unset PIPELINE_CHANGED_FILE

files=()
for dir in "$root/hooks/tests" "$root/.devsecops/tests" "$root/tests"; do
  [[ -d $dir ]] || continue
  while IFS= read -r file; do
    files+=("$file")
  done < <(find "$dir" -type f -name '*.test.sh' -print | LC_ALL=C sort)
done

if ((${#files[@]} == 0)); then
  printf 'self-tests: no *.test.sh files found under %s\n' "$root" >&2
  exit 1
fi

jobs=${PIPELINE_JOBS:-}
if [[ ! $jobs =~ ^[0-9]+$ ]]; then
  jobs=$(nproc 2>/dev/null) || jobs=1
  [[ $jobs =~ ^[0-9]+$ ]] || jobs=1
fi
if ((10#$jobs < 1)); then
  jobs=1
fi
jobs=$((10#$jobs))

tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-self-tests-step.XXXXXX") || exit 1
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM

# declared_inputs <file>: the inputs of the first declaration in its first
# 20 lines; prints nothing when it declares none.
declared_inputs() {
  head -n 20 "$1" | sed -n 's/^# inputs:[[:space:]]*//p' | head -n 1
}

# is_skipped <file>: succeeds when the file declares inputs, the changed paths
# are known and none of them is an input of the file.
is_skipped() {
  local file=$1 inputs
  local -a specs
  inputs=$(declared_inputs "$file")
  [[ -n $inputs ]] || return 1
  engine_changed_known || return 1
  read -r -a specs <<<"$inputs ${file#"$root/"} .devsecops/steps/self-tests.sh $(engine_implicit_inputs)"
  ! engine_inputs_changed "${specs[@]}"
}

total=${#files[@]}
running=0
for ((i = 0; i < total; i++)); do
  file=${files[$i]}
  if is_skipped "$file"; then
    printf 'skipped\n' >"$tmp/$i.skip"
    continue
  fi
  (
    bash "$file" >"$tmp/$i.out" 2>"$tmp/$i.err"
    printf '%d\n' "$?" >"$tmp/$i.rc"
  ) &
  running=$((running + 1))
  if ((running >= jobs)); then
    wait -n
    running=$((running - 1))
  fi
done
wait

failed=0
skipped=0
for ((i = 0; i < total; i++)); do
  rel=${files[$i]#"$root/"}
  if [[ -e $tmp/$i.skip ]]; then
    skipped=$((skipped + 1))
    printf 'self-tests: %s skipped: no input changed\n' "$rel"
    continue
  fi
  rc=1
  if [[ -f $tmp/$i.rc ]]; then
    read -r rc <"$tmp/$i.rc" || rc=1
  fi
  printf 'self-tests: running %s\n' "$rel"
  cat "$tmp/$i.out"
  cat "$tmp/$i.err" >&2
  if ((rc != 0)); then
    printf 'self-tests: %s failed\n' "$rel" >&2
    failed=$((failed + 1))
  fi
done

if ((failed)); then
  printf 'self-tests: %d test file(s) failed\n' "$failed" >&2
  exit 1
fi
ran=$((total - skipped))
if ((skipped)); then
  printf 'self-tests: %d test file(s) passed, %d skipped\n' "$ran" "$skipped"
else
  printf 'self-tests: %d test file(s) passed\n' "$ran"
fi
