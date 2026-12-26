#!/usr/bin/env bash
# Self-test for AGENTS.md and CLAUDE.md: plinth is described as a Go tool with
# its Go layout, the three agent tools are named, and the Reporting section
# holds the exception for planning sessions.
# AGENTS_MD and CLAUDE_MD point the checks at other copies.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
agents=${AGENTS_MD:-$root/AGENTS.md}
claude=${CLAUDE_MD:-$root/CLAUDE.md}

failures=0
total=0

check() {
  local name=$1
  shift
  total=$((total + 1))
  if "$@"; then
    printf '[ OK ] %s\n' "$name"
  else
    failures=$((failures + 1))
    printf '[FAIL] %s\n' "$name"
  fi
}

contains() { [[ $1 == *"$2"* ]]; }
lacks() { [[ $1 != *"$2"* ]]; }

# Prints the body of one level 2 section of the flattened document.
section() {
  local heading="## $1 "
  contains "$text" "$heading" || return 0
  local rest=${text#*"$heading"}
  printf '%s ' "${rest%% \#\# *}"
}

# A sentence or a list item may wrap anywhere, so compare one flat line.
text="$(tr -s ' \n' ' ' <"$agents") "

check 'describes a Go command-line tool' \
  contains "$text" 'plinth is a Go command-line tool'

# The protected list keeps this file name while the guard protects it.
prose=${text//'`rust-toolchain.toml`'/}
for word in rust cargo clippy; do
  check "does not name $word" lacks "${prose,,}" "$word"
done

architecture=$(section 'Architecture')
for dir in cmd/plinth internal/domain internal/app internal/adapters \
  internal/testkit; do
  check "Architecture lists $dir" contains "$architecture" "\`$dir\`"
done

check 'applies to the three tools' contains "$text" \
  'to Claude Code, OpenCode and the Antigravity CLI alike'
check 'protects .agents/' contains "$(section 'Protected files')" \
  '- `.agents/`, at any depth'

reporting=$(section 'Reporting')
check 'planning sessions may edit the backlog' contains "$reporting" \
  "a planning session that the owner opens may create and edit issues, \
milestones and labels on the owner's explicit request"
check 'planning sessions never comment or review' contains "$reporting" \
  'It never posts a comment or a review'

check 'has no clause about the pipeline not existing' \
  lacks "$text" 'Until the pipeline exists'
check 'has fewer than 24000 bytes' test "$(wc -c <"$agents")" -lt 24000
check 'CLAUDE.md only imports AGENTS.md' test \
  "$(grep -vE '^(# CLAUDE\.md)?$' "$claude")" = '@AGENTS.md'

# The checks must fail on documents that lack their parts. The nested run sets
# AGENTS_MD, so it does not repeat this block.
if [[ -z ${AGENTS_MD:-} ]]; then
  broken=$(mktemp "${TMPDIR:-/tmp}/plinth-agents-md.XXXXXX") || exit 1
  trap 'rm -f "$broken"' EXIT HUP INT TERM
  printf 'plinth is a Rust tool built with Cargo.\n' >"$broken"
  rejects() {
    ! AGENTS_MD=$broken CLAUDE_MD=$broken \
      bash "${BASH_SOURCE[0]}" >/dev/null 2>&1
  }
  check 'documents that lack parts are rejected' rejects
fi

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
