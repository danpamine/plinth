# 0004 - Pack embedding

- Status: proposed
- Date: 2026-11-30
- Deciders: danpamine
- Spec: docs/SPEC.md R-002, R-018, R-019, section 4 and section 5
  Q7
- Rules: PF-008 (owner decides), PF-009 (written reason)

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

include_dir 0.7.4, MIT, MSRV 1.64. A proc-macro that expands
`include_dir!("$CARGO_MANIFEST_DIR/packs")` into a static `Dir` tree:
every file becomes an `include_bytes!` and every directory a sorted
slice of entries. Its default feature set is empty, so no file
metadata is embedded and no globbing code is pulled in; the loader
walks the tree itself. Entries are sorted inside the macro, so the
generated array is stable across hosts and file systems. It adds one
runtime crate with no transitive dependency.

### rust-embed

rust-embed 8.14.0, MIT, MSRV 1.80. A derive macro that embeds a
folder into a type and provides `get` and `iter`. It sorts entries by
file name, but file timestamps are embedded unless the
`deterministic-timestamps` feature is enabled. Its default graph
includes `walkdir`, `rust-embed-utils` and `sha2`, and it offers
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
plinth's own code, maintained and covered to 100% by plinth, with no
upstream fixes for edge cases such as non-UTF-8 paths or symlinks.

## Comparison

### Maintenance

include_dir is stable and small: 0.7.4, MIT, MSRV 1.64, one
proc-macro crate. rust-embed is more active and feature-rich: 8.14.0,
MIT, MSRV 1.80, with releases across the 8.x line. The build-script
option has no upstream maintenance; its cost is owned code in
`plinth-cli`.

### Dependency weight

Crates are counted with `cargo tree --edges normal`, excluding the
consuming crate. The feature set is the one plinth would actually use.

| Approach | Runtime crates | Build-time crates | License |
| --- | --- | --- | --- |
| include_dir | 1 | 1 (proc-macro) | MIT |
| rust-embed | 3 or more | proc-macro and its graph | MIT |
| build script | 0 | 0 | n/a |

include_dir adds no transitive runtime dependency. rust-embed pulls
`walkdir`, `rust-embed-utils` (with `sha2`) and the proc-macro graph
even in its basic form. The build script adds nothing, at the cost of
the code described above.

### Determinism

include_dir sorts entries in the macro and embeds no metadata unless
the `metadata` feature is enabled, which plinth does not enable. Its
paths are normalised to `/`. rust-embed sorts entries by file name but
embeds timestamps unless `deterministic-timestamps` is enabled, a
setting that must be remembered on every bump. The build script is
deterministic only if plinth sorts entries and avoids metadata itself.

### Fit

R-002 needs the whole directory tree available at runtime as data, not
code. include_dir provides exactly that: a `Dir` with `files()`,
`dirs()`, `entries()` and `get_file()`, enough to build a `Pack`. It
does not compress or guess MIME types, which packs do not need.
rust-embed provides more than is needed and carries features that must
be disabled to keep the graph and the behaviour minimal. The build
script works but reimplements a solved problem inside an adapter that
is supposed to stay small.

## Recommendation

Approve include_dir 0.7.x with its default feature set for the
embedded pack source. It is the smallest option purpose-built for this
job: one runtime crate, no transitive dependency, no timestamp by
default, sorted entries and paths normalised to `/`. rust-embed is the
fallback if binary size or compression becomes a concern; the build
script is the fallback if an external proc-macro is unacceptable.
Issue #28 adds the adapter and pins the exact version through
`Cargo.lock`.

## The `--packs-dir` option

- Embedded source: `plinth-cli` declares
  `static EMBEDDED_PACKS: Dir<'_> = include_dir!("$CARGO_MANIFEST_DIR/packs");`.
  That directory contains one subdirectory per pack (`core/`,
  `api-java/`, and so on), each with a `pack.toml` and a `files/`
  tree.
- Port: `plinth-app` defines a pack source trait that returns packs.
  `plinth-cli` implements it twice: `EmbeddedPackSource` over
  `EMBEDDED_PACKS` and `FilesystemPackSource` rooted at the override
  path.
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

## Consequences

- `plinth-cli` gains one runtime crate (MIT, no transitive
  dependency) and a proc-macro at build time.
- The embedded packs live under `crates/cli/packs/` and are part of the
  crate's source tree.
- `--packs-dir` is the only override. There is no per-pack override and
  no merging of embedded and filesystem packs.
- A pack that needs an empty directory must declare it in `pack.toml`,
  because the loader records files, not directories.
- Symlinks in an override tree are rejected, so a development tree that
  relies on them must be materialised first.
- Switching to rust-embed or to a build script later changes only the
  adapter; the port and the use case stay the same.

## Spec impact

None. R-002 already requires embedding and the override; this ADR
records the mechanism and the behaviour of `--packs-dir`. No
requirement changes and no change-log entry is needed.

## Sources

Observed on 2026-11-30. Versions are not pinned here; issue #28 pins
the chosen one through `Cargo.lock`.

- include_dir crate: <https://crates.io/crates/include_dir>
- include_dir repository:
  <https://github.com/Michael-F-Bryan/include_dir>
- rust-embed crate: <https://crates.io/crates/rust-embed>
- rust-embed repository: <https://github.com/pyrossh/rust-embed>

## Amendments

None.
