# 0002 - Template engine

- Status: proposed
- Date: 2026-11-30
- Deciders: danpamine
- Spec: docs/SPEC.md R-002, R-003, R-018, section 5 Q7
- Rules: PF-008 (owner decides), PF-009 (written reason)

## Context

R-002 makes packs data: a `pack.toml` and a `files/` tree, loaded at
runtime so `--packs-dir` can override the embedded copy. R-003 renders
placeholders into file names and contents. R-018 requires byte-identical
output for the same inputs on every supported platform. Rendering is a
pure function of a template and a placeholder map, so it belongs on the
inside of the hexagon: no clock, no file system and no process.

The engine is a new dependency. PF-009 needs a written reason, and
`deny.toml` needs the license to be in its allowlist and the graph to
avoid duplicate versions. The versions below were observed on 2026-11-30
and are not pinned here; issue #26 pins the chosen engine when it
implements rendering.

R-003 fixes the marker as `{{ ... }}`. That marker cannot work. The core
pack ships GitHub Actions workflows that use `${{ matrix.os }}`, Angular
templates that use `{{ title }}`, and Bash scripts that use `[[ ... ]]`
and `${#array[@]}`. The first contains R-003's own marker, the second is
the default Jinja mustache, the third is the Bash test syntax that rules
out the `[[ ]]` candidate, and the fourth contains the default comment
marker `{#`. A pack file containing any of them would be read as
template syntax. The marker is part of this decision, and changing it
changes R-003. The owner approves that change; the proposed wording is
in "Spec impact" below.

## Marker collision survey

The packs do not exist yet (issue #26 keeps pack content out of scope),
so the survey uses the 96 tracked text files that model the core pack:
`AGENTS.md`, `CLAUDE.md`, `.claude/`, `.opencode/`, `.devsecops/`,
`hooks/`, `config/`, `.github/`, `docs/adr/`, `docs/reviews/`, the root
`README.md`, `LICENSE`, `.gitignore`, `allowed_signers` and
`deny.toml`. The same counts over all 113 tracked text files are shown
too. The count is a literal substring scan, because the parser scans for
start markers; an end marker only matters inside a tag that a start
marker already opened.

| Variable | Block | Comment | Start hits: pack / all |
| --- | --- | --- | --- |
| `{{ }}` | `{% %}` | `{# #}` | 12 / 12 |
| `[[ ]]` | `[% %]` | `[# #]` | 114 / 149 |
| `<% %>` | `<%! !%>` | `<%# #%>` | 0 / 0 |
| `@@ @@` | `@@% %@@` | `@@# #@@` | 0 / 0 |
| `<\| \|>` | `<\|% %\|>` | `<\|# #\|>` | 0 / 0 |
| `« »` | `«% %»` | `«# #»` | 0 / 0 |

The Start hits column is the largest count among the three start
markers of the family. The default family is rejected: `{{` has 3 hits
(`${{` in `.github/workflows/ci.yml` and `docs/reviews/m0.md`), `{%` has
none and `{#` has 12 (`${#...}` in five shell files). `[[` is rejected
because 23 pack files use Bash `[[ ... ]]` (114 hits) and 25 use `]]`
(116 hits).

The `<%`, `@@`, `<|` and `«` families all have zero hits. `<%` is
chosen:

- All three starts share the prefix `<%`, so one guard on `<%` protects
  variables, blocks and comments.
- No language in the generated packs uses it: Java, Angular,
  TypeScript, YAML, Bash, Markdown and Maven XML do not.
- It reads as an embed marker and is easy to type.

The others are rejected on expected future content, not on today's
count. `@@` is also the variable closer, so no template could contain
it, and unified diffs and Ruby class variables use it. `<|` appears in
Mermaid inheritance arrows (`<|--`), which generated architecture docs
may use. `« »` would put a non-ASCII pair in every governance file and
is slow to type. Because the pack content is not written yet, this scan
becomes a test in issue #26 instead of a one-off measurement.

Chosen syntax: variables `<% name %>`, blocks `<%! ... !%>`, comments
`<%# ... #%>`. The line statement and line comment prefixes stay
disabled. `${{ ... }}`, `{{ ... }}` and `${# ... }` then pass through
verbatim and no raw block is needed.

## Candidates

### minijinja

A Jinja2 implementation in Rust by the author of Jinja2 and Flask.
3.1.0 on 2026-11-07; repository pushed 2026-11-29; 25 releases in the
last 12 months; Apache-2.0; MSRV 1.70. It renders runtime strings and
named templates, supports custom delimiters and raw blocks, does not
escape output by default, and its map value is a `BTreeMap` unless the
`preserve_order` feature is enabled. `UndefinedBehavior::Strict` fails
on an unknown placeholder and names it. Its default features add no
crates.

### tera

A Jinja2/Django engine. 2.4.0 on 2026-09-11; 15 releases in the last 12
months; MIT; repository pushed 2026-11-26. The 2.x line has no default
features and pulls only `serde` (two crates with `serde_core`). It
supports custom delimiters, renders runtime strings, errors on an
unknown variable, and its context is a `BTreeMap`. Auto-escaping is a
parameter of `render_str` and a suffix list for `render`; both must be
disabled for `.xml` and `.html` pack files.

### handlebars

A Handlebars implementation. 6.4.4 on 2026-08-12; five releases in the
last 12 months; MIT; MSRV 1.85. Its default features pull 34 crates. It
renders runtime templates, but its delimiters are fixed at `{{ }}` and
`{{{ }}}` with no configuration, it escapes HTML by default, and an
unknown variable renders as an empty string unless strict mode is
enabled.

### askama

A Jinja-like engine with compile-time templates. 0.16.1 on 2026-09-04;
nine releases in the last 12 months; MIT OR Apache-2.0; MSRV 1.88.
Templates are Rust types checked at compile time, and its derive pulls
17 crates, mostly for the build. It cannot render a template loaded from
a pack directory at runtime, which R-002 requires.

### Others

`tinytemplate` last released 1.2.1 on 2021-03-04 and was last pushed on
2024-05-31; its `{ }` syntax is not configurable. `ramhorns` is MPL-2.0,
outside the `deny.toml` allowlist.

## Comparison

### Maintenance

All four are active and none is archived. minijinja and tera release
often: 25 and 15 releases in twelve months, and both had a major line
start recently (3.x in October, 2.x in June). That is quick bug fixing
and also churn, so each bump is reviewed and the exact version is
pinned through `Cargo.lock`. handlebars is the slowest moving (five
releases) and the oldest (since 2014). askama is moderate (nine). Only
askama is pre-1.0.

### Determinism

None of the four reads a clock, a random source or the environment
while rendering. All substitute a placeholder map in a fixed order;
minijinja and tera use a `BTreeMap` by default, and the generation plan
is an ordered list, so neither variable iteration nor file order depends
on a hash seed. For all four the output is a byte function of the
template and the values, which is what R-018 needs.

Two settings are required with minijinja: `keep_trailing_newline(true)`,
because the default strips one trailing newline, and `trim_blocks` and
`lstrip_blocks` set explicitly to `false` so a future default change
cannot alter whitespace. handlebars needs a no-op escape function and
strict mode; tera needs its auto-escaping suffixes cleared.

### Dependency weight

Crates in the normal graph with default features, excluding the engine
itself, from `cargo tree --edges normal`:

| Engine | Crates | License |
| --- | --- | --- |
| minijinja | 0 | Apache-2.0 |
| tera | 2 | MIT |
| handlebars | 34 | MIT |
| askama | 17 (mostly build time) | MIT OR Apache-2.0 |

The 34 crates behind handlebars include `pest`, `pest_derive`,
`serde_json`, `thiserror`, `derive_builder` and `num-order`. The
`deny.toml` ban on multiple versions and the SBOM step both grow with
that graph. minijinja adds nothing beyond its own crate; `serde` is only
enabled if needed and plinth already reads `pack.toml` with it.

### Fit

R-002 needs runtime templates, which rules out askama. The chosen `<%`
syntax rules out handlebars, which cannot change delimiters, and leaves
minijinja and tera.

For both survivors, an unknown placeholder is an error that names it,
which satisfies the second acceptance criterion of issue #26. Both can
render a file name and a file content with the same call. Both keep
`${{ }}`, `{{ }}` and `${#...}` as literal text with the chosen syntax.

minijinja fits better on the details: no escaping unless a callback is
installed, no `serde` requirement to pass values (`Value::from_pairs`),
and a lower MSRV. tera's `render` escapes `.html` and `.xml` by default,
so a Maven POM or an Angular template would be corrupted unless that
list is cleared; that is a setting to remember, not a defect, but it is
one more way to get the wrong bytes.

## Recommendation

Approve minijinja 3.x with the `<%` syntax family above, and amend R-003
as proposed below. It is the only candidate that is runtime-driven,
delimiter-configurable, dependency-free by default, deterministic
without configuration and strict on unknown placeholders. tera 2.x is
the fallback if minijinja's release churn becomes a problem; its cost is
two crates and the auto-escaping setting.

The engine goes behind a small pure module that takes the template text
and the placeholder map. It may sit in `plinth-domain` or `plinth-app`
without changing the dependency direction; it must not read files, the
clock or the environment. The pack loader in `plinth-cli` supplies the
template text.

## Consequences

- Rendering is a pure function of text and values, so the use case can
  be tested without a file system and the same bytes are produced on
  Linux and macOS.
- minijinja adds no crates by default, keeps the SBOM and the
  `deny.toml` graph small, and its license is already allowed.
- The `<%` marker leaves GitHub Actions expressions, Angular
  interpolation and Bash syntax untouched, so pack files need no raw
  blocks.
- The pack writer must not use `<%` for anything else. A pack test that
  scans every embedded pack file for `<%` turns that rule into a build
  failure; issue #26 adds it.
- Issue #26 must be updated: its first acceptance criterion still says
  `{{`.
- The exact version and its checksum come from Cargo at implementation
  time, never from this document.
- A future bump is reviewed like any other dependency, and a release
  that changes default whitespace or escaping fails the golden test.

## Spec impact

`docs/SPEC.md` is protected. The owner changes R-003; this ADR only
proposes the text.

- **Requirement:** Placeholders (project name, root package, locales,
  signer) are `<% ... %>` markers rendered into file names and contents.
- **Acceptance:** Given `plinth new demo`, then a literal search for
  `<%` finds nothing in any generated file or file name.

The change log gains one line for the new marker.

## Sources

Observed on 2026-11-30. URLs are quoted, not pinned as versions.

- minijinja crate: <https://crates.io/api/v1/crates/minijinja>
- minijinja repository: <https://api.github.com/repos/mitsuhiko/minijinja>
- tera crate: <https://crates.io/api/v1/crates/tera>
- tera repository: <https://api.github.com/repos/Keats/tera>
- handlebars crate: <https://crates.io/api/v1/crates/handlebars>
- handlebars repository:
  <https://api.github.com/repos/sunng87/handlebars-rust>
- askama crate: <https://crates.io/api/v1/crates/askama>
- askama repository: <https://api.github.com/repos/askama-rs/askama>
- tinytemplate crate: <https://crates.io/api/v1/crates/tinytemplate>
- ramhorns crate: <https://crates.io/api/v1/crates/ramhorns>

## Amendments

None.
