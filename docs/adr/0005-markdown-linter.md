# 0005 - Markdown linter

- Status: accepted
- Date: 2026-11-30
- Deciders: danpamine
- Spec: docs/SPEC.md R-008, R-010, R-023, section 5 Q7
- Rules: PF-008 (owner decides), PF-009 (written reason)

## Context

R-023 requires a `markdown` pipeline step that lints all Markdown with
the default markdownlint rules (80 columns), without suppression comments
or relaxed configuration. R-010 assigns the step to `pre-commit` and
`ci`. R-008 requires one sha256 per supported platform for downloadable
tools. Section 5 (Q7) leaves the choice to this ADR and names a Node CLI
and a native binary as the two families to compare. PF-008 gives the
decision to the owner; PF-009 requires the written reason below.

The generated pipeline is shell based. Every extra runtime is a tool the
generated project must fetch, verify and keep current on Linux and
macOS. A linter that is one checksummed binary is cheaper to govern than
one that needs a language runtime and a package tree.

The versions quoted below are observations made on 2026-11-30. This ADR
does not pin them; issue #13 puts the chosen version and its hashes in
`versions.toml` at implementation time.

## Candidates

### markdownlint-cli2

A Node CLI around the reference `markdownlint` library. The npm metadata
shows 0.24.2, published 2026-11-20, `engines.node` of `>=22`, MIT, and
nine direct dependencies. The repository is active and not archived; its
latest tag is v0.24.2. It has no GitHub Release assets, so installation
is through npm, Homebrew, Docker or a GitHub Action.

### rumdl

A Rust linter and formatter that ships as one binary with no runtime
dependencies. The latest GitHub release is v0.3.10, published
2026-11-29. The repository is active and not archived; the license is
MIT. The project calls itself Beta while it formalises its compatibility
policy. It installs from a release tarball, Cargo, Homebrew, npm, pip or
a GitHub Action.

## Comparison

### Rule coverage

`markdownlint` enables all rules by default and MD013 defaults to a
line length of 80, including headings, tables and code blocks. The CLI2
wrapper passes those defaults through unchanged, so it matches R-023
exactly. It also exposes `noInlineConfig`, which ignores suppression
comments instead of trusting authors.

rumdl documents 91 rules: all 53 markdownlint rule IDs plus 38 extra
rules, most of them opt-in. MD013 defaults to `line-length = 80` and
`code-blocks = true`. Coverage is therefore complete by ID, but the
project documents deliberate differences from markdownlint, including
MD004 prevalence-based list style, MD010 `code-blocks = false`, MD027
`list-items = false`, MD051 `ignore-case = true` and extra MD013
exemptions. A parity file is needed before the step can claim R-023:
keep every rule enabled, keep MD013 at 80, set MD010 `code-blocks = true`,
MD027 `list-items = true` and MD051 `ignore-case = false`, and reject
inline disable comments.

### Maintenance

Both projects are active on 2026-11-30. CLI2 was first published in
2020 and is maintained by the author of the reference library; releases
are roughly monthly and the dependency tree is small. rumdl had eight
releases between 2026-11-10 and 2026-11-29 and a repository push on
2026-11-30. Frequent releases and Beta status mean a tighter review of
each bump, but also quick fixes. Both are MIT and neither is archived.

### Install cost

CLI2 needs a Node runtime: the current v22 line is 22.23.5
(2026-11-11) and the Linux x64 archive is 31,062,912 bytes before the
npm package tree. npm gives 235,502 bytes unpacked for the CLI itself
plus nine direct dependencies; a clean local install placed 88 packages
in the tree. The generated project would carry two install chains: Node
and npm packages.

rumdl ships one static binary. The v0.3.10 Linux and macOS tarballs are
between 8,104,967 and 9,234,925 bytes. There is no runtime, no npm tree
and no module resolution in the pre-commit path.

### Checksum availability

npm publishes a sha512 integrity and a sha1 shasum for CLI2, and npm
lock files carry integrity for transitive packages. Node publishes
`SHASUMS256.txt` for every runtime archive. Both chains are verifiable,
but the tool needs two sets of hashes and the npm tree changes with each
dependency bump.

The rumdl release API publishes a `sha256` digest for every asset and a
`.sha256` sidecar next to each tarball. Assets exist for Linux x64 and
ARM64 (gnu and musl) and macOS x64 and ARM64, which maps directly to one
hash per supported platform in `versions.toml` and `tools.lock`.

## Recommendation

Approve rumdl for the `markdown` step, subject to the parity guard in
the Rule coverage section. It removes a Node runtime from every
generated project, fits the one-hash-per-platform rule in R-008 and
still covers every markdownlint rule ID. The guard is a written reason
under PF-009: the only configuration allowed is the one that restores
markdownlint defaults and rejects suppression comments. Issue #13 must
test that a line over 80 columns fails in `pre-commit` and `ci`, that a
disabled rule or a raised limit fails, and that repository Markdown
passes. Before the step lands, compare its diagnostics with CLI2 on the
repository and a long-line fixture; if parity cannot be enforced, keep
CLI2 as the fallback and return here for a new decision.

## Consequences

- The generated pipeline needs one downloaded binary instead of a Node
  runtime and an npm tree; `tools.lock` stays small.
- The parity file and its self-tests become part of the core pack. They
  are stricter than rumdl defaults, so a future rumdl change to those
  defaults cannot silently relax R-023.
- Diagnostics may differ from the reference linter in the documented
  MD004, MD005, MD007, MD012, MD013, MD029 and MD037 cases. They are
  not bugs in the repo's Markdown, but they must be reviewed on a bump.
- Custom JavaScript rules are unavailable. R-023 does not ask for any.
- Version pins and hashes are added by issue #13, not by this ADR.

## Sources

Observed on 2026-11-30. URLs are quoted, not pinned as versions.

- npm metadata:
  <https://registry.npmjs.org/markdownlint-cli2/latest>
- npm publish times:
  <https://registry.npmjs.org/markdownlint-cli2>
- CLI2 repository:
  <https://api.github.com/repos/DavidAnson/markdownlint-cli2>
- markdownlint rules:
  <https://raw.githubusercontent.com/DavidAnson/markdownlint/main/doc/Rules.md>
- markdownlint README:
  <https://raw.githubusercontent.com/DavidAnson/markdownlint/main/README.md>
- Node checksums:
  <https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt>
- Node releases: <https://nodejs.org/dist/index.json>
- rumdl release assets:
  <https://api.github.com/repos/rvben/rumdl/releases/latest>
- rumdl repository: <https://api.github.com/repos/rvben/rumdl>
- rumdl README:
  <https://raw.githubusercontent.com/rvben/rumdl/main/README.md>
- rumdl comparison: <https://rumdl.dev/markdownlint-comparison/>

## Amendments

- 2026-11-30: issue #13 recorded the rumdl pin in a root `versions.toml`
  with the sha256 of each release tarball. Issue #15 replaced it with
  `.devsecops/tools.lock`, now the single source of the pipeline tool
  pins. The lock holds the sha256 of the extracted binary, which the
  `tools-lock` step verifies in `ci`. The name `versions.toml` stays
  reserved for the manifest of R-008.
