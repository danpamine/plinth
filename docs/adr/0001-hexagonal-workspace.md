# 0001 - Hexagonal Cargo workspace

- Status: superseded by ADR-010
- Date: 2026-11-29
- Deciders: danpamine

## Context

plinth creates and updates governed monorepos. Its rules - packs, the
versions manifest, the lock file, file classes and the generation plan -
must be testable without a terminal, a file system or a clock. The tool
will gain more adapters over time: the command line now, and possibly
other entry points later. Without a compiler-enforced boundary, I/O and
CLI concerns leak into the rules, and tests need a real file system to
exercise decisions that are pure.

The spec fixes the style in section 4: hexagonal architecture inside a
Cargo workspace, with the dependency direction `cli → app → domain`.
This decision covers plinth's own source tree, not the layout of the
projects it generates.

## Decision

plinth is a Cargo workspace with three crates:

- `plinth-domain` holds the model: packs, the versions manifest, the lock
  file, file classes and the generation plan. It is pure: no I/O, no
  clock and no file system.
- `plinth-app` holds the use cases (`new` and `update-check`) and the
  ports they need: a pack source and a file system.
- `plinth-cli` holds the command-line adapter, the file-system adapter
  and the embedded packs.

The domain and the use cases are the inside of the hexagon. The CLI and
the file system are adapters at its edge.

Dependencies point one way:

```text
cli → app → domain
```

`plinth-cli` may depend on `plinth-app`, and `plinth-app` may depend on
`plinth-domain`. No crate may depend in the opposite direction. No
crate depends on `plinth-cli`, and `plinth-domain` depends on no other
workspace crate.

The workspace keeps the domain model and the use cases in library
crates. `plinth-cli` is the binary crate that wires the adapters and
starts the program.

Each crate lives in `crates/<layer>`: `crates/domain`, `crates/app` and
`crates/cli`. The package keeps the `plinth-` prefix, because package
names must stay unambiguous in the Cargo dependency graph, while the
directory does not repeat the project name.

The allowed edges will be recorded in
`config/architecture/dependencies.toml` and enforced by a test, so the
direction is checked by the build rather than by review alone.

## Alternatives considered

### Single binary crate with modules

This is the smallest start, but module privacy does not stop the domain
from importing the file system or the CLI. The boundary would be a
convention, not a rule.

### Two crates: a library and a binary

This separates the executable from the code under test, but it still
puts the domain model and the use cases in one crate. The pure rules and
the ports would share a dependency surface, and I/O could enter through
either.

### One crate per port and adapter

This maximizes isolation, but it multiplies crates before the ports are
stable and makes the workspace harder to navigate for a small tool. The
three-crate split gives the same dependency direction with fewer moving
parts.

## Consequences

- The domain is testable without a file system, a clock or a terminal,
  and its tests stay fast and deterministic.
- The use cases can be tested with in-memory implementations of the
  ports, while the CLI tests cover the adapters.
- Cargo makes an undeclared dependency impossible to use, and the
  architecture test fails when a declared dependency crosses the allowed
  direction.
- The workspace has more crates and more manifests than a single crate.
  Changes that cross a boundary touch more than one crate, which is the
  intended cost of the separation.
- Library choices for the CLI parser, template engine, pack embedding
  and Markdown linter are not part of this decision. They are recorded
  in separate ADRs.
- The Cargo workspace skeleton and the architecture test are delivered
  by issue #7.

## Amendments

- 2026-11-29: the crate directories moved from `plinth-<layer>` to
  `crates/<layer>`. Package names, the dependency direction and the rest
  of the decision are unchanged.
