# 0003 - CLI argument parser

- Status: accepted
- Date: 2026-11-30
- Deciders: danpamine
- Spec: docs/SPEC.md R-001, R-002, R-006, section 5 and section 7 Q7
- Rules: PF-008 (owner decides), PF-009 (written reason)

## Context

plinth is a command-line tool. Its first two commands are fixed by the
spec: `plinth new <name> --api <stack> [--web angular] [--locales
en,pt-BR,es] [--signer-key <public-key-file>] [--packs-dir <dir>]`
(R-001, R-002) and `plinth update --check` (R-006). The parser lives in
`plinth-cli`, the command-line adapter, and must not pull I/O or clock
concerns into the use cases.

The parser is a new dependency. PF-009 requires a written reason, and
`deny.toml` requires its license to be allowed and its graph to avoid
duplicate versions. The versions below were observed on 2026-11-30 and
are not pinned here; issue #28 pins the chosen parser when it wires the
command.

The surface is small: two subcommands, one positional, a handful of
options and one flag. The question is which parser fits that surface with
the smallest dependency cost.

## Candidates

### No dependency (`std::env::args`)

Zero crates. The adapter splits the argument vector itself and builds
help and error text by hand. Full control, but every parser concern
(short clusters, `--opt=value`, missing values, UTF-8 decoding, usage
text) is reimplemented and tested in `plinth-cli`.

### lexopt

A minimalist stream parser. 0.3.2 on 2026-02-28; repository pushed
2026-02-28; 16M downloads; MIT; MSRV not declared (builds on 1.99.1).
It adds one crate and zero transitive dependencies. It exposes a
`Parser` over `OsString` values, handles short and long options, short
clusters, `--opt=value` and missing values, and turns unknown arguments
into errors. It generates no help text and has no derive macro.

Its source declares
`#![forbid(unsafe_code)]`; a grep of `src/` finds `unsafe` only in two
comments, both in explanatory notes.

### pico-args

An ultra-simple parser. 0.5.0 on 2022-06-04; repository pushed
2023-10-19; 102M downloads; MIT; MSRV not declared. It adds one crate
and zero transitive dependencies. Like lexopt it is manual, but it has
had no release since 2022.

### argh

A derive-based parser optimised for code size, from Google. 0.1.19 on
2026-03-16; repository pushed 2026-05-27; 19M downloads; BSD-3-Clause;
MSRV not declared. Its default features pull `serde`; with
`default-features = false, features = ["help"]` it pulls 7 crates and
avoids a second `syn` version. It generates help and supports
subcommands through a derive macro. It is pre-1.0.

### bpaf

A parser with both derive and combinator APIs. 0.9.29 on 2026-11-12;
repository pushed 2026-11-12; 10M downloads; MIT OR Apache-2.0; MSRV
1.68. With the `derive` feature it pulls 6 crates (including its
proc-macro) and no runtime dependency. It generates help and shell
completion and supports subcommands. It is pre-1.0.

### clap

The standard parser. 4.6.10 on 2026-11-24; repository pushed
2026-11-26; 1.4B downloads; MIT OR Apache-2.0; MSRV 1.85. With the
`derive` feature and all defaults it pulls 17 crates; a reduced feature
set (`std`, `derive`, `help`, `usage`, `error-context`) pulls 10. It
generates help, suggestions, usage and shell completion, and validates
values. It is the most maintained and the heaviest.

## Comparison

### Maintenance

clap and bpaf are the most active (releases in November 2026). argh
and lexopt are stable but slow moving (last releases March and February
2026). pico-args is stale: no release since 2022 and no repository
push since 2023. None of the six is archived. Pre-1.0 status applies to
argh, bpaf, lexopt and pico-args.

### Dependency weight

Crates are counted with `cargo tree --edges normal`, excluding the
consuming crate. The feature set is the one plinth would actually use.

| Parser | Features | Crates | Runtime | License |
| --- | --- | --- | --- | --- |
| lexopt | default | 1 | 0 | MIT |
| pico-args | default | 1 | 0 | MIT |
| argh | default-features = false, help | 7 | 1 (argh_shared) | BSD-3-Clause |
| bpaf | derive | 6 | 0 | MIT OR Apache-2.0 |
| clap | default + derive | 17 | several | MIT OR Apache-2.0 |
| clap | std, derive, help, usage, err-ctx | 10 | several | MIT OR Apache-2.0 |

lexopt and pico-args add no transitive dependency and no proc-macro.
argh adds a runtime crate and proc-macro crates, and needs its `serde`
feature disabled to keep `deny.toml`'s ban on duplicate `syn` versions
clean. bpaf adds only proc-macro crates (build time). clap adds the
largest graph, including terminal colour and suggestion crates.

### Determinism

None of the six reads a clock, a random source or the environment while
parsing arguments. The parsed values are a function of `argv` only.
clap and argh also query the terminal for colour and width when
printing help; that affects output formatting, not the parsed result,
and is off in tests. lexopt and pico-args do not query the terminal.

### Fit

The required surface is `new`, `update --check`, a positional name,
`--api`, `--web`, `--locales`, `--signer-key`, `--packs-dir` and
`--check`. All six can express it. The differences are in help,
validation and subcommand dispatch:

- lexopt gives a stream of arguments and an error type. Subcommand
  dispatch, help text and value validation are written in `plinth-cli`.
  That is a small, explicit match for two commands.
- pico-args is similar but offers fewer conveniences and is unmaintained.
- argh generates help and subcommand dispatch from a derive macro, but
  its `serde` feature must be disabled and it is pre-1.0.
- bpaf generates help and dispatch and adds shell completion, which
  plinth does not need for v1.
- clap gives the richest help, suggestions and validation, at the
  highest dependency cost.

Validation timing is the same for every parser: `--api` names a stack that
is pack data (R-002), and that name is only meaningful once `--packs-dir`
is resolved, so any parser can only collect the string and plinth validates
it afterwards. A derive enum would not remove that work.

What lexopt gives up: generated help, suggestions and shell completion.
Help and error text are hand-written in `plinth-cli` and covered by tests.

## Recommendation

Approve lexopt 0.3.x for the parser. It is the smallest maintained
option that still provides a parser: one crate, zero transitive
dependencies and zero proc-macros, after excluding pico-args for being
unmaintained and the no-dependency option for lacking a parser. It
passes `cargo deny` cleanly on the repository's existing policy, is MIT
(already allowed) and forbids unsafe code (see the lexopt candidate).
Its stream model is a good fit for a command surface of two subcommands:
dispatch is an explicit `match`, help and error text are written in
`plinth-cli` and covered by tests, and the adapter stays small and
readable.

lexopt wins over having no dependency because `std::env::args` yields
`String` and panics when an argument is not valid UTF-8, while lexopt
works on `OsString`. That matters for `--packs-dir` and `--signer-key`,
which take paths. Short clusters, `--opt=value` and missing values would
otherwise be reimplemented in `plinth-cli` and covered to 100% line
coverage (R-024).

Fallbacks, if the surface grows or the maintenance picture changes:

- bpaf 0.9.x if derive ergonomics and generated help become worth 6
  crates and a proc-macro.
- clap 4.x if standard help, suggestions, value validation and shell
  completion are needed; cost is 10-17 crates.
- pico-args and argh are not recommended: pico-args is stale, and argh
  needs its default features disabled and is pre-1.0.

Issue #28 pins the exact lexopt version and its checksum-free source
through `Cargo.lock` and adds the parser module in `plinth-cli`.

## Consequences

- `plinth-cli` gains a small parser module with explicit subcommand
  dispatch, help text and error messages; it carries 100% line coverage.
- No transitive dependency is added, so `Cargo.lock`, the SBOM and the
  `cargo deny` graph stay minimal.
- Help wording and error messages become plinth's responsibility; tests
  assert the accepted forms and the rejection messages.
- Adding a command means editing the dispatch match and its tests.
- lexopt is pre-1.0; a breaking bump is reviewed like any other
  dependency, and the dispatch tests catch a changed error shape.
- If the command surface grows beyond a few subcommands, revisit this
  decision with a new ADR before switching to bpaf or clap.

## Spec impact

None. R-001 already fixes the command syntax and flags, and R-006 fixes
`update --check`. No requirement changes and no change-log entry is
needed.

## Sources

Observed on 2026-11-30. URLs are quoted, not pinned as versions.

- lexopt crate: <https://crates.io/crates/lexopt>
- lexopt repository: <https://github.com/blyxxyz/lexopt>
- pico-args crate: <https://crates.io/crates/pico-args>
- pico-args repository: <https://github.com/RazrFalcon/pico-args>
- argh crate: <https://crates.io/crates/argh>
- argh repository: <https://github.com/google/argh>
- bpaf crate: <https://crates.io/crates/bpaf>
- bpaf repository: <https://github.com/pacak/bpaf>
- clap crate: <https://crates.io/crates/clap>
- clap repository: <https://github.com/clap-rs/clap>

## Amendments

None.
