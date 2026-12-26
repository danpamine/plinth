# Antigravity CLI setup

Runbook for the Google Antigravity CLI (`agy`) as the third agent tool of the
repository, next to Claude Code and OpenCode (R-014 in `docs/SPEC.md`). It
covers what the tool reads from the repository and the permission rules that
each maintainer pastes into the global settings.

The guard and the signed commit are what protect the files. The rules below
only make the tool ask first or refuse a command.

Sources, read on 2026-12-26. The Antigravity pages show no date.

- Rules: <https://antigravity.google/docs/rules>
- Custom subagents: <https://antigravity.google/docs/subagents>
- Permissions: <https://antigravity.google/docs/cli/permissions>
- The runbook this one is adapted from, at the same path in
  <https://github.com/voidxpurple/vacant>

## Not tested here

This runbook was written from the documentation. Nothing in it was run in
Antigravity. In particular, nobody checked:

- which instruction files a session receives;
- that the four roles load, or that their tool names are accepted;
- that any permission rule below matches the command or path it names.

No test compares the rules below with the guard or with the rules of the
other two tools. Keep them in step by hand.

## What the repository gives the tool

- `AGENTS.md` is an always-on rules file. The tool loads it from the
  workspace folder and its parents up to the repository root, and it does
  not scan subfolders. There is no `GEMINI.md`.
- The tool cuts a rules file at 24,000 bytes, after the includes are
  expanded. The parity test fails when `AGENTS.md` has more than 24,000
  bytes.
- The four roles are in `.agents/agents/<role>.md`, with the same
  description and the same instructions as `.claude/agents/` and
  `.opencode/agents/`. The parity test checks this and the tool mapping.

| Claude Code tool       | Antigravity CLI tool |
| ---------------------- | -------------------- |
| `Read`, `Grep`, `Glob` | `read_file`          |
| `Edit`                 | `edit_file`          |
| `Write`                | `write_file`         |
| `Bash`                 | `run_command`        |

The subagents page names these four tools and `send_message`, and no separate
search tool, so `Grep` and `Glob` map to `read_file`. The page warns that a
misspelled or unknown tool name can make a subagent stop responding.

## Permissions: no project file

The permissions page documents the rules in the global
`~/.gemini/antigravity-cli/settings.json` and no file inside a project. So the
repository commits no settings file for them: a file that the tool never
reads would give a false sense of safety.

The page says that conflicts are evaluated as deny, then ask, then allow. An
entry is `action(target)`. A plain `command(...)` target matches a word
prefix of the command. For `command(regex:...)` the page says that each
whitespace-separated token is an anchored expression, but it also shows a
full-line example. The patterns below therefore separate words with a literal
space, which both readings accept. Under the per-token reading, a rule for a
flag matches it only at the position written.

`write_file` takes a path, not a glob, so each protected path is a path below
`<repo>`. A path that is protected at any depth is covered at the repository
root only.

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
      "write_file(<repo>/docs/SPEC.md)",
      "write_file(<repo>/.claude)",
      "write_file(<repo>/.opencode)",
      "write_file(<repo>/.agents)",
      "write_file(<repo>/.devsecops)",
      "write_file(<repo>/hooks)",
      "write_file(<repo>/config)",
      "write_file(<repo>/.github)",
      "write_file(<repo>/allowed_signers)",
      "write_file(<repo>/rust-toolchain.toml)",
      "write_file(<repo>/deny.toml)",
      "write_file(<repo>/LICENSE)",
      "write_file(<repo>/OUTPUT-LICENSE.md)",
      "write_file(<repo>/CONTRIBUTING.md)",
      "write_file(<repo>/SECURITY.md)"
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
