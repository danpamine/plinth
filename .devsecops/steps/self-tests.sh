#!/usr/bin/env bash
# Pipeline step: run every shell self-test shipped by plinth in parallel.
# Exit 0 when all pass, 1 when any fails or none are found. Never SKIP.
# At most PIPELINE_JOBS files run at once (default nproc, 1 if unavailable).
# SELF_TESTS_ROOT overrides PROJECT_ROOT for the self-tests of this step.
set -u -o pipefail

root=${SELF_TESTS_ROOT:-${PROJECT_ROOT:-}}
if [[ -z $root ]]; then
  printf 'self-tests: PROJECT_ROOT is not set\n' >&2
  exit 1
fi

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

total=${#files[@]}
running=0
for ((i = 0; i < total; i++)); do
  file=${files[$i]}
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
for ((i = 0; i < total; i++)); do
  rel=${files[$i]#"$root/"}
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
printf 'self-tests: %d test file(s) passed\n' "${#files[@]}"
