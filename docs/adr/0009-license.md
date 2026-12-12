# 0009 - License of plinth and of generated output

- Status: proposed
- Date: 2026-12-11
- Deciders: danpamine
- Spec: none; no requirement of `docs/SPEC.md` covers the license
- Rules: the owner decides; ER-006 (no trailers); ER-007 (protected files)

## Context

The repository carries an MIT `LICENSE` and `Cargo.toml` says
`license = "MIT"`. No ADR records the choice, and there is no
`CONTRIBUTING.md`. The owner expects contributions from outside, such as
new languages or new architectures, even if few arrive.

ER-006 allows a summary line only, with no trailers, so a Developer
Certificate of Origin sign-off is not available. A contributor license
agreement (CLA) would add a signature and bookkeeping for every
contributor. The inbound terms must therefore come from the license
itself or from a short statement in `CONTRIBUTING.md`.

Vacant faced the same constraint. Its ADR-002
(`voidxpurple/vacant`, `docs/adr/0002-license.md`) chose Apache-2.0 for
its express patent grant and for its section 5, which licenses a
contribution under the same terms without a CLA or a trailer. This ADR
starts from that reasoning. Three facts differ for plinth:

- plinth copies template files from its packs into the projects it
  generates. Vacant ships no such output.
- plinth is a Rust workspace, so the `license` field of each `Cargo.toml`
  carries the choice, and `MIT OR Apache-2.0` is a candidate that Vacant
  did not weigh.
- plinth is open to contributions from anyone. Vacant limited them to its
  own community for now.

All license quotes below come from the license texts listed in Sources,
with the section.

## Options

### (a) MIT

> Permission is hereby granted, free of charge, to any person obtaining
> a copy of this software [...] to deal in the Software without
> restriction, including without limitation the rights to use, copy,
> modify, merge, publish, distribute, sublicense, and/or sell copies of
> the Software [...] subject to the following conditions: The above
> copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software. (S1)

MIT is short and familiar. Its text has no patent clause and no
contribution clause, so the inbound terms would rest on a statement in
`CONTRIBUTING.md` and on the GitHub Terms of Service (S5):

> Whenever you add Content to a repository containing notice of a
> license, you license that Content under the same terms [...]
> (S5, section D.6)

That rule holds for contributions made through GitHub only.

### (b) Apache-2.0

Section 3 grants an express patent license from each contributor, which
ends for a party that sues over the work:

> each Contributor hereby grants to You a perpetual, worldwide,
> non-exclusive, no-charge, royalty-free, irrevocable [...] patent
> license to make, have made, use, offer to sell, sell, import, and
> otherwise transfer the Work [...] If You institute patent litigation
> against any entity [...] alleging that the Work or a Contribution
> incorporated within the Work constitutes direct or contributory
> patent infringement, then any patent licenses granted to You under
> this License for that Work shall terminate as of the date such
> litigation is filed. (S2, section 3)

Section 5 gives the inbound terms in the license itself:

> Unless You explicitly state otherwise, any Contribution intentionally
> submitted for inclusion in the Work by You to the Licensor shall be
> under the terms and conditions of this License, without any
> additional terms or conditions. (S2, section 5)

Section 6 grants no trademark rights beyond describing the origin of
the work. The costs are a longer text and the redistribution conditions
of section 4: a copy of the License, notices on modified files, the
retained notices, and the `NOTICE` file when the work has one (S2,
section 4).

### (c) MIT OR Apache-2.0

The recipient picks either license. This is the common choice in the
Rust ecosystem, and it lets code flow into projects that accept only
one of the two. Its costs for plinth:

- Two license texts and two files to keep in step.
- Section 5 of Apache-2.0 covers a contribution only under the Apache
  terms. A contribution under both licenses needs a sentence in
  `CONTRIBUTING.md`, which is the same prose basis that MIT has alone.
- A recipient who takes the MIT choice drops the patent grant of
  section 3, so the benefit that motivated Apache-2.0 is optional for
  everyone who uses plinth.

### Excluded: GPL and AGPL

Copyleft is out, because its terms would follow the copied templates
into every generated project: the GPL requires that "You must license
the entire work, as a whole, under this License to anyone who comes into
possession of a copy" (S3, section 5(c); the AGPL-3.0 has the same
clause in its section 5(c), S3).

## Comparison

- Patent grant: MIT none (S1); Apache-2.0 yes (S2, section 3); dual only
  if the recipient picks Apache-2.0.
- Inbound terms: MIT prose and S5; Apache-2.0 in the license (S2,
  section 5); dual prose plus S2 section 5 for the Apache half.
- Conditions on copies: MIT notice in all copies or substantial portions
  (S1); Apache-2.0 section 4 conditions (S2); dual: the recipient's pick.
- Texts to maintain: MIT one; Apache-2.0 one; dual two.

## Decision

**Adopt Apache-2.0**, identified as `Apache-2.0` by SPDX (S4), for plinth.
The reasons are the ones of Vacant's ADR-002 and they carry over: the
express patent grant of section 3 and the inbound terms of section 5,
which work with no CLA and no trailer. `MIT OR Apache-2.0` is rejected
because it keeps the patent grant optional and doubles the texts for a
contribution flow that Apache-2.0 alone already covers.

### Inbound contribution terms

By section 5 a contribution intentionally submitted for inclusion is
under Apache-2.0 unless its author says otherwise. `CONTRIBUTING.md`
states this in plain words and adds that the contributor wrote the
change or has the right to submit it under those terms. This is the
certification a DCO asks for, without its trailer. There is no CLA and no
copyright assignment: contributors keep their copyright in their changes.

### Generated output

The files that plinth writes into a generated project belong to that
project. The generated project picks its own license by its own ADR, and
no notice of plinth's license is required in the generated files. The
core pack ships no `LICENSE`.

This statement does not follow from the license text alone. Copying
template files from the packs is a reproduction of the Work, and section
4 asks anyone who distributes copies to give recipients a copy of the
License and to retain its notices (S2, section 4). MIT asks for its
notice "in all copies or substantial portions" (S1). So the statement is
a separate permission that the copyright holders give for the output of
plinth. The follow-up task writes it in a file of the repository, and
`CONTRIBUTING.md` says that a contribution to a pack template is
submitted with that permission. Without it, a generated project would
have to carry plinth's notices.

## Consequences

Easier: the license grants patent rights, reserves the project name and
states the inbound terms in its own text. A contributor needs no CLA, no
signature and no trailer. A generated project starts free of plinth's
license terms.

Harder: the Apache-2.0 text is longer. Whoever redistributes plinth
itself, as opposed to its output, keeps the notices and marks changed
files (S2, section 4). The output permission is one more text to keep in
step with the license.

Watch: a dependency whose license cannot be combined with Apache-2.0
(`cargo-deny` already checks licenses through `deny.toml`); a pack
template copied from a project with other terms; the wording of
`CONTRIBUTING.md` drifting from the license; and a contribution whose
author states other terms under section 5.

## Follow-up task

Accepting this ADR changes nothing by itself. A separate task, in a
signed commit because `LICENSE` is a protected path, makes these changes
together:

- Replace `LICENSE` with the Apache-2.0 text of S2.
- Set `license = "Apache-2.0"` in `[workspace.package]` of `Cargo.toml`.
- Add `CONTRIBUTING.md` with the inbound terms above.
- Record the generated-output permission in a file of the repository.
- Check that `deny.toml` still allows every license of the dependency
  graph, and that every file that names the old license is updated.

## Open points for the owner

- Whether the generated-output permission is a statement in `README.md`
  or a `NOTICE` file, or a separate no-attribution license for the pack
  files. Each works; the choice changes which file the task writes.
- Whether the owner wants legal review of the output permission before
  the follow-up task. This ADR is a technical record, not legal advice.

## Sources

All sources accessed 2026-12-11.

- S1: MIT License text, from the SPDX license list data:
  <https://raw.githubusercontent.com/spdx/license-list-data/main/text/MIT.txt>.
- S2: Apache Software Foundation, "Apache License, Version 2.0":
  <https://www.apache.org/licenses/LICENSE-2.0.txt>.
- S3: GNU General Public License, version 3, and GNU Affero General
  Public License, version 3, from the SPDX license list data:
  <https://raw.githubusercontent.com/spdx/license-list-data/main/text/GPL-3.0-only.txt>
  and
  <https://raw.githubusercontent.com/spdx/license-list-data/main/text/AGPL-3.0-only.txt>.
- S4: SPDX, "Apache License 2.0": <https://spdx.org/licenses/Apache-2.0.html>.
- S5: GitHub Terms of Service, section D.6, "Contributions Under
  Repository License":
  <https://docs.github.com/en/site-policy/github-terms/github-terms-of-service>.
- S6: Vacant ADR-002, "License and contribution terms":
  `voidxpurple/vacant`, `docs/adr/0002-license.md`.
