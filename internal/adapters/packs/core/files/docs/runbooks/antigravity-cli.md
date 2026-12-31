# Antigravity CLI setup

Runbook for the Google Antigravity CLI (`agy`) as the third agent tool of the
repository, next to Claude Code and OpenCode. It covers what the tool reads
from the repository and the permission rules that each maintainer pastes into
the global settings.

The guard and the signed commit are what protect the files. The rules below
only make the tool ask first or refuse a command.

## What the repository gives the tool

- `AGENTS.md` is an always-on rules file. The tool loads it from the
  workspace folder and its parents up to the repository root, and it does
  not scan subfolders. There is no `GEMINI.md`.
- The tool cuts a rules file at 24,000 bytes, after the includes are
  expanded. The parity test fails when `AGENTS.md` has 24,000 bytes or
  more.
- The agent roles live in `.agents/agents/<role>.md`, with the same
  description and the same instructions as `.claude/agents/` and
  `.opencode/agents/`. The parity test checks this and the tool mapping.

| Claude Code tool       | Antigravity CLI tool |
| ---------------------- | -------------------- |
| `Read`, `Grep`, `Glob` | `read_file`          |
| `Edit`                 | `edit_file`          |
| `Write`                | `write_file`         |
| `Bash`                 | `run_command`        |

## Permissions: no project file

The Antigravity CLI reads permission rules from the global
`~/.gemini/antigravity-cli/settings.json` and no file inside a project. So
the repository commits no settings file for them.

Conflicts are evaluated as deny, then ask, then allow. An entry is
`action(target)`. `write_file` takes a path, not a glob, so each protected
path is listed below `<repo>`. A path that is protected at any depth is
covered at the repository root only. A stack pack may override the
interpreter denials when a stack needs them.

```json
{
  "permissions": {
    "deny": [
      "command(git commit --no-verify)",
      "command(git commit -n)",
      "command(git push --no-verify)",
      "command(git config core.hooksPath)",
      "command(git config core.hookspath)",
      "command(gh issue comment)",
      "command(gh pr comment)",
      "command(gh pr review)",
      "command(python)",
      "command(python3)",
      "command(perl -e)",
      "command(ruby -e)",
      "command(node -e)",
      "command(tee)",
      "command(regex:git commit .*--no-verify.*)",
      "command(regex:git commit .* -n)",
      "command(regex:git push .*--no-verify.*)",
      "command(regex:git config .*core[.]hooks[Pp]ath.*)",
      "command(regex:git -c core[.]hooks[Pp]ath=.*)",
      "command(regex:chmod .*hooks/.*)",
      "command(regex:rm .*hooks/.*)",
      "command(regex:mv .*hooks/.*)",
      "command(regex:gh api .*comments.*)",
      "command(regex:gh api .*reviews.*)",
      "command(regex:sed -i.*)",
      "command(regex:sed .* -i.*)",
      "command(regex:sed .*--in-place.*)",
      "command(regex:perl -i.*)",
      "command(regex:perl -pi.*)"
    ],
    "ask": [
      "write_file(<repo>/AGENTS.md)",
      "write_file(<repo>/CLAUDE.md)",
      "write_file(<repo>/.claude)",
      "write_file(<repo>/.opencode)",
      "write_file(<repo>/.agents)",
      "write_file(<repo>/.devsecops)",
      "write_file(<repo>/hooks)",
      "write_file(<repo>/config)",
      "write_file(<repo>/.github)",
      "write_file(<repo>/allowed_signers)"
    ]
  }
}
```

## Steps

1. Replace every `<repo>` with the absolute path of your clone.
2. Open `~/.gemini/antigravity-cli/settings.json`. If it has a `permissions`
   object, merge the `deny` and `ask` lists into it and keep your own
   entries. If it has none, add the object above.
3. Restart the CLI.
4. Run a denied command, for example `git commit --no-verify`, in a scratch
   clone, and check that the tool refuses it. Then ask it to edit `AGENTS.md`
   and check that it asks first.
