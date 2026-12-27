#!/usr/bin/env bash
# Pipeline step: keep docs/DEPENDENCIES.md in line with the dependencies (ER-003).
# Every direct requirement and module replacement target of go.mod needs a
# `### name` entry under `## Go modules`, and every tool of tools.lock one
# under `## Tools`, with all four required fields filled in. An entry whose
# module or tool no longer exists fails too. Fenced code blocks and other
# `##` sections are ignored. Local path replacements have no version and need
# no entry.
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

# Parse `## Go modules` and `## Tools`, ignoring fenced code blocks. Emits
# `ENTRY<TAB><section><TAB><name>` for each `###` heading and
# `ERROR<TAB><message>` for missing or empty required fields.
parse_registry() {
  awk '
    BEGIN {
      fields[1] = "Solves"
      fields[2] = "Why not the standard library"
      fields[3] = "Maintenance cost"
      fields[4] = "Reason"
      for (i = 1; i <= 4; i++) required[fields[i]] = 1
    }
    function update_fence(line, s, ch, len) {
      if (fence_char == "") {
        if (match(line, /^[ ]?[ ]?[ ]?(```+|~~~+)/)) {
          s = substr(line, RSTART, RLENGTH)
          sub(/^[ ]+/, "", s)
          ch = substr(s, 1, 1)
          len = length(s)
          if (ch == "`" && index(substr(line, RSTART + RLENGTH), "`") > 0) {
            return 0
          }
          fence_char = ch
          fence_len = len
          return 1
        }
        return 0
      }
      if (match(line, /^[ ]?[ ]?[ ]?(```+|~~~+)[[:space:]]*$/)) {
        s = substr(line, RSTART, RLENGTH)
        sub(/^[ ]+/, "", s)
        sub(/[[:space:]]+$/, "", s)
        if (substr(s, 1, 1) == fence_char && length(s) >= fence_len) {
          fence_char = ""
          fence_len = 0
        }
      }
      return 1
    }
    function flush_entry(i, f) {
      if (entry == "") return
      for (i = 1; i <= 4; i++) {
        f = fields[i]
        if (!(f in seen)) {
          printf "ERROR\tentry \x27%s\x27 under \x27## %s\x27 is missing field \x27%s\x27\n",
            entry, section, f
        } else if (!(f in filled)) {
          printf "ERROR\tentry \x27%s\x27 under \x27## %s\x27 has an empty field \x27%s\x27\n",
            entry, section, f
        }
      }
      entry = ""
      current_field = ""
      for (i = 1; i <= 4; i++) {
        delete seen[fields[i]]
        delete filled[fields[i]]
      }
    }
    {
      if (update_fence($0)) next
    }
    /^# / {
      flush_entry()
      section = ""
      next
    }
    /^## / {
      flush_entry()
      name = $0
      sub(/^## +/, "", name)
      sub(/ +$/, "", name)
      if (name == "Go modules" || name == "Tools") {
        section = name
      } else {
        section = ""
      }
      next
    }
    section != "" && /^### / {
      flush_entry()
      entry = $0
      sub(/^### +/, "", entry)
      sub(/ +$/, "", entry)
      printf "ENTRY\t%s\t%s\n", section, entry
      next
    }
    entry != "" {
      if ($0 ~ /^-[[:space:]]+\*\*[^*]+\*\*:[[:space:]]*/) {
        rest = $0
        sub(/^-[[:space:]]+\*\*/, "", rest)
        pos = index(rest, "**:")
        if (pos > 0) {
          field = substr(rest, 1, pos - 1)
          val = substr(rest, pos + 3)
          sub(/^[[:space:]]+/, "", val)
          sub(/[[:space:]]+$/, "", val)
          if (field in required) {
            seen[field] = 1
            if (val != "") filled[field] = 1
            current_field = field
          } else {
            current_field = ""
          }
          next
        }
      }
      if ($0 ~ /^[-*+][[:space:]]/ || $0 ~ /^[[:space:]]*$/) {
        current_field = ""
        next
      }
      if (current_field != "" && $0 ~ /^[[:space:]]+[^[:space:]]/) {
        filled[current_field] = 1
      } else {
        current_field = ""
      }
    }
    END { flush_entry() }
  ' "$registry"
}

parsed=$(parse_registry) || {
  printf 'dependencies: failed to parse docs/DEPENDENCIES.md\n' >&2
  exit 1
}

registry_names() {
  awk -F '\t' -v want="$1" '$1 == "ENTRY" && $2 == want { print $3 }' \
    <<<"$parsed" | LC_ALL=C sort -u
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

while IFS= read -r line; do
  [[ $line == $'ERROR\t'* ]] || continue
  fail "${line#$'ERROR\t'}"
done <<<"$parsed"

if ((failed)); then
  exit 1
fi
printf 'dependencies: registry matches go.mod and tools.lock\n'
