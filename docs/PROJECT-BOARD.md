# Project board

plinth tracks its work in one GitHub Project, Project 3:
<https://github.com/users/danpamine/projects/3>. This document is for
maintainers and the agents they assign. It is open to contributors only after
a maintainer says so.

The labels are listed in [LABELS.md](LABELS.md).

## Fields

Project 3 has one custom field, Status, with the options Backlog, Ready,
In progress, In review and Done.

Priority, size and type are labels, not fields. The Milestone column is the
built-in field.

## What each status means

- **Backlog:** the issue cannot start yet, or has not been moved to Ready.
  This status is not the `Backlog` milestone.
- **Ready:** work can start now (see below).
- **In progress:** the owner has assigned the issue and moved the card.
- **In review:** the pull request is open and waits for the owner.
- **Done:** the work is merged or otherwise finished, and the issue is closed.

## What "Ready" means

An issue is ready only when both are true:

- it has the label `sdd: ready`;
- it has no open blocker in its Dependencies section.

Ready does not depend on the milestone.

## How to pick the next issue

1. Open the Ready column.
2. Take the first card, in the order below, that you may do. The labels under
   "Who can take it" say who may.
3. Wait for the owner to assign it and move it to In progress. External
   contributors claim it in a comment first.

The cards are ordered by:

1. Milestone, the earliest version first and `Backlog` last.
2. Priority, high before medium before low.
3. How many issues it unblocks, the most first.
4. Issue number, the lowest first.

## Release rule

A milestone is a version and its title is the tag. The release is a signed tag
of the owner. Each milestone has a review issue and a release issue. The
exception is the `Backlog` milestone, which has no release: an item leaves it
when a maintainer schedules it in a version.

A review finding that is not fixed in the review's own pull request slips and
becomes its own issue. An item that slips with high priority becomes a patch
release (the next patch version of that milestone); any other moves to the
next release.
