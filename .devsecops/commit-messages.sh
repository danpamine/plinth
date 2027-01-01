#!/usr/bin/env bash
# Repeat the commit-msg hook for every commit of a range (ER-006), because
# local hooks can be skipped. Usage: commit-messages.sh <base> <head>
# The range is the commits reachable from <head> and not from <base>.
set -u -o pipefail

root=${PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
hook=$root/hooks/commit-msg

if (($# != 2)); then
  printf 'usage: %s <base> <head>\n' "$0" >&2
  exit 2
fi
base=$1
head=$2

[[ -x $hook ]] || {
  printf 'commit-messages: missing hook %s\n' "$hook" >&2
  exit 1
}

cd "$root" || exit 1
commits=$(git rev-list --no-merges --reverse "$base..$head") || {
  printf 'commit-messages: cannot list %s..%s\n' "$base" "$head" >&2
  exit 1
}

message_file=$(mktemp "${TMPDIR:-/tmp}/plinth-commit-message.XXXXXX") || exit 1
trap 'rm -f "$message_file"' EXIT HUP INT TERM

has_extra_line() {
  local line non_empty=0
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -n $line ]] || continue
    non_empty=$((non_empty + 1))
    ((non_empty > 1)) && return 0
  done <"$1"
  return 1
}

failed=0
count=0
while IFS= read -r sha; do
  [[ -n $sha ]] || continue
  count=$((count + 1))
  git log -1 --format=%B "$sha" >"$message_file"
  if has_extra_line "$message_file"; then
    output='[FAIL] commit-msg: commit message must have no body or trailers'
  elif output=$("$hook" "$message_file" 2>&1); then
    continue
  fi
  subject=$(git log -1 --format=%s "$sha")
  printf 'commit-messages: %s "%s"\n%s\n' "${sha:0:12}" "$subject" \
    "$output" >&2
  failed=$((failed + 1))
done <<<"$commits"

if ((failed)); then
  printf 'commit-messages: %d of %d commit(s) rejected\n' "$failed" "$count" >&2
  exit 1
fi
printf 'commit-messages: %d commit(s) checked\n' "$count"
