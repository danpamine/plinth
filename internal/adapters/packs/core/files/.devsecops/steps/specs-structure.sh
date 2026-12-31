#!/usr/bin/env bash
# Pipeline step: verify feature specs layout under specs/.
# Requires specs/README.md and specs/_template/ to exist. For every numbered
# feature folder (specs/NNN-name/), requires spec.md, tasks.md, a contracts/
# folder holding at least one file other than .gitkeep, and an index entry in
# specs/README.md. Ignores specs/_template/.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
specs_dir=$root/specs
readme=$specs_dir/README.md
template_dir=$specs_dir/_template

failed=0
fail() {
  printf 'specs-structure: %s\n' "$1" >&2
  failed=1
}

if [[ ! -d $specs_dir ]]; then
  fail 'missing specs/ directory'
  exit 1
fi
if [[ ! -f $readme ]]; then
  fail 'missing specs/README.md'
fi
if [[ ! -d $template_dir ]]; then
  fail 'missing specs/_template/ directory'
fi

while IFS= read -r entry; do
  [[ -n $entry ]] || continue
  name=${entry##*/}
  [[ $name == _template ]] && continue
  [[ $name =~ ^[0-9]+- ]] || continue
  rel=specs/$name
  if [[ ! -f $entry/spec.md ]]; then
    fail "$rel is missing spec.md"
  fi
  if [[ ! -f $entry/tasks.md ]]; then
    fail "$rel is missing tasks.md"
  fi
  if [[ ! -d $entry/contracts ]]; then
    fail "$rel is missing contracts/"
  else
    has_contract=$(find "$entry/contracts" -type f ! -name '.gitkeep' -print -quit)
    if [[ -z $has_contract ]]; then
      fail "$rel is missing at least one file in contracts/"
    fi
  fi
  if [[ -f $readme ]] && ! grep -Fq -- "$name" "$readme"; then
    fail "$rel is missing from specs/README.md"
  fi
done < <(find "$specs_dir" -mindepth 1 -maxdepth 1 -type d -print | LC_ALL=C sort)

if ((failed)); then
  exit 1
fi
printf 'specs-structure: feature specs layout is valid\n'
