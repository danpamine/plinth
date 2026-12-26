# 0004 - Pack embedding

- Status: superseded by ADR-010
- Date: 2026-11-30
- Deciders: danpamine
- Spec: docs/SPEC.md R-002, R-018, R-019, section 4 and section 5
  Q7
- Rules: the owner decides; ER-003 (written reason)

## Context

R-002 makes a pack a directory with a `pack.toml` and a `files/` tree,
and requires packs to be embedded in the binary, with a `--packs-dir`
option overriding them for development. R-018 requires byte-identical
output for the same inputs on every supported platform. R-019 forbids
partial output, so a pack source that cannot be read must fail before
any file is written.

The embedding mechanism is an adapter concern. `plinth-cli` holds the
embedded packs; `plinth-app` sees only a pack source port. The
mechanism must not leak into the domain or the use cases, and it must
not introduce file order, clock, host path or metadata dependence into
the generated output.

Two things are decided here: how a directory tree enters the binary,
and how `--packs-dir` replaces it. Pack contents, rendering and the
lock file are covered by other issues; this ADR fixes only the
container.

## Candidates

### include_dir

include_dir 0.7.4, published 2024-06-17, MIT, MSRV 1.64. Repository
last pushed 2024-07-05. A proc-macro that expands
`include_dir!("$CARGO_MANIFEST_DIR/packs")` into a static `Dir` tree:
every file becomes an `include_bytes!` and every directory a sorted
slice of entries. Its default feature set is empty, so no file
metadata is embedded and no globbing code is pulled in; the loader
walks the tree itself. Entries are sorted inside the macro, so the
generated array is stable across hosts and file systems. It adds one
runtime crate with no runtime transitive dependency; the proc-macro
and its graph add four build-time crates.

### rust-embed

rust-embed 8.14.0, published 2026-11-11, MIT, MSRV 1.80. Repository
push date not observable: the crate's repository URL is
`https://pyrossh.dev/repos/rust-embed`, not a public GitHub
repository. crates.io marks the crate as passively maintained. A
derive macro that embeds a folder into a type and provides `get` and
`iter`. It sorts entries by file name, but file timestamps are
embedded unless the `deterministic-timestamps` feature is enabled. Its
graph includes `walkdir`, `rust-embed-utils` and `sha2`, and it offers
compression, MIME guessing and a debug mode that reads from disk.
Those features suit web assets; none is needed for packs, and the
debug mode would bypass the embedded data and work against R-018 if
used by mistake.

### Build script with `include_bytes!`

No new crate. A `build.rs` in `plinth-cli` walks the packs directory,
sorts the entries and writes a Rust source file with one
`include_bytes!` per file plus a static registry. The compiler then
embeds the bytes. This gives full control over ordering and metadata,
but the traversal, path normalisation and generated code become
plinth's own code, maintained by plinth.

## Comparison

### Maintenance

include_dir is stable but quiet: 0.7.4 on 2024-06-17, repository
pushed 2024-07-05. rust-embed is recent and feature-rich: 8.14.0 on
2026-11-11, but passively maintained. The build-script option has no
upstream maintenance; its cost is owned code in `plinth-cli`.

### Dependency weight

Measured in throwaway probes outside the repository with
`cargo tree --edges normal`. The feature set for rust-embed is the one
plinth would use: `deterministic-timestamps` only, no compression and
no debug mode. `cargo deny check` against the repository's `deny.toml`
was run on the include_dir probe (probe package licensed MIT).

| Approach | Crates in normal graph | License |
| --- | --- | --- |
| include_dir (default) | 5 | MIT |
| rust-embed (det. timestamps) | 25 | MIT |
| build script | 0 | n/a |

include_dir's single runtime crate is `include_dir`; its four
build-time crates are `include_dir_macros`, `proc-macro2`, `quote`
and `unicode-ident`. rust-embed's runtime side includes
`rust-embed`, `rust-embed-utils`, `walkdir`, `sha2` and
`same-file`; the rest are its proc-macro graph. include_dir adds
no runtime transitive dependency. rust-embed pulls
`walkdir`, `rust-embed-utils` (with `sha2`) and the proc-macro graph
even in its minimal form. `cargo deny check` on the include_dir probe
reported `advisories ok, bans ok, licenses ok, sources ok`.

### Determinism

include_dir sorts entries in the macro and embeds no metadata unless
the `metadata` feature is enabled, which plinth does not enable. Its
paths are normalised to `/`. rust-embed sorts entries by file name but
embeds timestamps unless `deterministic-timestamps` is enabled, a
setting that must be remembered on every bump. The build script is
deterministic only if plinth sorts entries and avoids metadata itself.

### Rebuild behaviour

A probe on the pinned toolchain (1.99.1) used an `include_dir!`
source that counted files. Adding `packs/core/extra.txt` and running
`cargo build` printed `Finished` and the binary still reported the old
count. After `touch src/main.rs`, the rebuild picked up the new file.
Removing the file triggered a rebuild in the same probe. On the stable
toolchain the nightly `track_path` calls in include_dir are compiled
out, so the directory is not tracked; the `include_bytes!` entries
that already exist are tracked, but a new file is not referenced until
the macro reruns.

The build script emits `cargo:rerun-if-changed` for the packs root
only. A probe added a nested file with only
`cargo:rerun-if-changed=packs` on the root; Cargo rebuilt and the
count changed, so the root entry is enough on the pinned toolchain.
Per-entry emission is not required.

### Fit

R-002 needs the whole directory tree available at runtime as data, not
code. include_dir provides exactly that: a `Dir` with `files()`,
`dirs()`, `entries()` and `get_file()`, enough to build a `Pack`. It
does not compress or guess MIME types, which packs do not need.
rust-embed provides more than is needed and carries features that must
be disabled to keep the graph and the behaviour minimal. The build
script is not a reimplementation of a solved problem: the same
traversal rules are required by `FilesystemPackSource`, so they are
written once and shared.

The build script's traversal can be shared with `FilesystemPackSource`
so the two do not drift: put the traversal (sorted by name, regular
files only, no symlinks, anything else is an error) in one function
and include it in `build.rs` with `#[path = "..."]`, or extract a
small crate used as both a normal and a build dependency. The first
keeps one copy of the rules but couples the build script to a source
file path; the second adds a crate to the workspace. That cost is the
price of choosing the build script.

## Recommendation

Approve a build script (`build.rs` in `plinth-cli`) for the embedded
pack source, with its traversal shared with `FilesystemPackSource`. It
adds zero crates, while include_dir adds five. It rebuilds when the
pack tree changes, which include_dir does not do for an added file on
the stable toolchain (probe). include_dir's last release is 2024-06-17.
Lines in `build.rs` are not counted by the coverage gate (probe), so
the 100% rule is not affected. The traversal rules have to be written
for `FilesystemPackSource` anyway, so the build script does not add a
new problem; it reuses the same function. include_dir stays the
fallback if an external proc-macro is preferred. Issue #28 adds the
adapter and pins nothing new, because no dependency is added.

## The `--packs-dir` option

- Embedded source: `plinth-cli`'s `build.rs` walks `packs/` and writes
  a generated registry to `OUT_DIR` (one `(relative path,
  include_bytes!)` entry per file). The binary includes it with
  `include!(concat!(env!("OUT_DIR"), "/packs.rs"))`.
  `EmbeddedPackSource` reads that registry. The directory contains one
  subdirectory per pack (`core/`, `api-java/`, and so on), each with a
  `pack.toml` and a `files/` tree.
- Port: `plinth-app` defines a pack source trait that returns packs.
  `plinth-cli` implements it twice: `EmbeddedPackSource` over the
  generated registry described in the first bullet, and
  `FilesystemPackSource` rooted at the override path.
- Precedence: when `--packs-dir <dir>` is given, `plinth-cli` uses
  `FilesystemPackSource` rooted there and does not read the embedded
  packs. When it is absent, it uses `EmbeddedPackSource`. There is no
  fallback from a failing or incomplete override tree to the embedded
  packs; the error propagates.
- Override layout: the same as the embedded one:
  `<dir>/<pack-id>/pack.toml` plus `<dir>/<pack-id>/files/`.
- Validation: the root must exist and be a directory; each pack
  directory must contain a valid `pack.toml`; `files/` is optional but
  must be a directory when present; pack ids must be unique; and the
  required packs (core and the selected API stack) must be present.
  Validation runs before any output is written, as R-019 requires.
- Traversal: both sources sort directory entries by name, read only
  regular files and do not follow symlinks; an entry that is neither a
  file nor a directory is an error. This makes an override tree produce
  the same ordering as the embedded source.
- Paths and bytes: relative paths use `/` separators in both sources,
  and file contents are read as bytes with no newline conversion.
- Determinism: both sources return each pack's file list sorted by
  relative path, and neither reads metadata or the clock. The use case
  renders files in that order.
- Development: editing files under the override tree is picked up on
  the next run without recompiling. Tests use the embedded source
  unless they pass a temporary directory.

## Coverage note

A throwaway copy of the repository outside the repo was given a
`crates/cli/build.rs` with an unreachable error branch. Running the
pipeline's coverage step (`cargo llvm-cov --workspace --locked
--fail-under-lines 100`) reported only `src/main.rs`; `build.rs` was
not in the report, and the 100% gate stayed green. Lines in a build
script are therefore not counted by the coverage step, while the
step's annotation scan still covers `build.rs`.

## Tests

- The embedded registry is guarded by a test that
  `EmbeddedPackSource` and `FilesystemPackSource` over
  `crates/cli/packs` return identical file lists and bytes. Issue #28
  adds it.

## Clippy note

A throwaway copy of the repository was given a shared module included
in `build.rs` with `#[path]` and in the library. When the module
exposed a public item that `build.rs` did not use, the clippy step
failed with `dead_code` (`-D warnings`). When the module exposed one
public function used fully by both sides, with private helpers used by
that function, clippy stayed clean. The shared module therefore has
one public entry point that both sides call.

## Consequences

- `plinth-cli` gains a `build.rs` and one shared traversal module
  with a single public entry point, and no new dependency. A change to
  the traversal rules changes both sources at once.
- The embedded packs live under `crates/cli/packs/` and are part of the
  crate's source tree.
- `--packs-dir` is the only override. There is no per-pack override and
  no merging of embedded and filesystem packs.
- A pack that needs an empty directory must declare it in `pack.toml`,
  because the loader records files, not directories.
- Symlinks in an override tree are rejected, so a development tree that
  relies on them must be materialised first.
- Switching to include_dir or rust-embed later changes only the
  adapter; the port and the use case stay the same.

## Spec impact

Decision recorded: the owner chose Option A and R-002 was amended on
2026-11-30 (change-log entry in `docs/SPEC.md`). The options below
are retained as history. No change is made to `docs/SPEC.md` here
because it is protected; the owner commits it.

Option A - reword R-002's acceptance to match this ADR: "Given a
directory that contains one subdirectory per pack, each with a valid
`pack.toml`, including the core pack and the selected API stack, when
it is passed with `--packs-dir`, then `plinth new` can use it without
changing Rust code." Trade-offs: one packs root concept, simple
validation, and identical embedded and override layouts. The cost is
that a developer iterating on one pack must provide a full packs root.
A checkout developer passes `--packs-dir crates/cli/packs`, which is
already a complete root; a pack author outside the repository copies
the tree.

Option B - allow `--packs-dir` to point at a single pack directory: if
the directory contains a `pack.toml` directly, it overrides only that
pack and the embedded copies of the others are used. Trade-offs:
easier single-pack iteration, but it adds a second layout, partial
overrides and merge rules, and it conflicts with the "no merging"
consequence above. Validation and determinism become more complex.

Recommendation: Option A, unless the owner prefers single-pack
iteration.

## Sources

No dependency is added, so there is nothing to pin through
`Cargo.lock`. include_dir and rust-embed are recorded here for
comparison only.

- include_dir crate: <https://crates.io/crates/include_dir>
- include_dir repository:
  <https://github.com/Michael-F-Bryan/include_dir>
- rust-embed crate: <https://crates.io/crates/rust-embed>
- rust-embed repository: <https://pyrossh.dev/repos/rust-embed>

## Amendments

None.
