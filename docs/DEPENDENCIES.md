# Dependencies

Registry of the dependencies of plinth, kept for ER-003: a new direct crate or
tool needs a written reason. The `dependencies` pipeline step compares this
file with the `Cargo.toml` files and with `.devsecops/tools.lock`.

Each entry is a `###` heading with the exact crate or tool name, followed by:

- **Solves**: what the dependency does for plinth.
- **Why not the standard library**: why the standard library or an existing
  dependency is not enough.
- **Maintenance cost**: what keeping it costs.
- **Reason**: the ADR, issue or spec text that introduced it. When no document
  records the choice of the tool itself, the entry says so.

## Rust crates

Direct dependencies in any crate `Cargo.toml`, including development and build
dependencies. Workspace members that depend on each other by `path` are not
third-party crates and have no entry.

No third-party crate is a direct dependency yet. ADR-002, ADR-003 and ADR-004
decide the first ones; each adds its entry in the pull request that adds the
crate.

## Tools

Every tool in `.devsecops/tools.lock`. Each is pinned there with a version, an
archive sha256 and a binary sha256 per platform (issue #97), so a version bump
means new hashes in a reviewed change to a protected file.

### rumdl

- **Solves**: lints the Markdown of the repository in the `markdown` step.
- **Why not the standard library**: Markdown rules (R-022) need a Markdown
  linter; ADR-005 compares rumdl with markdownlint-cli2 and picks rumdl.
- **Maintenance cost**: releases are frequent and the project calls itself
  Beta, so each bump needs a tighter review (ADR-005, Maintenance). It ships
  one static binary, with no runtime to install.
- **Reason**: ADR-005 and issue #13.

### ast-grep

- **Solves**: runs the AST rules under `config/` in the `astgrep` step.
- **Why not the standard library**: the layer and hygiene rules match syntax
  trees in several languages, which `grep` and `clippy` do not cover.
- **Maintenance cost**: a version bump can change rule matching, so the rule
  tests must pass after it.
- **Reason**: issue #11, and `docs/SPEC.md` section 4, which lists the ast-grep
  rules enforced on plinth itself.

### gitleaks

- **Solves**: scans for secrets in the `secrets` step.
- **Why not the standard library**: it ships the secret detection rules; they
  are not rewritten in the pipeline.
- **Maintenance cost**: a bump updates the lock hashes and the rule names the
  secret self-test expects.
- **Reason**: issue #10 asks for a secret scan and ER-009 forbids secrets in
  commits. ADR-008 keeps gitleaks.

### trivy

- **Solves**: checks the dependencies for known advisories in the
  `vulnerability` step.
- **Why not the standard library**: it needs an advisory database, which only
  a scanner provides.
- **Maintenance cost**: a bump updates the lock hashes; the step runs in `ci`
  only.
- **Reason**: issue #10 asks for a dependency vulnerability step. ADR-008
  rejects Trivy in favor of govulncheck; issue #198 removes it from the lock.

### cargo-deny

- **Solves**: enforces `deny.toml` in the `rust-deny` step.
- **Why not the standard library**: Cargo does not check licenses, bans or
  sources.
- **Maintenance cost**: no `x86_64-apple-darwin` asset exists in the pinned
  release, as `tools.lock` notes.
- **Reason**: issue #8. ADR-008 replaces it with go-licence-detector for the
  license check; issues #195 and #198 remove it.

### cargo-llvm-cov

- **Solves**: measures line coverage in the `coverage` step (R-023).
- **Why not the standard library**: `cargo test` does not report coverage.
- **Maintenance cost**: it depends on the LLVM tools of the pinned toolchain,
  so a toolchain bump can need a new version.
- **Reason**: issue #9 asks for the 100% line gate, and the Coverage note of
  ADR-004 names the `cargo llvm-cov` command the step runs. ADR-008 replaces
  it with the Go toolchain; issues #195 and #198 remove it.

### cargo-cyclonedx

- **Solves**: writes the CycloneDX SBOM in the `sbom` step.
- **Why not the standard library**: Cargo does not produce an SBOM.
- **Maintenance cost**: a bump updates the lock hashes; the SBOM self-test
  checks the output.
- **Reason**: issue #10 asks for an SBOM. ADR-008 replaces cargo-cyclonedx
  with cyclonedx-gomod; issues #195 and #198 remove it.
