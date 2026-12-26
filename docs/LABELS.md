# Labels

This is the reference for every label of the repository, for maintainers and
the agents they assign. It is open to contributors only after a maintainer
says so. The board filters by label name, so the names do not change.

How the labels drive the work is in [PROJECT-BOARD.md](PROJECT-BOARD.md).

## Type

What kind of work the issue is.

- `type: task`: Small unit of work: one pull request, 4 hours or less.
- `type: spike`: Time-boxed research; the output is a written decision (ADR).
- `type: bug`: Something is broken compared to the spec.
- `type: feature`: New behavior proposed by the community (needs a spec
  first).
- `type: docs`: Documentation only.
- `type: chore`: Maintenance, tooling, CI, dependencies.

## Area

Which part of the repository it touches.

- `area: governance`: Pipeline, hooks, guard, AST rules, repository rules.
- `area: domain`: Pure model: packs, manifest, lock, file classes, plan.
- `area: app`: Use cases and ports.
- `area: cli`: Command line and file-system adapters.
- `area: packs`: Pack content for generated projects.
- `area: contracts`: Contracts of generated projects: schemas, catalogs,
  messages.
- `area: infra`: Release and runtime setup.
- `area: docs`: README, guides, runbooks, ADRs.

## Priority

How soon it is needed.

- `priority: high`: Do now; it blocks other work.
- `priority: medium`: Needed for the current milestone.
- `priority: low`: Later; nice to have.

## Size

How big it is. There is no size above M: split the issue first.

- `size: xs`: About 1 hour or less.
- `size: s`: About 2 hours.
- `size: m`: About 4 hours (the maximum for a task).

## Readiness (SDD)

SDD is Spec-Driven Development: the spec comes before the code.

- `sdd: ready`: Spec is complete; can start without asking questions.
- `sdd: needs-clarification`: Open questions remain; do not start yet.

## Who can take it

Who may work on an issue and what extra steps it needs.

- `needs decision`: A maintainer must decide before work starts.
- `maintainers only`: Needs signed protected-file commits or a maintainer
  decision.
- `touches: protected files`: Changes files only a signed maintainer commit
  may change.
- `good first issue`: Good for newcomers; small, clear and mentored.
- `help wanted`: Open to external contributors: comment to claim it.

## Triage and defaults

Labels used while sorting incoming issues.

- `needs triage`: New issue; a maintainer has not reviewed it yet.
- `duplicate`: This issue already exists.
- `invalid`: This does not seem right.
- `question`: Further information is requested.
- `wontfix`: This will not be worked on.
