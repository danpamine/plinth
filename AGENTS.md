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
3. Start a branch from the remote main, never from a stale local copy:
   `git fetch origin`, then
   `git switch --no-track -c <issue>-<slug> origin/main`, for example
   `5-commit-msg-hook`. The `--no-track` keeps a plain `git push` from
   targeting `main`. Never commit on `main`.
4. Write the tests of its Verification section first, then the least code
   that makes them pass.
5. Do not touch anything listed under Out of scope. Do not start another
   issue.
6. If the issue is ambiguous or contradicts the spec, stop and report the
   question. Do not guess, and do not invent versions, numbers or sources.
7. When done, push the branch and open the pull request (see Git flow).
   Report what changed and how it was verified.

## Git flow

- Commits are atomic: one logical change each.
- Format: `type(scope): description`, in English, at most 72 characters.
  The scope comes from `config/commit-scopes.txt`.
- Summary line only: no body and no trailers. Never add `Co-Authored-By`,
  `Claude-Session` or any other trailer, even when a tool does it by default.
- Enable the repository hooks once per clone: `git config core.hooksPath hooks`.
- Before pushing, check the last commits with `git log --format=%B`.
- Push the branch once, at the end of the task: `git push -u origin HEAD`.
  Then open a pull request into `main`:
  `gh pr create --base main --title "<issue title>" --body "Closes #<issue>"`.
  The owner reviews and merges it.
- Never rebase, amend or force-push, and never create merge commits: that
  would drop the owner's signatures. If the branch is behind `main`, stop and
  say so.

Example: `feat(cli): add new command`

## Protected files

A protected file changes only in a commit signed by the owner. The agent may
write the proposed content in the working tree of its branch, but never
stages or commits it. Stop there and report the paths and a suggested commit
message. The owner reviews, commits it signed on the same branch and pushes.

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

- `plinth-domain` (`crates/domain`) is pure: no I/O, no clock, no file system.
- `plinth-app` (`crates/app`) holds the use cases and the ports they need.
- `plinth-cli` (`crates/cli`) holds the command-line and file-system adapters.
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
