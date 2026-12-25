# Contributing to plinth

plinth is a Rust command-line tool that creates governed monorepos from
packs. It follows its own rules, which are strict on purpose and enforced by
machine.

## Find work

- Open the Project board and look at the **Ready** column. Ready means that
  the spec is complete (`sdd: ready`) and no blocker is open.
- External contributors take only issues labeled `good first issue` (small,
  clear and mentored) or `help wanted`, and none that needs a protected file.
- Issues labeled `maintainers only` or `touches: protected files` are for
  maintainers.
- Claim an issue by commenting on it. The maintainer assigns it to you. Work
  on one issue at a time, and say so if you stop.
- Read its `Dependencies` section. Do not start while a blocker is open.

To propose something that has no issue yet, open one and describe it.

## Set up

1. External contributors fork the repository on GitHub and clone the fork.
2. Install [rustup](https://rustup.rs/). It reads the toolchain version from
   `rust-toolchain.toml`.
3. Enable the git hooks once per clone:
   `git config core.hooksPath hooks`.
4. Install the pinned tools with
   `TOOLS_BIN="$HOME/.local/bin" .devsecops/install-tools.sh`, and keep that
   directory in your `PATH`. Every download is checked against
   `.devsecops/tools.lock`.

The `pre-push` hook runs the pipeline on every push, and a failing step
blocks the push. To run it without pushing, use
`.devsecops/runner.sh pre-push`.

## Issue and pull request flow

1. Read the whole issue and the parts of `docs/SPEC.md` that it cites.
2. Start a branch from the remote main, never from a stale copy:
   `git fetch origin`, then
   `git switch --no-track -c <issue>-<slug> origin/main`, for example
   `5-commit-msg-hook`. In a fork, first update its `main` with **Sync fork**
   on GitHub.
3. Write the tests of the Verification section first. Then write the least
   code that makes them pass.
4. Stay inside the issue. Do not touch what it lists under Out of scope.
5. If the issue is unclear or contradicts the spec, ask in a comment. Do not
   guess. A change in behavior starts in `docs/SPEC.md`, approved by the
   maintainer.
6. Push once, at the end: `git push -u origin HEAD`. Open a pull request into
   `main` with the template and `Closes #<issue>`.
7. The maintainer reviews and merges. Answer a review with new commits. Do not
   rebase, amend or force-push, and do not create merge commits. If your
   branch is behind `main`, say so in the pull request.

One issue gets one pull request.

## Commits

- Atomic: one logical change each.
- Format: `type(scope): description`, in English, at most 72 characters.
- The scope comes from `config/commit-scopes.txt`.
- Summary line only: no body and no trailers, not even `Co-Authored-By`.
  Credit co-authors in the pull request description.

Example: `feat(cli): add new command`

## The quality bar

- All repository content is English. Markdown lines have at most 80 columns.
- Acceptance criteria become tests before the code. Tests never use the
  network or the real clock.
- Line coverage is 100%, with no exclusion annotations.
- No lint suppression, skipped tests or relaxed configuration. Fix the cause.
  Clippy warnings are errors.
- A new dependency needs a written reason: what it solves, why the standard
  library is not enough, and what it costs to maintain.
- No secrets or personal data in commits, logs, fixtures or test data.
- Dependencies point one way: `cli` to `app` to `domain`
  (`docs/adr/0001-hexagonal-workspace.md`).

When a hook or a check fails, read the message and fix the cause. Never
bypass a check.

## Propose a new AST rule

Layer rules are a dependency table plus AST rules (ER-010), and a review
comment that repeats becomes a rule. The rules are ast-grep rules under
`config/ast-grep/rules/`, and `docs/AST-RULES.md` lists each one with its
reason.

1. Open an issue. Name the review comment that came up twice, or the
   requirement that the rule enforces, and give one failing and one passing
   example.
2. The maintainer triages it and marks it `sdd: ready`.
3. The pull request adds the rule `config/ast-grep/rules/<id>.yml`, its test
   `config/ast-grep/tests/<id>-test.yml` with `valid` and `invalid` examples,
   and an entry in `docs/AST-RULES.md` with the id and the reason.

The rule and test files are protected, so the maintainer commits them.

## Protected files

Some files define the rules, so they change only in a commit signed by a
maintainer whose key is in `allowed_signers`. The `guard` step enforces the
list, which is in `AGENTS.md` under "Protected files".

If your change needs one of them:

1. Write the change in your working tree. Do **not** commit it.
2. Finish the rest of the issue and open the pull request.
3. Put the proposed diff in the pull request description. The maintainer
   commits it, signed, on your branch.

## Using AI agents

You may use an AI agent. It reads `AGENTS.md` and follows the same rules, and
you are responsible for every line you submit.

## Security

Do not open a public issue for a vulnerability. Follow
[SECURITY.md](SECURITY.md).

## License of contributions

plinth is licensed under [Apache-2.0](LICENSE).

- By section 5 of that license, a contribution that you intentionally submit
  for inclusion is under Apache-2.0, unless you explicitly state otherwise.
- By submitting it, you confirm that you wrote it or have the right to submit
  it under those terms.
- There is no contributor license agreement (CLA), no copyright assignment and
  no sign-off trailer. You keep the copyright in your changes.
- A contribution to a pack template is submitted with the generated-output
  permission of [OUTPUT-LICENSE.md](OUTPUT-LICENSE.md): the files that plinth
  writes into a generated project belong to that project.
