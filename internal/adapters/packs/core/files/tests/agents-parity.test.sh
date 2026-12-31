#!/bin/sh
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

if [ -n "${AGENTS_PARITY_ROOT:-}" ]; then
  root=$AGENTS_PARITY_ROOT
else
  root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd) ||
    fail "cannot find the repository root"
fi

guard_script=$root/.devsecops/steps/guard.sh
agents_md=$root/AGENTS.md
claude_md=$root/CLAUDE.md
codeowners=$root/.github/CODEOWNERS
claude_dir=$root/.claude/agents
opencode_dir=$root/.opencode/agents
antigravity_dir=$root/.agents/agents
claude_settings=$root/.claude/settings.json
opencode_config=$root/.opencode/opencode.jsonc

[ -d "$claude_dir" ] || fail "missing directory: .claude/agents"
[ -d "$opencode_dir" ] || fail "missing directory: .opencode/agents"
[ -d "$antigravity_dir" ] || fail "missing directory: .agents/agents"
[ -f "$claude_settings" ] || fail "missing file: .claude/settings.json"
[ -f "$opencode_config" ] || fail "missing file: .opencode/opencode.jsonc"
[ -f "$agents_md" ] || fail "missing file: AGENTS.md"
[ -f "$claude_md" ] || fail "missing file: CLAUDE.md"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/agents-parity.XXXXXX") ||
  fail "cannot create a temporary directory"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

claude_import=$(grep -vE '^(# CLAUDE\.md)?$' "$claude_md" || true)
[ "$claude_import" = '@AGENTS.md' ] ||
  fail "CLAUDE.md must only import @AGENTS.md"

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

mapped_tools() {
  printf '%s\n' "$1" | tr ',' '\n' | sed 's/[[:space:]]//g' | awk '
    $0 == "Read" || $0 == "Grep" || $0 == "Glob" { name = "read_file" }
    $0 == "Edit" { name = "edit_file" }
    $0 == "Write" { name = "write_file" }
    $0 == "Bash" { name = "run_command" }
    name == "" { exit 1 }
    !seen[name]++ { print name }
    { name = "" }
  '
}

listed_tools() {
  frontmatter "$1" | awk '
    /^tools:/ { in_list = 1; next }
    in_list && /^[[:space:]]*-[[:space:]]/ {
      sub(/^[[:space:]]*-[[:space:]]*/, "")
      print
      next
    }
    { in_list = 0 }
  '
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

canon() {
  sed 's#^\./##; s#^/##; s#^\*\*/##; s#/\*\*$##; s#/\*$##; s#/$##' |
    sort -u
}

compare_paths() {
  label=$1
  mode=$2
  have_file=$3
  want_file=$4
  want_label=$5
  sort -u "$have_file" > "$tmp/compare-have"
  comm -23 "$want_file" "$tmp/compare-have" > "$tmp/compare-missing"
  if [ -s "$tmp/compare-missing" ]; then
    path=$(sed -n '1p' "$tmp/compare-missing")
    fail "$label does not protect $path"
  fi
  [ "$mode" = superset ] && return 0
  comm -13 "$want_file" "$tmp/compare-have" > "$tmp/compare-extra"
  if [ -s "$tmp/compare-extra" ]; then
    path=$(sed -n '1p' "$tmp/compare-extra")
    fail "$label protects $path but $want_label does not"
  fi
}

list_roles "$claude_dir" > "$tmp/claude-roles"
list_roles "$opencode_dir" > "$tmp/opencode-roles"
list_roles "$antigravity_dir" > "$tmp/antigravity-roles"

for core_role in spec-architect architecture-auditor tdd-test-engineer; do
  grep -Fxq "$core_role" "$tmp/claude-roles" ||
    fail "missing core role in .claude/agents: $core_role"
  grep -Fxq "$core_role" "$tmp/opencode-roles" ||
    fail "missing core role in .opencode/agents: $core_role"
  grep -Fxq "$core_role" "$tmp/antigravity-roles" ||
    fail "missing core role in .agents/agents: $core_role"
done

diff -u "$tmp/claude-roles" "$tmp/opencode-roles" > "$tmp/roles.diff" || {
  cat "$tmp/roles.diff" >&2
  fail "OpenCode roles do not match Claude Code roles"
}
diff -u "$tmp/claude-roles" "$tmp/antigravity-roles" > "$tmp/roles.diff" || {
  cat "$tmp/roles.diff" >&2
  fail "Antigravity CLI roles do not match Claude Code roles"
}

while IFS= read -r role; do
  claude_file=$claude_dir/$role.md
  opencode_file=$opencode_dir/$role.md
  antigravity_file=$antigravity_dir/$role.md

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
    fail "$role has different descriptions in .opencode/agents/$role.md"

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
    fail "$role has different instructions in .opencode/agents/$role.md"
  }

  label=.agents/agents/$role.md
  antigravity_name=$(frontmatter_value name "$antigravity_file") ||
    fail "missing name in $label"
  [ "$antigravity_name" = "$role" ] ||
    fail "$label declares name '$antigravity_name'"
  antigravity_description=$(frontmatter_value description "$antigravity_file") ||
    fail "missing description in $label"
  [ "$claude_description" = "$antigravity_description" ] ||
    fail "$role has different descriptions in $label"
  [ "$(frontmatter_value subagent "$antigravity_file")" = true ] ||
    fail "$label is not a subagent"
  [ "$(frontmatter_value mainAgent "$antigravity_file")" = false ] ||
    fail "$label may run as the main agent"
  body "$antigravity_file" > "$tmp/antigravity-body" ||
    fail "invalid frontmatter in $label"
  diff -u "$tmp/claude-body" "$tmp/antigravity-body" > "$tmp/body.diff" || {
    cat "$tmp/body.diff" >&2
    fail "$role has different instructions in $label"
  }
  claude_tools=$(frontmatter_value tools "$claude_file") ||
    fail "missing tools in .claude/agents/$role.md"
  mapped_tools "$claude_tools" > "$tmp/want-tools" ||
    fail "unmapped tool in .claude/agents/$role.md"
  listed_tools "$antigravity_file" > "$tmp/have-tools"
  diff -u "$tmp/want-tools" "$tmp/have-tools" > "$tmp/tools.diff" || {
    cat "$tmp/tools.diff" >&2
    fail "$label has different tools"
  }
done < "$tmp/claude-roles"

size=$(wc -c < "$agents_md")
[ "$size" -lt 24000 ] || fail "AGENTS.md must have fewer than 24000 bytes"

if grep -Fq 'PF-' "$agents_md"; then
  fail "AGENTS.md contains a forbidden PF- id"
fi

for rule_id in ER-001 ER-002 ER-003 ER-004 ER-005 ER-006 \
  ER-007 ER-008 ER-009 ER-010 ER-011; do
  grep -Fq "$rule_id" "$agents_md" ||
    fail "AGENTS.md is missing engineering rule $rule_id"
done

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

if grep -Fq 'Edit(' "$tmp/claude-deny"; then
  fail "Claude Code denies edits that must only ask"
fi

if grep -F '"action": "edit"' "$opencode_config" |
  grep -Fq '"effect": "deny"'; then
  fail "OpenCode denies edits that must only ask"
fi

awk '
  /^Protected paths:/ { in_list = 1; next }
  !in_list { next }
  /^- / { print; seen = 1; next }
  seen { exit }
' "$agents_md" > "$tmp/agents-bullets"
awk '{
  bt = sprintf("%c", 96)
  line = $0
  while (match(line, bt "[^" bt "]*" bt)) {
    print substr(line, RSTART + 1, RLENGTH - 2)
    line = substr(line, RSTART + RLENGTH)
  }
}' "$tmp/agents-bullets" | canon > "$tmp/agents-paths"
[ -s "$tmp/agents-paths" ] || fail "missing Protected paths list in AGENTS.md"

grep -F 'Edit(' "$tmp/claude-ask" | sed 's/^[^(]*(//; s/).*$//' |
  canon > "$tmp/claude-paths"
grep -F '"action": "edit"' "$opencode_config" |
  sed 's/^.*"resource": "//; s/".*$//' | canon > "$tmp/opencode-paths"

printf '%s\n' \
  '**/AGENTS.md' \
  '**/CLAUDE.md' \
  '**/.claude/**' \
  '**/.opencode/**' \
  '**/.agents/**' \
  '.devsecops/' \
  'hooks/' \
  'config/' \
  '.github/' \
  'allowed_signers' > "$tmp/core-raw"
canon < "$tmp/core-raw" > "$tmp/core-paths"

compare_paths "AGENTS.md" superset "$tmp/agents-paths" "$tmp/core-paths" \
  "the core protected list"
compare_paths ".claude/settings.json" exact "$tmp/claude-paths" \
  "$tmp/agents-paths" "AGENTS.md"
compare_paths ".opencode/opencode.jsonc" exact "$tmp/opencode-paths" \
  "$tmp/agents-paths" "AGENTS.md"

while IFS= read -r raw; do
  [ -n "$raw" ] || continue
  case $raw in
    '**/'*)
      require_ask "\"Edit($raw)\""
      require_line "$opencode_config" \
        "{ \"action\": \"edit\", \"resource\": \"$raw\", \"effect\": \"ask\" }"
      grep -Fq "\`$raw\`" "$tmp/agents-bullets" ||
        fail "AGENTS.md lacks any-depth pattern $raw"
      ;;
  esac
done < "$tmp/core-raw"

if [ -f "$guard_script" ]; then
  sed -n '/^protected=(/,/^)/p' "$guard_script" | sed '1d;$d' |
    sed "s/^[[:space:]]*//; s/^'//; s/'\$//; s/^:(glob)//" > "$tmp/guard-raw"
  [ -s "$tmp/guard-raw" ] ||
    fail "cannot read the protected list in .devsecops/steps/guard.sh"
  canon < "$tmp/guard-raw" > "$tmp/guard-paths"
  compare_paths "AGENTS.md" exact "$tmp/agents-paths" \
    "$tmp/guard-paths" "the guard"
  compare_paths ".claude/settings.json" exact "$tmp/claude-paths" \
    "$tmp/guard-paths" "the guard"
  compare_paths ".opencode/opencode.jsonc" exact "$tmp/opencode-paths" \
    "$tmp/guard-paths" "the guard"
  while IFS= read -r raw; do
    [ -n "$raw" ] || continue
    case $raw in
      '**/'*) rule=$raw ;;
      */) rule=./$raw'**' ;;
      *) rule=./$raw ;;
    esac
    require_ask "\"Edit($rule)\""
    case $raw in
      */) resource=$raw'*' ;;
      *) resource=$raw ;;
    esac
    require_line "$opencode_config" \
      "{ \"action\": \"edit\", \"resource\": \"$resource\", \"effect\": \"ask\" }"
  done < "$tmp/guard-raw"
fi

if [ -f "$codeowners" ]; then
  sed 's/#.*$//' "$codeowners" | awk 'NF >= 2 && $2 ~ /^@/ { print $1 }' |
    canon > "$tmp/codeowners-paths"
  codeowners_covers() {
    rel=$1
    if grep -Fxq "$rel" "$tmp/codeowners-paths"; then
      return 0
    fi
    dir=$rel
    while case $dir in */*) true ;; *) false ;; esac; do
      dir=${dir%/*}
      if grep -Fxq "$dir" "$tmp/codeowners-paths"; then
        return 0
      fi
    done
    return 1
  }
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    if [ -f "$root/$entry" ]; then
      codeowners_covers "$entry" ||
        fail ".github/CODEOWNERS does not protect $entry"
    elif [ -d "$root/$entry" ]; then
      find "$root/$entry" -type f | sort | while IFS= read -r found; do
        rel=${found#"$root"/}
        codeowners_covers "$rel" ||
          fail ".github/CODEOWNERS does not protect $rel"
      done
    fi
  done < "$tmp/agents-paths"
fi

grep -F '"Bash(' "$tmp/claude-deny" |
  sed 's/^.*"Bash(//; s/)".*$//' | sort -u > "$tmp/claude-deny-cmds"
grep -F '"action": "shell"' "$opencode_config" |
  grep -F '"effect": "deny"' |
  sed 's/^.*"resource": "//; s/".*$//' | sort -u > "$tmp/opencode-deny-cmds"
diff -u "$tmp/claude-deny-cmds" "$tmp/opencode-deny-cmds" > "$tmp/deny.diff" || {
  cat "$tmp/deny.diff" >&2
  fail "Claude Code and OpenCode deny lists differ"
}

while IFS= read -r rule; do
  [ -n "$rule" ] || continue
  require_deny "\"Bash($rule)\""
  require_line "$opencode_config" \
    "{ \"action\": \"shell\", \"resource\": \"$rule\", \"effect\": \"deny\" }"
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

ok "roles and permission rules are in parity"
