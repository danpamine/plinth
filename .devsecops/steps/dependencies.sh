#!/usr/bin/env bash
# Pipeline step: keep docs/DEPENDENCIES.md in line with the dependencies (ER-003).
# Every direct requirement and module replacement target of go.mod needs a
# `### name` entry under `## Go modules`, and every tool of tools.lock one
# under `## Tools`. An entry whose module or tool no longer exists fails too.
# Local path replacements have no version and need no entry.
set -u -o pipefail
# shellcheck source=../lib/go.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/go.sh"
go_setup dependencies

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

mod_json=$(go mod edit -json) || {
  printf 'dependencies: go mod edit -json failed\n' >&2
  exit 1
}

# Names of the `###` entries under one `##` section of the registry.
registry_names() {
  awk -v want="## $1" '
    /^## / { inside = ($0 == want); next }
    inside && /^### / { sub(/^### +/, ""); sub(/ +$/, ""); print }
  ' "$registry" | LC_ALL=C sort -u
}

modules=$(
  awk '
    function flush_req() {
      if (in_req && !indirect && path != "") print path
      path = ""
      version = ""
      indirect = 0
    }
    function flush_rep_new() {
      if (in_rep_new && version != "" && path != "") print path
      path = ""
      version = ""
    }
    function json_str(line, s) {
      s = line
      sub(/^[^"]*"[^"]*"[[:space:]]*:[[:space:]]*"/, "", s)
      sub(/".*$/, "", s)
      return s
    }
    /^[[:space:]]*"Require"[[:space:]]*:[[:space:]]*\[[[:space:]]*$/ {
      in_req = 1; next
    }
    /^[[:space:]]*"Replace"[[:space:]]*:[[:space:]]*\[[[:space:]]*$/ {
      in_rep = 1; next
    }
    in_req && /^[[:space:]]*\],?[[:space:]]*$/ { in_req = 0; next }
    in_rep && /^[[:space:]]*\],?[[:space:]]*$/ { in_rep = 0; next }
    in_req && /^[[:space:]]*\{[[:space:]]*$/ {
      path = ""; version = ""; indirect = 0; next
    }
    in_req && /^[[:space:]]*"Path"[[:space:]]*:/ {
      path = json_str($0); next
    }
    in_req && /^[[:space:]]*"Indirect"[[:space:]]*:[[:space:]]*true/ {
      indirect = 1; next
    }
    in_req && /^[[:space:]]*\},?[[:space:]]*$/ { flush_req(); next }
    in_rep && /^[[:space:]]*"New"[[:space:]]*:[[:space:]]*\{[[:space:]]*$/ {
      in_rep_new = 1; path = ""; version = ""; next
    }
    in_rep_new && /^[[:space:]]*"Path"[[:space:]]*:/ {
      path = json_str($0); next
    }
    in_rep_new && /^[[:space:]]*"Version"[[:space:]]*:/ {
      version = json_str($0); next
    }
    in_rep_new && /^[[:space:]]*\},?[[:space:]]*$/ {
      flush_rep_new(); in_rep_new = 0; next
    }
  ' <<<"$mod_json" | LC_ALL=C sort -u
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

compare module 'Go modules' "$modules"
compare tool 'Tools' "$tools"

if ((failed)); then
  exit 1
fi
printf 'dependencies: registry matches go.mod and tools.lock\n'
