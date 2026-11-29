# AGENTS.md

Instructions for AI coding agents working in the plinth repository. They apply
to Claude Code and OpenCode alike. `CLAUDE.md` only imports this file.

plinth is a Rust command-line tool that creates governed monorepos from
packs. `docs/SPEC.md` is the source of truth: when the code and the spec
disagree, the spec changes first, with the owner's approval. The spec is
a protected file: the agent proposes the change and stops.

## Working on an issue

1. Take only an issue labeled `sdd: ready` whose status is Ready on the
   Project board, and only the one the owner assigned to this session.
2. Read the whole issue and the parts of `docs/SPEC.md` it cites.
3. Write the tests of its Verification section first, then the least code
   that makes them pass.
4. Do not touch anything listed under Out of scope. Do not start another
   issue.
5. If the issue is ambiguous or contradicts the spec, stop and report the
   question. Do not guess, and do not invent versions, numbers or sources.
6. When done, report what changed and how it was verified. The owner closes
   the issue.

## Git flow

- Commits are atomic: one logical change each.
- Format: `type(scope): description`, in English, at most 72 characters.
  The scope comes from `config/commit-scopes.txt`.
- Summary line only: no body and no trailers. Never add `Co-Authored-By`,
  `Claude-Session` or any other trailer, even when a tool does it by default.
- Push once, at the end of the task, never after each commit.
- Before pushing, check the last commits with `git log --format=%B`.

Example: `feat(cli): add new command`

## Protected files

A protected file changes only in a commit signed by the owner. The agent
never edits one directly: write the full proposed content in the final
report and stop. The owner reviews it and commits it signed.

Protected paths:

- `AGENTS.md` and `CLAUDE.md`
- `docs/SPEC.md`
- `.claude/` and `.opencode/`
- `.devsecops/`
- `hooks/`
- `config/`
- `.github/`
- `allowed_signers`
- `rust-toolchain.toml`
- `deny.toml`

The `guard` pipeline step enforces this list once it exists (milestone M0).

## Architecture

Hexagonal inside a Cargo workspace, decided in ADR-001 and approved by
the owner:

- `plinth-domain` is pure: no I/O, no clock, no file system.
- `plinth-app` holds the use cases and the ports they need.
- `plinth-cli` holds the command-line and file-system adapters.
- Dependencies point one way: `cli` to `app` to `domain`.

## Quality rules

- 100% line coverage on plinth itself, with no exclusion annotations.
- No lint suppression of any kind. Clippy warnings are errors.
- All repository content is in English. Markdown lines have at most 80
  columns.
- Library and tool versions come from Cargo or the versions manifest at
  implementation time, never from memory or from this file.
- Until the pipeline exists (M0-05), run the checks the issue's Verification
  section lists. Afterwards, run the pipeline in `pre-push` mode before
  pushing.
