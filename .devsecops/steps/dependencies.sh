#!/usr/bin/env bash
# Pipeline step: keep docs/DEPENDENCIES.md in line with the dependencies (ER-003).
# Every direct crate dependency of any Cargo.toml needs a `### name` entry under
# `## Rust crates`, and every tool of tools.lock one under `## Tools`. An entry
# whose crate or tool no longer exists fails too. Dependencies on workspace
# members (`path = ...`) are not third-party and need no entry.
set -u -o pipefail

root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
registry=$root/docs/DEPENDENCIES.md
lock=$root/.devsecops/tools.lock

fail() {
  printf 'dependencies: %s\n' "$1" >&2
  failed=1
}

failed=0

[[ -f $registry ]] || {
  printf 'dependencies: missing %s\n' "docs/DEPENDENCIES.md" >&2
  exit 1
}
[[ -f $lock ]] || {
  printf 'dependencies: missing %s\n' ".devsecops/tools.lock" >&2
  exit 1
}

# Names of the `###` entries under one `##` section of the registry.
registry_names() {
  awk -v want="## $1" '
    /^## / { inside = ($0 == want); next }
    inside && /^### / { sub(/^### +/, ""); sub(/ +$/, ""); print }
  ' "$registry" | LC_ALL=C sort -u
}

# Direct dependency names of one Cargo.toml, path dependencies left out.
manifest_deps() {
  awk '
    function flush() {
      if (table != "" && !is_path) print table
      table = ""
      is_path = 0
    }
    /^[[:space:]]*\[/ {
      flush()
      section = $0
      gsub(/[[:space:]]/, "", section)
      in_deps = 0
      if (section ~ /^\[(workspace\.|target\.[^]]+\.)?(dev-|build-)?dependencies\]$/) {
        in_deps = 1
      } else if (section ~ /^\[(workspace\.|target\.[^]]+\.)?(dev-|build-)?dependencies\.[^].]+\]$/) {
        table = section
        sub(/^.*dependencies\./, "", table)
        sub(/\]$/, "", table)
      }
      next
    }
    table != "" && /^[[:space:]]*path[[:space:]]*=/ { is_path = 1 }
    in_deps && /^[[:space:]]*[A-Za-z0-9_-]+[[:space:]]*(\.[A-Za-z]+[[:space:]]*)?=/ {
      line = $0
      name = line
      sub(/^[[:space:]]*/, "", name)
      sub(/[[:space:]]*[.=].*$/, "", name)
      if (line ~ /(^|[{,.[:space:]])path[[:space:]]*=/) next
      print name
    }
    END { flush() }
  ' "$1"
}

crates=$(
  while IFS= read -r -d '' manifest; do
    manifest_deps "$manifest"
  done < <(
    find "$root" \( -path "$root/target" -o -path "$root/.git" \) -prune \
      -o -name Cargo.toml -type f -print0
  ) | LC_ALL=C sort -u
)

tools=$(
  awk '/^\[tools\./ {
    name = $0
    sub(/^\[tools\./, "", name)
    sub(/\]$/, "", name)
    if (name !~ /\.(sha256|archive)$/) print name
  }' "$lock" | LC_ALL=C sort -u
)

# compare KIND SECTION ACTUAL: report what is missing and what is stale.
compare() {
  local kind=$1 section=$2 actual=$3 listed name
  listed=$(registry_names "$section")
  while IFS= read -r name; do
    [[ -n $name ]] || continue
    if ! grep -Fxq -- "$name" <<<"$listed"; then
      fail "$kind '$name' has no entry under '## $section' in docs/DEPENDENCIES.md"
    fi
  done <<<"$actual"
  while IFS= read -r name; do
    [[ -n $name ]] || continue
    if ! grep -Fxq -- "$name" <<<"$actual"; then
      fail "entry '$name' under '## $section' names a $kind that no longer exists"
    fi
  done <<<"$listed"
}

compare crate 'Rust crates' "$crates"
compare tool 'Tools' "$tools"

if ((failed)); then
  exit 1
fi
printf 'dependencies: registry matches Cargo.toml and tools.lock\n'
