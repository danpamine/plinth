# AGENTS.md

Instructions for AI coding agents working in the plinth repository. They apply
to Claude Code, OpenCode and the Antigravity CLI alike. `CLAUDE.md` only
imports this file.

plinth is a Go command-line tool that creates governed monorepos from
packs. `docs/SPEC.md` is the source of truth: when the code and the spec
disagree, the spec changes first, with the owner's approval. The spec is
a protected file: the agent proposes the change and stops.

The engineering rules (ER-001 to ER-011) are listed below. Issues cite them
by id.

## Working on an issue

1. Take only an issue that meets all of these conditions: it is labeled
   `sdd: ready`, its status is Ready or In progress on the Project board
   (the owner moves the card to In progress when assigning it), it is
   assigned to this session by the owner, and it has no open blocker in its
   Dependencies section.
2. Read the whole issue and the parts of `docs/SPEC.md` it cites.
3. Start a branch from the remote main, never from a stale local copy:
   `git fetch origin`, then
   `git switch --no-track -c <issue>-<slug> origin/main`, for example
   `5-commit-msg-hook`. When running multiple agents, give each agent its own
   worktree of the same repository (normal or bare clone) with
   `git worktree add --no-track -b <issue>-<slug> <path> origin/main`. Do not
   switch branches in a worktree that another agent uses. See
   `docs/runbooks/worktrees.md`. The `--no-track` keeps a plain `git push`
   from targeting `main`. Never commit on `main`.
4. Write the tests of its Verification section first, then the least code
   that makes them pass.
5. Do not touch anything listed under Out of scope. Do not start another
   issue.
6. If the issue is ambiguous or contradicts the spec, stop and report the
   question. Do not guess, and do not invent versions, numbers or sources.
7. When done, push the branch and open the pull request (see Git flow).
   Report what changed and how it was verified.

## Reporting

- Write nothing to GitHub except commits, pushes and the body of the pull
  request you were asked to open.
- One exception: a planning session that the owner opens may create and edit
  issues, milestones and labels on the owner's explicit request. It never
  posts a comment or a review.
- Never post a comment or a review on an issue or a pull request, by any
  command or API call. Report and ask the owner in the session. Do not
  paste diffs; the owner reads them in the editor.
- A protected change stays uncommitted in the working tree. List the
  changed paths and a suggested commit message in the session, never the
  diff (ER-007).

## Editing files

- Change any file, protected or not, only through the edit tools of your own
  tool.
- Never write a file with a script, a heredoc, a redirection (`>`, `>>`),
  an in-place flag (`sed -i`, `perl -i`) or `tee`.
- The permission rules of Claude Code and OpenCode deny the interpreters and
  the in-place flags, but heredocs and redirections stay open in the tools.
  For those the rule is by instruction, and the signed-commit guard is the
  control.
- Formatters and generators of the pipeline and of the Go toolchain (for
  example `gofmt` and `go mod tidy`) are allowed, because rewriting files is
  their documented function. Run them; do not reproduce their effect by
  hand.

## Git flow

- Commits are atomic: one logical change each.
- Format: `type(scope): description`, in English, at most 72 characters.
  The scope comes from `config/commit-scopes.txt`.
- Summary line only: no body and no trailers. Never add `Co-Authored-By`,
  `Claude-Session` or any other trailer, even when a tool does it by default.
- Enable the repository hooks once per repository (shared across worktrees):
  `git config core.hooksPath hooks`.
- When using worktrees, remove the worktree after the merge with
  `git worktree remove <path>`.
- Before pushing, check the last commits with `git log --format=%B`.
- Push the branch once, at the end of the task: `git push -u origin HEAD`.
  Then open a pull request into `main`:
  `gh pr create --base main --title "<issue title>" --body "Closes #<issue>"`.
  The owner reviews and merges it.
- Never rebase, amend or force-push, and never create merge commits: that
  would drop the owner's signatures. If the branch is behind `main`, stop and
  say so.

Example: `feat(cli): add new command`

## When a hook or a step fails (ER-011)

- Read the message, fix the cause and continue without waiting.
- Never bypass a check: no suppression, no `--no-verify`, no changed hook
  path, no disabled step.
- Stop and report only when the fix would break a rule or leave the issue
  scope.
- If the failing commit is yours, still local and not signed by the owner,
  you may drop it with `git reset` (never `--hard`) and commit again
  correctly, or add a new commit that fixes it.
- Never drop or rewrite a commit that is pushed or signed by the owner.
  Dropping your own unpushed, unsigned commit with `git reset` is the only
  history change allowed.

## Protected files

A protected file changes only in a commit signed by the owner. The agent may
write the proposed content in the working tree of its branch, but never
stages or commits it. Stop there and report the paths and a suggested commit
message. The owner reviews, commits it signed on the same branch (inside the
worktree of that branch when using worktrees) and pushes.

Protected paths:

- `AGENTS.md` and `CLAUDE.md`, at any depth (`**/AGENTS.md`)
- `docs/SPEC.md`
- `.claude/` and `.opencode/`, at any depth (`**/.claude/**`)
- `.agents/`, at any depth (`**/.agents/**`)
- `.devsecops/`
- `hooks/`
- `config/`
- `.golangci.yml`
- `.github/`
- `allowed_signers`
- `LICENSE`
- `OUTPUT-LICENSE.md`
- `CONTRIBUTING.md`
- `SECURITY.md`
- `tests/agents-parity.test.sh`

The `guard` pipeline step enforces this list.

## Architecture

Hexagonal inside one Go module, decided in ADR-001, kept by ADR-010 and
approved by the owner:

- `internal/domain` is pure: no I/O, no clock, no file system.
- `internal/app` holds the use cases and the ports they need.
- `internal/adapters` holds the command-line and file-system adapters and the
  embedded packs.
- `internal/testkit` holds helpers for tests. Only test files import it.
- `cmd/plinth` is the only `main`. It calls the adapter and holds no logic.
- Dependencies point one way: `cmd/plinth` to `internal/adapters` to
  `internal/app` to `internal/domain`.

## Engineering rules

- **ER-001 Spec first.** A behavior change starts in `docs/SPEC.md`,
  approved by the owner, before code follows.
- **ER-002 English only.** All repository content is English.
- **ER-003 Dependencies need a reason.** A new direct module or tool needs
  a written reason: what it solves, why the standard library is not enough,
  and its maintenance cost.
- **ER-004 Tests first.** Acceptance criteria become tests before the
  code. Tests never use the network or the real clock.
- **ER-005 No suppression.** No lint suppression, skipped tests, coverage
  exclusions or relaxed configuration. Fix the cause.
- **ER-006 Commits.** Atomic Conventional Commits in English: summary
  line only, at most 72 characters, no body and no trailers.
- **ER-007 Protected files.** They change only in a commit signed by the
  owner. Everyone else writes a proposal and finishes the rest.
- **ER-008 One issue, one pull request.** Stay inside the issue scope.
- **ER-009 No secrets.** No secrets or personal data in commits, logs,
  fixtures or test data.
- **ER-010 Architecture is tested.** Layer rules are a dependency table
  plus AST rules, enforced by the pipeline. A review comment that repeats
  becomes a rule.
- **ER-011 Fix, then go on.** Fix a failing hook or step yourself and
  continue. Stop only when the fix would break a rule or the issue scope.

## Quality rules

- 100% statement coverage on plinth itself, with no exclusion annotations.
- No lint suppression of any kind. Lint and `go vet` findings are errors.
- No comments in Go code, tests included: rename or extract until the code
  says what it does. The exceptions are a `//go:` directive, an `Example`
  output block and a one-line `// why:` comment of at most 100 characters
  that records a constraint the code cannot show. Open an issue instead of
  writing a TODO.
- All repository content is in English. Markdown lines have at most 80
  columns.
- Library and tool versions come from `go.mod` or the versions manifest at
  implementation time, never from memory or from this file.
- Run the pipeline in `pre-push` mode before pushing.
