# 0008 - Tools of the Go pipeline

- Status: accepted
- Date: 2026-12-26
- Deciders: danpamine
- Spec: docs/SPEC.md R-010, R-022, R-023, R-027, R-028, section 4
- Rules: the owner decides; ER-003 (written reason), ER-005 (no
  suppression)

## Context

ADR-010 moves plinth to Go. The Rust tools of plinth's own pipeline
(`cargo-deny`, `cargo-llvm-cov`, `cargo-cyclonedx`) have no use after the
move, and `docs/DEPENDENCIES.md` records that no ADR or issue chose
`gitleaks`, `trivy`, `cargo-llvm-cov` or `cargo-cyclonedx`.

The starting point is ADR-003 of `voidxpurple/vacant`, a Go pipeline that
has run these tools. Section 4 of the spec already names `golangci-lint`,
`go vet` and `govulncheck` for plinth.

The pipeline is shell. Each third-party tool is pinned in `tools.lock`
with two sha256 values (R-028). A tool with a release binary is cheaper
to pin than one that has to be built from source.

Versions, dates and sizes are observations of 2026-12-26, not pins. The
issue #198 reads them again and writes the lock. "Fixture" below is a
throwaway Go module, outside the repository, with a known vulnerable
`golang.org/x/text` v0.3.7 that the code calls, MPL-2.0 modules, an
LGPL-3.0 module used only by a test, and a package with no test. It was
run with Go 1.27.5 on Linux x86_64.

## Summary

| Purpose | Decision | Replaces |
| --- | --- | --- |
| Lint | `golangci-lint`, with `go vet` | `cargo clippy` |
| Vulnerability check | `govulncheck` | `trivy` |
| Coverage | Go toolchain and a shell step | `cargo-llvm-cov` |
| SBOM | `cyclonedx-gomod` | `cargo-cyclonedx` |
| Secret scan | `gitleaks` | unchanged |
| License check | `go-licence-detector` | `cargo-deny` |
| Format | `gofmt` | `cargo fmt` |
| AST rules | `ast-grep` | unchanged |
| Markdown lint | `rumdl` (ADR-005) | unchanged |

## Versions observed

| Tool | Version | Released | License | Linux x86_64 asset |
| --- | --- | --- | --- | --- |
| `golangci-lint` | v2.16.0 | 2026-12-09 | GPL-3.0 | 15704903 bytes |
| `govulncheck` | v1.11.0 | 2026-12-10 | BSD-3-Clause | none |
| `cyclonedx-gomod` | v1.12.0 | 2026-08-22 | Apache-2.0 | 9930001 bytes |
| `gitleaks` | v8.30.1 | 2026-03-21 | MIT | 8230402 bytes |
| `go-licence-detector` | v0.11.1 | 2026-10-15 | Apache-2.0 | 20526093 bytes |
| `gofumpt` | v0.12.0 | 2026-09-07 | BSD-3-Clause | not read |
| `staticcheck` | 2026.2.2 | 2026-10-12 | MIT | 9440403 bytes |
| `trivy` | v0.77.0 | 2026-12-01 | Apache-2.0 | 53080331 bytes |
| `osv-scanner` | v2.8.1 | 2026-12-22 | Apache-2.0 | 62931104 bytes |
| `syft` | v1.58.0 | 2026-12-16 | Apache-2.0 | 31785991 bytes |
| `betterleaks` | v2.0.3 | 2026-12-16 | MIT | 11853590 bytes |
| `trufflehog` | v3.101.0 | 2026-12-22 | AGPL-3.0 | 36886482 bytes |
| `go-licenses` | v2.0.1 | 2025-09-08 | Apache-2.0 | none |
| `go-test-coverage` | v2.23.1 | 2026-11-30 | GPL-3.0 | not read |

None of these repositories is archived. The OSV database returned no
advisory for the versions above of `golangci-lint`, `govulncheck`,
`cyclonedx-gomod`, `gitleaks`, `go-licence-detector`, `go-licenses` and
`trivy`. The other tools were not queried.

## Lint

### Options

- `golangci-lint`: one binary that runs many linters from one
  configuration file. The v2.16.0 release binary, built with Go 1.27.4,
  ran on the fixture under Go 1.27.5.
- `staticcheck` alone: one analyzer set. Every other check would need its
  own tool and pin.
- `go vet` alone: no install, and a much smaller set of checks.

### Decision

`golangci-lint` with a strict `.golangci.yml`, and `go vet` as its own
step, as issue #173 asks. The spec already names both.

### Consequences

- The step must reject `//nolint` and extra configuration files itself,
  because the linter honors the comment.
- It is GPL-3.0. plinth runs it as an external binary. It is not linked
  into plinth, not in `go.mod` and not distributed. This ADR draws no
  legal conclusion.
- A bump can add findings, so it is reviewed with the code it touches.

## Vulnerability check

### Options

- `govulncheck`: from the Go team. It reports the vulnerabilities that the
  code can reach. On the fixture it reported one, GO-2022-1059, with the
  line that calls it, and mentioned the uncalled ones without failing on
  them.
- `trivy`: on the fixture it failed with three findings from `go.mod`,
  called or not. In March 2026 the project published a critical advisory
  about a compromise of its release ecosystem (GHSA-69fq-xp46-6x23).
- `osv-scanner`: it reported GO-2022-1059 on the fixture. It reads OSV
  data, which the Go vulnerability database also serves.

### Decision

`govulncheck`, with no second scanner. `trivy` is rejected: after the
migration `go.mod` is the only dependency manifest, and a second scanner
adds a pin and a larger download for the same module list. The follow-up
issues are #171, which replaces the step, and #198, which removes `trivy`
from the lock.

This differs from Vacant's ADR-003, and the reason is what each project
ships. Vacant keeps `trivy` because it scans a container image built from
its Dockerfile. plinth ships a binary and no image.

### Consequences

- A vulnerable module whose affected code is not called does not fail the
  pipeline.
- The step runs in text mode. With `-format json` it exited 0 on the
  fixture although it had a finding.
- It has no release binary. It is built from its module with
  `go install -trimpath` under the pinned toolchain, and the lock holds
  the hash of the binary only (#115, #171). A toolchain bump changes the
  hash. Vacant checked that such builds are reproducible.
- The vulnerability database is read from the network, in `ci` only.
  Amended 2027-01-02: since R-010 (issue #290) the scan also runs in
  `pre-push`, so the database is read from the network in `pre-push` and `ci`.
- A manifest of another ecosystem would need a new decision.

## Coverage

### Options

- `go test -coverprofile` and a shell step that reads the profile. On the
  fixture the profile listed the package with no test, with count 0.
- `go-test-coverage`: thresholds from a configuration file. It offers path
  exclusions and ignore annotations, which R-023 forbids, so a step would
  have to police them. It is GPL-3.0.

### Decision

The Go toolchain and a shell step, copied from Vacant with the threshold
at 100% (#170). No third-party tool.

### Consequences

- plinth owns the parsing of the profile and the self-tests of the step.
- Go counts statements, not lines. See [Spec impact](#spec-impact).

## SBOM

### Options

- `cyclonedx-gomod`: CycloneDX output for one application. On the fixture,
  in `app` mode, it listed the four modules linked into the binary. It
  needs a git repository to version the main module.
- `syft`: many ecosystems. On the fixture it listed 13 entries, with
  modules that only tests or the module graph use.
- `trivy`: can write an SBOM, and was not tried. It is rejected above.

### Decision

`cyclonedx-gomod` in `app` mode on `cmd/plinth` (#171).

### Consequences

- The SBOM describes the binary, not the test dependencies.
- The release binary is pinned from the publisher's checksum file.

## Secret scan

### Options

- `gitleaks`: in use. Its README says it is feature complete and that
  future releases are security patches only.
- `betterleaks`: the successor that the `gitleaks` README points to. Its
  v2 releases are from December 2026.
- `trufflehog`: it can verify a finding against the service that issued
  the secret, which uses the network. AGPL-3.0, and the largest of the
  three.

`betterleaks` and `trufflehog` were not run.

### Decision

Keep `gitleaks`. It does the job, its hashes and self-test exist, and a
frozen feature set means few bumps. `betterleaks` is the fallback: move to
it, with a new ADR, if `gitleaks` stops getting security patches or the
detection rules fall behind.

### Consequences

- New kinds of secret may not be detected by `gitleaks`.
- The fallback is a new tool to configure, not a drop-in bump.

## License check

The `cargo-deny` job: fail when a Go dependency has a license outside an
allow list. R-010 calls this the dependency policy.

### Options

| Option | Scope | Result on the fixture |
| --- | --- | --- |
| `go-licence-detector` | module graph | fails, first violation only |
| `go-licenses` | linked packages | fails, lists all |
| `osv-scanner --licenses` | `go.mod` | fails, lists all |
| `trivy --scanners license` | `go.mod` | no allow list |
| `cyclonedx-gomod -licenses` | binary | writes, does not judge |

Each option has a way to pass without having looked:

- `go-licenses` built with `-trimpath`, which is how a tool with no
  release binary is built here, printed nothing and exited 0 with all the
  fixture violations present. It detects the standard library by the
  `GOROOT` in the binary, which `-trimpath` empties. Setting `GOROOT` in
  the environment restored the findings. Its issue 149 is about the same
  lookup. `--include_tests` is needed to see the test dependencies.
- `go-licence-detector` skips a module that is not downloaded. On a cold
  module cache, 1 of 15 modules had a directory, and it exited 0 although
  the violations were in the graph. After `go mod download all` it failed
  as expected. It also exits 0 on empty input, and reads indirect modules
  only with `-includeIndirect`.
- `trivy` exited 0 with nothing scanned on an empty module cache.

`osv-scanner` takes its license data from the deps.dev API, so a
self-test could not run without the network (ER-004). Judging the
`cyclonedx-gomod` output would need a JSON parser in shell and leaves out
test dependencies. `wwhrd` had no release since January 2021 and was not
tried.

### Decision

`go-licence-detector`, with a rules file under `config/` that carries the
allow list of `deny.toml`: Apache-2.0, MIT, BSD-3-Clause, ISC and
Unicode-3.0. It has a release binary, runs offline, takes an allow list
and covers test dependencies, as `cargo-deny` did.

The follow-up issue #246 adds this step, before issue #195 removes the
Rust workspace. The step runs in `pre-push` and `ci`, and must:

- run `go mod download all` first and fail if it fails;
- fail when a module other than the main one has no directory;
- pass `-includeIndirect`;
- fail when `go list` fails, not only when the detector does;
- have a self-test with a forbidden license and one with a module that
  has no directory.

The case against is real. `go-licenses` reports every violation at once
and judges only what is linked. This choice stops at the first violation
and can reject a module that never reaches the binary.

### Consequences

- The release publishes no checksum file. The lock uses the asset digest
  that GitHub reports. The binary is not packed in an archive, so the
  installer must accept a bare binary (#198).
- Unicode-3.0 was not tried with its classifier.
- Other checks of `deny.toml` have no tool here. Go selects one version
  per module path, and `go.sum` and the checksum database verify sources.
  The warning on unmaintained crates is lost.

## Format, AST rules and Markdown

These are not reopened.

- Format: `gofmt`, part of the toolchain. `gofumpt` is stricter and would
  add a binary and a pin.
- AST rules: `ast-grep`, chosen by issue #11 and already used for the Go
  rules of Vacant. Writing Go analyzers instead would add code and module
  dependencies, and would not cover the shell rules.
- Markdown: `rumdl`, decided by ADR-005.

## Consequences

- Five third-party tools replace Rust-specific ones or stay for the Go
  code: `golangci-lint`, `govulncheck`, `cyclonedx-gomod`, `gitleaks` and
  `go-licence-detector`. `ast-grep` and `rumdl` stay.
- `trivy`, `cargo-deny`, `cargo-llvm-cov` and `cargo-cyclonedx` leave the
  lock once their Rust or replaced steps are gone (#171, #195, #198).
- No module is added to `go.mod`.
- `govulncheck` is the only tool built from source. The installer has to
  support that (#198).
- Once this ADR is accepted, the `Reason` line of each affected entry of
  `docs/DEPENDENCIES.md` cites it, and the sentences that say no ADR or
  issue records the choice are removed. Entries for new tools are added
  with their lock entries.

## Spec impact

R-023 and the quality rules of `AGENTS.md` ask for 100% **line** coverage.
Go measures **statement** coverage, which R-025 already says for generated
projects. Proposed wording for R-023, for the owner to accept or not:

> **Requirement:** plinth itself requires 100% statement coverage, with no
> exclusion annotations.

The owner changes R-023 in issue #247.

## Sources

All observed on 2026-12-26. URLs are quoted, not pinned as versions.

- Vacant ADR-003 and `.devsecops/`:
  <https://github.com/voidxpurple/vacant>
- GitHub API, for releases, asset sizes and digests, licenses, archive
  state, READMEs, issues and advisories of the repositories below
- Go module proxy: <https://proxy.golang.org>
- OSV query API: <https://api.osv.dev/v1/query>
- <https://github.com/golangci/golangci-lint>
- <https://github.com/golang/vuln>
- <https://github.com/CycloneDX/cyclonedx-gomod>
- <https://github.com/gitleaks/gitleaks>
- <https://github.com/betterleaks/betterleaks>
- <https://github.com/trufflesecurity/trufflehog>
- <https://github.com/elastic/go-licence-detector>, v0.11.1,
  `detector/detector.go`
- <https://github.com/google/go-licenses>, v2.0.1, `licenses/library.go`,
  and <https://github.com/google/go-licenses/issues/149>
- <https://github.com/google/osv-scanner>, `docs/license-scanning.md`
- <https://github.com/aquasecurity/trivy/security/advisories>
- <https://github.com/anchore/syft>
- <https://github.com/vladopajic/go-test-coverage>
- <https://github.com/dominikh/go-tools>
- <https://github.com/mvdan/gofumpt>
- <https://github.com/frapposelli/wwhrd>

## Amendments

None.
