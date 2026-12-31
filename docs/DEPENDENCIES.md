# Dependencies

Registry of the dependencies of plinth, kept for ER-003: a new direct module or
tool needs a written reason. The `dependencies` pipeline step compares this
file with `go.mod` and with `.devsecops/tools.lock`.

Each entry is a `###` heading with the exact module path or tool name, followed
by:

- **Solves**: what the dependency does for plinth.
- **Why not the standard library**: why the standard library or an existing
  dependency is not enough.
- **Maintenance cost**: what keeping it costs.
- **Reason**: the ADR, issue or spec text that introduced it. When no document
  records the choice of the tool itself, the entry says so.

## Go modules

Direct requirements in `go.mod` (excluding `// indirect`) and target modules of
`replace` directives. Local path replacements are not third-party modules and
have no entry.

### github.com/BurntSushi/toml

- **Solves**: decodes `pack.toml` in `internal/adapters` and reports unknown
  keys via `MetaData.Undecoded()`.
- **Why not the standard library**: Go's standard library has no TOML parser,
  and hand-rolling a full TOML parser for `pack.toml` risks spec drift and
  subtle parsing bugs.
- **Maintenance cost**: zero transitive dependencies (`go.mod` targets Go 1.18)
  and an MIT license. Bumps are reviewed with `go.mod`, `go.sum`, and this
  registry.
- **Reason**: issue #21 (strict `pack.toml` decoding in `internal/adapters`).

## Tools

Every tool in `.devsecops/tools.lock`. Each is pinned there for Linux x86_64
with a version, an archive sha256 and a binary sha256 (issue #97), so a version
bump means new hashes in a reviewed change to a protected file. A tool built
from its module has no archive and pins the binary only (ADR-008).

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
  trees in several languages, which `grep` and `golangci-lint` do not cover.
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

### golangci-lint

- **Solves**: lints the Go code of plinth.
- **Why not the standard library**: `go vet` checks far less, and every other
  linter would need its own tool and pin.
- **Maintenance cost**: a bump can add findings, so it is reviewed with the code
  it touches. It is GPL-3.0 and runs only as an external binary (ADR-008).
- **Reason**: ADR-008 and issue #198.

### cyclonedx-gomod

- **Solves**: writes the CycloneDX SBOM of the Go binary in the `sbom` step.
- **Why not the standard library**: Go does not produce an SBOM.
- **Maintenance cost**: a bump updates the lock hashes; the SBOM self-test
  checks the output.
- **Reason**: ADR-008 and issue #198.

### go-licence-detector

- **Solves**: checks the licenses of the Go dependencies against an allow list.
- **Why not the standard library**: Go does not check licenses.
- **Maintenance cost**: the release publishes no checksum file, so a bump takes
  the asset digest that GitHub reports. Its step must guard against the cases
  where it passes without looking (ADR-008).
- **Reason**: ADR-008 and issue #198.

### govulncheck

- **Solves**: reports the known vulnerabilities that the Go code can reach.
- **Why not the standard library**: it needs a vulnerability database and call
  graph analysis, which the toolchain does not ship.
- **Maintenance cost**: it has no release binary and is built from its module,
  so a bump of the tool or of the Go toolchain changes the hash (ADR-008).
- **Reason**: ADR-008 and issue #198.
