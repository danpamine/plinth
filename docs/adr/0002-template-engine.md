# 0002 - Template engine

- Status: superseded by ADR-010
- Date: 2026-11-30
- Deciders: danpamine
- Spec: docs/SPEC.md R-002, R-003, R-018, section 5 and section 7 Q7
- Rules: the owner decides; ER-003 (written reason)

## Context

R-002 makes packs data: a `pack.toml` and a `files/` tree, loaded at
runtime so `--packs-dir` can override the embedded copy. R-003 renders
placeholders into file names and contents. R-018 requires byte-identical
output for the same inputs on every supported platform. Rendering is a
pure function of a template and a placeholder map, so it belongs on the
inside of the hexagon: no clock, no file system and no process.

Names add a second constraint. A marker used in a pack path becomes part
of a file name, so it has to survive shells, globs and operating-system
rules as well as the parser. The content survey and the name survey
below are therefore separate.

The engine is a new dependency. ER-003 needs a written reason, and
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
too. This ADR is excluded from both: it is not pack content and it
quotes the markers. The count is a literal substring scan, because the
parser scans for start markers; an end marker only matters inside a tag
that a start marker already opened.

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
- The current core pack uses none of it: Java, Angular, TypeScript,
  YAML, Bash, Markdown and Maven XML do not. JSP, ERB and ASP do, and
  the raw block below covers them.
- It reads as an embed marker and is easy to type.

The others are rejected on expected future content, not on today's
count. `@@` is both the variable opener and closer, so a content
template cannot contain it, and unified diffs and Ruby class variables
use it. That is why `@@` is kept for names only. `<|` appears in
Mermaid inheritance arrows (`<|--`), which generated architecture docs
may use. `« »` would put a non-ASCII pair in every governance file and
is slow to type. Because the pack content is not written yet, this scan
becomes a test in issue #26 instead of a one-off measurement.

Chosen syntax: variables `<% name %>`, blocks `<%! ... !%>`, comments
`<%# ... #%>`. The line statement and line comment prefixes stay
disabled. `${{ ... }}`, `{{ ... }}` and `${# ... }` then pass through
verbatim and no raw block is needed. If a pack must contain a literal
`<%`, for example a JSP, ERB or ASP file, it wraps that text in
`<%! raw !%> ... <%! endraw !%>` and the engine emits it verbatim.

## Placeholders in file names

R-003 renders names as well as contents. A content marker used in a pack
path becomes part of a file name, and `<%` brings `<`, `>` and `%` with
it. On Linux and macOS the names are legal, but unquoted `<` and `>` are
shell redirections, `%` is special to `printf` and to some job controls,
and every script that walks the pack has to quote the path. Native
Windows rejects `<` and `>`; native Windows is out of scope, but that is
a signal that the name syntax is hostile.

The same measurement applies to paths. The corpus is 96 pack proxy paths
and 113 tracked paths, or 109 and 127 distinct segments. The table
counts the distinct segments that contain the start token.

| Start | End | Pack segments | All segments |
| --- | --- | --- | --- |
| `<%` | `%>` | 0 | 0 |
| `@@` | `@@` | 0 | 0 |
| `@` | `@` | 0 | 0 |
| `__` | `__` | 0 | 0 |
| `[[` | `]]` | 0 | 0 |
| `{` | `}` | 0 | 0 |
| `%` | `%` | 0 | 0 |
| `<` | `>` | 0 | 0 |
| `$` | `$` | 0 | 0 |
| `~` | `~` | 0 | 0 |
| `#` | `#` | 0 | 0 |
| `_` | `_` | 1 | 1 |

Only the single underscore appears, in `allowed_signers`. Every other
candidate is zero today, so the choice turns on shell and operating
system safety and on future conventions, not on hits.

Four options:

1. Use the content marker in names too: `files/apps/<%project%>/`.
   One syntax and zero hits, but the pack tree stores `<`, `>`, `%`,
   and every shell walk over it has to quote the path.
2. Use a separate `@@` marker with a second template environment:
   `files/apps/@@project@@/`. That environment uses `@@` for variables,
   `@@%`/`%@@` for blocks and `@@#`/`#@@` for comments. `@` is not
   special to POSIX shells, globbing, brace expansion or Make, and it
   is valid on Windows. The cost is a second syntax, a second
   environment and control tags inside paths.
3. Use plain substitution of known `@@name@@` tokens:
   `files/apps/@@project@@/`. There is no second environment; a scanner
   replaces each known token and fails on an unknown or leftover `@@`.
   The cost is that a name cannot contain a block or a comment, so a
   conditional directory stays in `pack.toml`.
4. Keep the pack tree neutral and map paths in `pack.toml`:
   `files/apps/README.md` targets `apps/<%project%>/README.md`. Names
   stay ordinary, at the cost of one manifest entry per file and a tree
   that no longer mirrors the output.

Options 2 and 3 share the `@@project@@` convention, so the pack path has
no spaces and the path guard is the same. The probe shows that option 2
works: the engine accepts identical start and end delimiters and picks
`@@%` over `@@`. Option 3 is still simpler. It has one grammar
(`@@` + name + `@@`), one failure mode (an unknown or leftover token),
no second parse path and no control syntax in a file name. File names
do not need conditionals; a file that exists only for some inputs is
already a `pack.toml` concern.

Option 3 is recommended, with option 2 as the fallback if a pack needs a
conditional path segment. Options 1 and 4 are the single-marker
fallbacks. The owner decides.

The future packs do not make this closer. A TypeScript pack may use
Jest folders such as `__tests__`, a router may use `[id]`, and npm keeps
scoped packages under `@scope` inside `node_modules`, which is not
shipped. `@@` stays clear of all three: the first two use other
characters, and the third is a single `@` below an unshipped directory.

A rendered name is still a path. The renderer must reject a value that
contains `..`, starts with `/` or contains a NUL byte, and it must apply
the rendered segments only below the target directory. R-019 already
requires safe writes; this is the name-side rule.

## Candidates

### minijinja

A Jinja2 implementation in Rust by the author of Jinja2 and Flask.
3.1.0 on 2026-11-07; repository pushed 2026-11-29; 25 releases in the
last 12 months; Apache-2.0; MSRV 1.70. It renders runtime strings and
named templates, does not escape output by default, and its map value is
a `BTreeMap` unless the `preserve_order` feature is enabled. Custom
delimiters and raw blocks are core in 3.x; the `custom_syntax` feature
of 2.x no longer exists. Strict undefined handling fails on an unknown
placeholder and, with the `debug` feature, names it. With
`default-features = false` and `debug` it pulls no other crate. A
throwaway probe of that exact feature set, run on 2026-11-30 in a
temporary directory outside the repository, exercised the content
syntax, the raw block, the literal pass-through, the trailing-newline
setting, strict undefined handling, both `@@project@@` and
`@@ project @@`, and the `@@`/`@@%` name environment, and every check
passed.

### tera

A Jinja2/Django engine. 2.4.0 on 2026-09-11; 15 releases in the last 12
months; MIT; repository pushed 2026-11-26. The 2.x line has no default
features and pulls only `serde` (two crates with `serde_core`). It
supports custom delimiters, renders runtime strings, errors on an
unknown variable, and its context is a `BTreeMap`. Auto-escaping is a
render setting and a suffix list; both must be disabled for `.xml` and
`.html` pack files.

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

Two settings are required with minijinja: the trailing newline is kept,
because the default strips one, and block trimming and left stripping
are disabled explicitly, so a future default change cannot alter
whitespace. handlebars needs a no-op escape function and strict mode;
tera needs its auto-escaping suffixes cleared.

### Dependency weight

The measurement uses the exact feature set the project will use:
`minijinja = { version = "3.1.0", default-features = false,
features = ["debug"] }`. Custom delimiters and raw blocks are core in
3.x, so the `custom_syntax` feature of 2.x has no replacement. `debug`
is the only feature added, because it makes the unknown-placeholder
error name the variable; without it the error says only "undefined
value". `cargo tree --edges normal` on that manifest lists the crate and
nothing else. A full `cargo deny check` on the same manifest against
this repository's `deny.toml` reports `advisories ok, bans ok, licenses
ok, sources ok`: the only license is Apache-2.0, already allowed, and
no duplicate version is introduced.

Crates in the normal graph, excluding the engine itself, from
`cargo tree --edges normal`:

| Engine | Feature set | Crates | License |
| --- | --- | --- | --- |
| minijinja | `default-features = false`, `debug` | 0 | Apache-2.0 |
| tera | default | 2 | MIT |
| handlebars | default | 34 | MIT |
| askama | default | 17 (mostly build time) | MIT OR Apache-2.0 |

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
which satisfies the second acceptance criterion of issue #26. Both
render a file content, and both keep `${{ }}`, `{{ }}` and `${#...}` as
literal text with the chosen syntax. Names are handled by the
engine-independent `@@name@@` scanner, so they do not separate the two
engines.

minijinja fits better on the details: with `default-features = false`
and `debug` it adds no crate, it does not escape unless a callback is
installed, it accepts the placeholder map without `serde`, and its MSRV
is lower. tera escapes `.html` and `.xml` by default, so a Maven POM
or an Angular template would be corrupted unless that list is cleared;
that is a setting to remember, not a defect, but it is one more way to
get the wrong bytes.

## Recommendation

Approve minijinja 3.x with the `<%` family for contents, plain
`@@name@@` tokens for names, and amend R-003 as proposed below. It is
the only candidate that is runtime-driven, delimiter-configurable, adds
no crate with the planned feature set, is deterministic without
configuration and is strict on unknown placeholders. Names are
substituted by a small strict scanner, not a second template
environment; conditional files stay in `pack.toml`. tera 2.x is the
fallback if minijinja's release churn becomes a problem; its cost is
two crates and the auto-escaping setting.

The engine goes behind a small pure module that takes the template text
and the placeholder map. It may sit in `plinth-domain` or `plinth-app`
without changing the dependency direction; it must not read files, the
clock or the environment. The pack loader in `plinth-cli` supplies the
template text.

### Feature set

The probe confirms that `if`, `for` and raw blocks work with
`default-features = false` and `debug` only. Enabling `builtins`,
`macros`, `multi_template` or `loop_controls` adds no crate to
`cargo tree --edges normal`; each is a compile-time gate. The pack
renderer needs none of them: no filters, and derived values such as the
Java package directory are computed by plinth and passed as
placeholders. This keeps templates to substitution, conditionals and
raw blocks, and keeps the surface small and deterministic.

## Consequences

- Rendering is a pure function of text and values, so the use case can
  be tested without a file system and the same bytes are produced on
  Linux and macOS.
- minijinja adds no crate with the planned feature set
  (`default-features = false`, `debug`), keeps the SBOM and the
  `deny.toml` graph small, and its Apache-2.0 license is already
  allowed.
- The `<%` marker leaves GitHub Actions expressions, Angular
  interpolation and Bash syntax untouched, so pack files need no raw
  blocks.
- `<%` is the marker of JSP, ERB and ASP, so those tags are the likely
  literal text in a pack. The escape hatch is a raw block with the
  custom block delimiters, `<%! raw !%> ... <%! endraw !%>`, which the
  engine emits verbatim. A pack path must not contain a literal `@@`;
  the path guard rejects it rather than trying to escape a name.
- The pack writer must not use these markers for anything else: `<%` in
  a file content outside a raw block, and `@@` in a path outside a
  placeholder. A pack test scans every embedded pack file outside raw
  blocks for `<%` and every pack path for `@@name@@` tokens, failing on
  an unknown token; issue #26 adds it. The test covers only the
  embedded pack files, not plinth's own docs: this ADR and the spec
  quote the markers on purpose.
- File names use a plain `@@name@@` scanner, so there is no second
  template environment. An unknown or leftover token is an error, and
  the path guard rejects `..`, a leading `/` and a NUL byte in a
  rendered name. A conditional directory cannot be expressed in a name;
  that stays in `pack.toml`.
- A conditional on a flag missing from the map is an error (strict
  undefined), so `pack.toml` declares every flag and plinth always
  passes it, true or false.
- Block trimming and left stripping are off, so a block tag alone on a
  line leaves its line break and indentation in the output; pack authors
  place tags accordingly and the golden test catches mistakes.
- Issue #26 must be updated: its first acceptance criterion still says
  `{{`, and it does not mention the name marker.
- The exact version and its checksum come from Cargo at implementation
  time, never from this document.
- A future bump is reviewed like any other dependency, and a release
  that changes default whitespace or escaping fails the golden test.

## Spec impact

`docs/SPEC.md` is protected. The owner changes R-003; this ADR only
proposes the text.

- **Requirement:** Placeholders (project name, root package, locales,
  signer) are `<% ... %>` markers in file contents and `@@name@@`
  markers in file names, rendered into the generated tree.
- **Acceptance:** Given `plinth new demo` with the core pack, a literal
  search for `<%` finds nothing in any generated file, and a literal
  search for `@@` finds nothing in any generated file name. The core
  pack emits no literal `<%`; a future pack that does, through a raw
  block, is verified by that pack's golden test.

The change log gains one entry for the R-003 amendment. If the owner
prefers one marker everywhere, the single-marker fallbacks are option 1
(the content marker in names) and option 4 (a neutral pack tree mapped
in `pack.toml`), with the same acceptance using `<%` for both.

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
