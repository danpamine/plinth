#!/bin/sh
# Verify that the Claude Code and OpenCode agent roles stay in parity and
# that both tools ask before editing protected files and deny git hook
# bypasses, comments, reviews and file writes. The protected list of the
# guard step is the single source: the two tool configurations, AGENTS.md
# and .github/CODEOWNERS are compared with it. The tool files and AGENTS.md
# must not protect more than the guard; CODEOWNERS may list more.
# AGENTS_PARITY_ROOT points the checks at a copy of the repository; the
# script uses it to prove that each check fails on a broken copy.
set -eu
LC_ALL=C
export LC_ALL

fail() {
  printf '[FAIL] agents-parity: %s\n' "$1" >&2
  exit 1
}

ok() {
  printf '[ OK ] agents-parity: %s\n' "$1"
}

self=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/$(basename -- "$0") ||
  fail "cannot find the script"
if [ -n "${AGENTS_PARITY_ROOT:-}" ]; then
  root=$AGENTS_PARITY_ROOT
  fixture=1
else
  root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd) ||
    fail "cannot find the repository root"
  fixture=0
fi
guard_script=$root/.devsecops/steps/guard.sh
agents_md=$root/AGENTS.md
codeowners=$root/.github/CODEOWNERS
claude_dir=$root/.claude/agents
opencode_dir=$root/.opencode/agents
claude_settings=$root/.claude/settings.json
opencode_config=$root/.opencode/opencode.jsonc

[ -d "$claude_dir" ] || fail "missing directory: .claude/agents"
[ -d "$opencode_dir" ] || fail "missing directory: .opencode/agents"
[ -f "$claude_settings" ] || fail "missing file: .claude/settings.json"
[ -f "$opencode_config" ] || fail "missing file: .opencode/opencode.jsonc"
[ -f "$guard_script" ] || fail "missing file: .devsecops/steps/guard.sh"
[ -f "$agents_md" ] || fail "missing file: AGENTS.md"
[ -f "$codeowners" ] || fail "missing file: .github/CODEOWNERS"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-agents-parity.XXXXXX") ||
  fail "cannot create a temporary directory"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

frontmatter() {
  awk '
    NR == 1 {
      if ($0 != "---") exit 1
      next
    }
    $0 == "---" {
      closed = 1
      exit
    }
    { print }
    END { if (!closed) exit 1 }
  ' "$1"
}

frontmatter_value() {
  key=$1
  file=$2
  frontmatter "$file" > "$tmp/frontmatter" || return 1
  sed -n "s/^$key:[[:space:]]*//p" "$tmp/frontmatter" | sed -n '1p'
}

body() {
  awk '
    NR == 1 {
      if ($0 != "---") exit 1
      next
    }
    !closed {
      if ($0 == "---") closed = 1
      next
    }
    { print }
    END { if (!closed) exit 1 }
  ' "$1"
}

list_roles() {
  for file in "$1"/*.md; do
    [ -f "$file" ] || continue
    basename "$file" .md
  done | sort
}

require_line() {
  file=$1
  line=$2
  grep -Fq -- "$line" "$file" ||
    fail "missing rule in ${file#"$root"/}: $line"
}

claude_list() {
  awk -v key="$1" '
    $0 ~ "\"" key "\"[[:space:]]*:[[:space:]]*\\[" { in_list = 1; next }
    in_list && /^[[:space:]]*\]/ { exit }
    in_list { print }
  ' "$claude_settings"
}

printf '%s\n' \
  spec-architect \
  architecture-auditor \
  tdd-test-engineer \
  rust-implementer | sort > "$tmp/expected"

list_roles "$claude_dir" > "$tmp/claude-roles"
list_roles "$opencode_dir" > "$tmp/opencode-roles"

diff -u "$tmp/expected" "$tmp/claude-roles" > "$tmp/roles.diff" || {
  cat "$tmp/roles.diff" >&2
  fail "Claude Code roles do not match the expected set"
}
diff -u "$tmp/expected" "$tmp/opencode-roles" > "$tmp/roles.diff" || {
  cat "$tmp/roles.diff" >&2
  fail "OpenCode roles do not match the expected set"
}

while IFS= read -r role; do
  claude_file=$claude_dir/$role.md
  opencode_file=$opencode_dir/$role.md

  [ -f "$claude_file" ] || fail "missing role: .claude/agents/$role.md"
  [ -f "$opencode_file" ] || fail "missing role: .opencode/agents/$role.md"

  claude_name=$(frontmatter_value name "$claude_file") ||
    fail "missing name in .claude/agents/$role.md"
  [ "$claude_name" = "$role" ] ||
    fail ".claude/agents/$role.md declares name '$claude_name'"

  claude_description=$(frontmatter_value description "$claude_file") ||
    fail "missing description in .claude/agents/$role.md"
  opencode_description=$(frontmatter_value description "$opencode_file") ||
    fail "missing description in .opencode/agents/$role.md"
  [ -n "$claude_description" ] ||
    fail "empty description in .claude/agents/$role.md"
  [ "$claude_description" = "$opencode_description" ] ||
    fail "$role has different descriptions"

  opencode_mode=$(frontmatter_value mode "$opencode_file") ||
    fail "missing mode in .opencode/agents/$role.md"
  [ "$opencode_mode" = "subagent" ] ||
    fail ".opencode/agents/$role.md is not a subagent"

  body "$claude_file" > "$tmp/claude-body" ||
    fail "invalid frontmatter in .claude/agents/$role.md"
  body "$opencode_file" > "$tmp/opencode-body" ||
    fail "invalid frontmatter in .opencode/agents/$role.md"
  [ -s "$tmp/claude-body" ] ||
    fail "empty instructions in .claude/agents/$role.md"
  diff -u "$tmp/claude-body" "$tmp/opencode-body" > "$tmp/body.diff" || {
    cat "$tmp/body.diff" >&2
    fail "$role has different instructions"
  }
done <<'EOF'
spec-architect
architecture-auditor
tdd-test-engineer
rust-implementer
EOF

claude_list deny > "$tmp/claude-deny"
[ -s "$tmp/claude-deny" ] ||
  fail "missing permissions.deny in .claude/settings.json"
claude_list ask > "$tmp/claude-ask"
[ -s "$tmp/claude-ask" ] ||
  fail "missing permissions.ask in .claude/settings.json"

require_deny() {
  grep -Fq -- "$1" "$tmp/claude-deny" ||
    fail "missing deny rule in .claude/settings.json: $1"
}

require_ask() {
  grep -Fq -- "$1" "$tmp/claude-ask" ||
    fail "missing ask rule in .claude/settings.json: $1"
}

# A deny rule beats an ask rule, so no edit rule may sit in the deny list.
if grep -Fq 'Edit(' "$tmp/claude-deny"; then
  fail "Claude Code denies edits that must only ask"
fi

# The protected list of the guard step, one entry per line, without the
# pathspec magic: `**/X` is any depth, `d/` is a directory, else a file.
sed -n '/^protected=(/,/^)/p' "$guard_script" | sed '1d;$d' |
  sed "s/^[[:space:]]*//; s/^'//; s/'\$//; s/^:(glob)//" > "$tmp/guard-raw"
[ -s "$tmp/guard-raw" ] ||
  fail "cannot read the protected list in .devsecops/steps/guard.sh"

# Reduce a path, a glob or a tool rule to the bare protected path.
canon() {
  sed 's#^\./##; s#^/##; s#^\*\*/##; s#/\*\*$##; s#/\*$##; s#/$##' |
    sort -u
}

canon < "$tmp/guard-raw" > "$tmp/guard-paths"

# Compare a set of paths with the guard and name the file and the path.
# With "exact" the set must equal the guard; with "superset" it may list more.
compare_paths() {
  label=$1
  mode=$2
  file=$3
  want=${4:-$tmp/guard-paths}
  sort -u "$file" > "$tmp/compare-have"
  comm -23 "$want" "$tmp/compare-have" > "$tmp/compare-missing"
  if [ -s "$tmp/compare-missing" ]; then
    path=$(sed -n '1p' "$tmp/compare-missing")
    fail "$label does not protect $path"
  fi
  [ "$mode" = superset ] && return 0
  comm -13 "$tmp/guard-paths" "$tmp/compare-have" > "$tmp/compare-extra"
  if [ -s "$tmp/compare-extra" ]; then
    path=$(sed -n '1p' "$tmp/compare-extra")
    fail "$label protects $path but the guard does not"
  fi
}

while IFS= read -r raw; do
  [ -n "$raw" ] || continue
  case $raw in
    '**/'*) rule=$raw ;;
    */) rule=./$raw'**' ;;
    *) rule=./$raw ;;
  esac
  require_ask "\"Edit($rule)\""
done < "$tmp/guard-raw"

grep -F 'Edit(' "$tmp/claude-ask" | sed 's/^[^(]*(//; s/).*$//' |
  canon > "$tmp/claude-paths"
compare_paths ".claude/settings.json" exact "$tmp/claude-paths"

# AGENTS.md lists the protected paths as the backticked tokens of the bullets
# that follow "Protected paths:".
awk '
  /^Protected paths:/ { in_list = 1; next }
  !in_list { next }
  /^- / { print; seen = 1; next }
  seen { exit }
' "$agents_md" > "$tmp/agents-bullets"
grep -o '`[^`]*`' "$tmp/agents-bullets" | sed 's/^`//; s/`$//' |
  canon > "$tmp/agents-paths"
compare_paths "AGENTS.md" exact "$tmp/agents-paths"

# CODEOWNERS may list more paths than the guard, but every guarded path and
# docs/adr/ needs the owner @danpamine.
{
  cat "$tmp/guard-paths"
  printf '%s\n' docs/adr
} | sort -u > "$tmp/codeowners-required"
sed 's/#.*$//' "$codeowners" | awk 'NF >= 2 { print $1, $2 }' |
  while read -r pattern owner; do
    [ "$owner" = "@danpamine" ] || continue
    printf '%s\n' "$pattern"
  done | canon > "$tmp/codeowners-paths"
compare_paths ".github/CODEOWNERS (owner @danpamine)" superset \
  "$tmp/codeowners-paths" "$tmp/codeowners-required"

while IFS= read -r rule; do
  [ -n "$rule" ] || continue
  require_deny "\"$rule\""
done <<'EOF'
Bash(git commit *--no-verify*)
Bash(git commit -n *)
Bash(git commit * -n *)
Bash(git push *--no-verify*)
Bash(git config *core.hooksPath*)
Bash(git config *core.hookspath*)
Bash(git -c core.hooksPath=* *)
Bash(git -c core.hookspath=* *)
Bash(chmod *hooks/*)
Bash(rm *hooks/*)
Bash(mv *hooks/*)
Bash(gh issue comment *)
Bash(gh pr comment *)
Bash(gh pr review *)
Bash(gh api *comments*)
Bash(gh api *reviews*)
Bash(python *)
Bash(python3 *)
Bash(perl -e *)
Bash(ruby -e *)
Bash(node -e *)
Bash(sed -i*)
Bash(sed * -i*)
Bash(sed *--in-place*)
Bash(perl -i*)
Bash(perl -pi*)
Bash(tee *)
EOF

while IFS= read -r raw; do
  [ -n "$raw" ] || continue
  case $raw in
    */) resource=$raw'*' ;;
    *) resource=$raw ;;
  esac
  rule="{ \"action\": \"edit\", \"resource\": \"$resource\","
  rule="$rule \"effect\": \"ask\" }"
  require_line "$opencode_config" "$rule"
done < "$tmp/guard-raw"

grep -F '"action": "edit"' "$opencode_config" |
  sed 's/^.*"resource": "//; s/".*$//' | canon > "$tmp/opencode-paths"
compare_paths ".opencode/opencode.jsonc" exact "$tmp/opencode-paths"

while IFS= read -r resource; do
  [ -n "$resource" ] || continue
  rule="{ \"action\": \"shell\", \"resource\": \"$resource\","
  rule="$rule \"effect\": \"deny\" }"
  require_line "$opencode_config" "$rule"
done <<'EOF'
git commit *--no-verify*
git commit -n *
git commit * -n *
git push *--no-verify*
git config *core.hooksPath*
git config *core.hookspath*
git -c core.hooksPath=* *
git -c core.hookspath=* *
chmod *hooks/*
rm *hooks/*
mv *hooks/*
gh issue comment *
gh pr comment *
gh pr review *
gh api *comments*
gh api *reviews*
python *
python3 *
perl -e *
ruby -e *
node -e *
sed -i*
sed * -i*
sed *--in-place*
perl -i*
perl -pi*
tee *
EOF

# Later rules win in OpenCode, so no edit rule may deny what must only ask.
if grep -F '"action": "edit"' "$opencode_config" |
  grep -Fq '"effect": "deny"'; then
  fail "OpenCode denies edits that must only ask"
fi

ok "roles and permission rules are in parity"

[ "$fixture" -eq 0 ] || exit 0

# Each case breaks one copy of the repository and expects the checks above
# to fail naming the file and the path.
new_copy() {
  copy=$tmp/copy
  rm -rf "$copy"
  mkdir -p "$copy/.devsecops/steps" "$copy/.github"
  cp "$guard_script" "$copy/.devsecops/steps/guard.sh"
  cp -R "$root/.claude" "$root/.opencode" "$copy/"
  cp "$agents_md" "$copy/AGENTS.md"
  cp "$codeowners" "$copy/.github/CODEOWNERS"
}

# drop FILE TEXT: remove the lines of FILE that contain TEXT.
drop() {
  awk -v text="$2" 'index($0, text) == 0' "$copy/$1" > "$tmp/edit" &&
    cp "$tmp/edit" "$copy/$1"
}

# add_after FILE TEXT LINE: add LINE after the lines of FILE with TEXT.
add_after() {
  awk -v text="$2" -v line="$3" \
    '{ print } index($0, text) { print line }' "$copy/$1" > "$tmp/edit" &&
    cp "$tmp/edit" "$copy/$1"
}

# replace FILE TEXT NEW: replace TEXT with NEW in the lines of FILE.
replace() {
  awk -v text="$2" -v new="$3" '{
    at = index($0, text)
    if (at) $0 = substr($0, 1, at - 1) new substr($0, at + length(text))
    print
  }' "$copy/$1" > "$tmp/edit" && cp "$tmp/edit" "$copy/$1"
}

run_copy() {
  AGENTS_PARITY_ROOT=$copy sh "$self" > "$tmp/out" 2>&1
}

expect_fail() {
  case=$1
  shift
  if run_copy; then
    fail "case '$case' passed but must fail"
  fi
  for needle in "$@"; do
    grep -Fq -- "$needle" "$tmp/out" || {
      cat "$tmp/out" >&2
      fail "case '$case' did not report: $needle"
    }
  done
}

expect_pass() {
  if ! run_copy; then
    cat "$tmp/out" >&2
    fail "case '$1' failed but must pass"
  fi
}

new_copy
expect_pass "unchanged copy"

new_copy
drop .github/CODEOWNERS deny.toml
expect_fail "CODEOWNERS lacks a guarded path" CODEOWNERS deny.toml

new_copy
drop .github/CODEOWNERS docs/adr
expect_fail "CODEOWNERS lacks docs/adr" CODEOWNERS docs/adr

new_copy
replace .github/CODEOWNERS "@danpamine" "@someone"
expect_fail "CODEOWNERS has another owner" CODEOWNERS @danpamine

new_copy
drop .claude/settings.json '"Edit(./deny.toml)"'
expect_fail "Claude Code lacks a guarded path" settings.json deny.toml

new_copy
drop .opencode/opencode.jsonc '"resource": "deny.toml"'
expect_fail "OpenCode lacks a guarded path" opencode.jsonc deny.toml

new_copy
drop AGENTS.md '- `deny.toml`'
expect_fail "AGENTS.md lacks a guarded path" AGENTS.md deny.toml

new_copy
add_after .claude/settings.json '"Edit(./deny.toml)"' '      "Edit(./extra.txt)",'
expect_fail "Claude Code protects more" settings.json extra.txt

new_copy
add_after .opencode/opencode.jsonc '"resource": "deny.toml"' \
  '    { "action": "edit", "resource": "extra.txt", "effect": "ask" },'
expect_fail "OpenCode protects more" opencode.jsonc extra.txt

new_copy
add_after AGENTS.md '- `deny.toml`' '- `extra.txt`'
expect_fail "AGENTS.md protects more" AGENTS.md extra.txt

new_copy
add_after .github/CODEOWNERS 'deny.toml' '/extra.txt @danpamine'
expect_pass "CODEOWNERS lists more"

for path in CONTRIBUTING.md SECURITY.md; do
  new_copy
  drop .github/CODEOWNERS "$path"
  expect_fail "CODEOWNERS lacks a community file" CODEOWNERS "$path"

  new_copy
  drop .claude/settings.json "\"Edit(./$path)\""
  expect_fail "Claude Code lacks a community file" settings.json "$path"

  new_copy
  drop .opencode/opencode.jsonc "\"resource\": \"$path\""
  expect_fail "OpenCode lacks a community file" opencode.jsonc "$path"

  new_copy
  drop AGENTS.md "- \`$path\`"
  expect_fail "AGENTS.md lacks a community file" AGENTS.md "$path"
done

for rule in 'gh pr review *' 'gh issue comment *' 'sed -i*' 'tee *'; do
  new_copy
  drop .claude/settings.json "\"Bash($rule)\""
  expect_fail "Claude Code lacks a denial" "$rule"

  new_copy
  drop .opencode/opencode.jsonc "\"resource\": \"$rule\""
  expect_fail "OpenCode lacks a denial" "$rule"
done

ok "each parity check fails on a broken copy"
