#!/usr/bin/env bash
# Pipeline step: lint all Markdown with rumdl and markdownlint defaults.
# ADR-005 chose the native binary; versions.toml records its version/hashes.
set -u -o pipefail

root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
cd "$root" || exit 1
# shellcheck source=../lib/staged.sh
source "$root/.devsecops/lib/staged.sh"
staged_skip_unless 'Markdown files' '*.md' '*.markdown'

fail() {
  printf 'markdown: %s\n' "$1" >&2
  exit 1
}

manifest=$root/versions.toml
[[ -f $manifest ]] || fail 'missing versions.toml'
version=$(awk '
  /^\[tools\.rumdl\]$/ { in_section = 1; next }
  /^\[/ { in_section = 0 }
  in_section && /^version = / {
    value = $3
    gsub(/"/, "", value)
    print value
    exit
  }
' "$manifest")
[[ -n $version ]] || fail 'versions.toml has no rumdl version'
hash_count=$(awk '
  /^\[tools\.rumdl\.sha256\]$/ { in_section = 1; next }
  /^\[/ { in_section = 0 }
  in_section && / = "/ {
    value = $3
    gsub(/"/, "", value)
    if (length(value) == 64) count++
  }
  END { print count + 0 }
' "$manifest")
((hash_count >= 4)) || fail 'versions.toml needs one sha256 per platform'

tool=${RUMDL:-rumdl}
command -v "$tool" >/dev/null 2>&1 || fail 'rumdl is not installed'
actual=$("$tool" version 2>/dev/null) || fail 'rumdl version could not be read'
[[ $actual == "rumdl $version" ]] ||
  fail "rumdl version '$actual' does not match versions.toml '$version'"

files=()
configs=()
while IFS= read -r file; do
  case $file in
    *.md | *.markdown) files+=("$file") ;;
  esac
  case ${file##*/} in
    .rumdl.toml | rumdl.toml | .markdownlint* | markdownlint*)
      configs+=("$file") ;;
  esac
done < <(
  find . \( -name .git -o -name target -o -name node_modules \
    -o -name .rumdl_cache \) -prune -o -type f -print
)
if [[ -f pyproject.toml ]] &&
  grep -q '^\[tool\.rumdl\]' pyproject.toml; then
  configs+=(pyproject.toml)
fi
if ((${#configs[@]})); then
  for file in "${configs[@]}"; do
    printf 'markdown: relaxed config file found: %s\n' "$file" >&2
  done
  fail 'only the parity configuration in this step is allowed'
fi

suppressed=0
for file in "${files[@]}"; do
  while IFS= read -r hit; do
    printf 'markdown: suppression comment at %s:%s\n' "$file" "$hit" >&2
    suppressed=1
  done < <(
    grep -inE '<!--[[:space:]]*(rumdl|markdownlint)-(disable|enable|configure|capture|restore)|<!--[[:space:]]*prettier-ignore' \
      "$file" || true
  )
done
((suppressed == 0)) || fail 'suppression comments are not allowed'

if ((${#files[@]} == 0)); then
  printf 'markdown: no Markdown files found\n'
  exit 0
fi

"$tool" check --no-config \
  --config 'MD010.code-blocks = true' \
  --config 'MD027.list-items = true' \
  --config 'MD051.ignore-case = false' \
  --color never --no-cache \
  "${files[@]}"
