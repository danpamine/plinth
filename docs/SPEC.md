# plinth — Spec

> Source of truth. When the code diverges, change this file first.
> Status: v1 (frozen) · Date: 2026-11-29 · Owner: danpamine
> Protected file: changes only in a commit signed by the owner.

## 1. Why this project exists

- **Claim it proves:** I architect and govern agent-written, production-grade
  monorepos. Pipeline, architecture rules, protected files and reviews are
  enforced by machine, not by good intentions.
- **Resonance with day-to-day:** JVM and Angular daily work; the DevSecOps
  pipelines already used in `habita-engine` (Java) and `exordium-server`
  (Rust).
- **Type of proof:** differentiator.
- **60-second conclusion for a reader:** this person turned their own
  engineering standards into a tool that creates governed projects and keeps
  them up to date.

## 2. Problem and scope

**Problem.** Template repositories go stale and cannot update a project after
it is created (the owner's own `template-monorepo-typescript` is the example).
The same configuration also drifted across three projects.

**What it does.**

- Creates a monorepo (`apps/`, `contracts/`, `docs/`, `infra/`, `specs/`,
  pipeline at the root) from composable **packs**: a core pack, one back-end
  stack, optionally Angular, and the locales.
- Records what it generated in a lock file, reports drift, and proposes
  updates.
- Takes every framework and tool version from a **versions manifest** that is
  tested in CI before a bump is accepted.
- Generated projects work with both Claude Code and OpenCode.
- Runs on Linux and macOS. Windows users run it inside WSL (Windows Subsystem
  for Linux).

**Never in scope.** A GUI (graphical interface) and native Windows support.
plinth is and stays a command-line tool for Unix systems.

**Out of scope for v1.** Authentication, rate-limit and finance packs;
microservices and multi-repo layouts; deploy and hosting; creating the GitHub
repository (the owner runs `gh repo create`); managing signing keys.

## 3. Requirements

Each requirement has an acceptance criterion that a test or a command can
check.

### R-001 — Create a monorepo

- **Requirement:** `plinth new <name> --api <stack> [--web angular]
[--locales en,pt-BR,es] [--signer-key <public-key-file>]` creates a monorepo
  in `./<name>`.
- **Acceptance:** Given an empty or missing target, when the command runs,
  then `apps/api`, `contracts/`, `docs/`, `infra/`, `specs/` and the pipeline
  files exist and the exit code is 0.

### R-002 — Packs are data

- **Requirement:** A pack is a directory with a `pack.toml` and a `files/`
  tree. Stacks are data, not code. Packs are embedded in the binary; a
  `--packs-dir` option overrides them for development.
- **Acceptance:** Given a directory that contains one subdirectory per
  pack, each with a valid `pack.toml`, including the core pack and the
  selected API stack, when it is passed with `--packs-dir`, then
  `plinth new` can use it without changing Rust code.

### R-003 — Placeholders

- **Requirement:** Placeholders (project name, root package, locales,
  signer) are `<% ... %>` markers in file contents and `@@name@@`
  markers in file names, rendered into the generated tree.
- **Acceptance:** Given `plinth new demo` with the core pack, a literal
  search for `<%` finds nothing in any generated file, and a literal
  search for `@@` finds nothing in any generated file name. The core
  pack emits no literal `<%`; a future pack that does, through a raw
  block, is verified by that pack's golden test.

### R-004 — File classes

- **Requirement:** Every generated file has a class: `protected`, `managed` or
  `owned`.
- **Acceptance:** Given the lock file, then each generated path has exactly
  one class.

### R-005 — Lock file

- **Requirement:** `.plinth/lock.toml` records the tool version, packs with
  versions, the manifest version, and the sha256 of each generated file.
- **Acceptance:** Given a fresh project, then the lock exists and its hashes
  match the files.

### R-006 — Drift check

- **Requirement:** `plinth update --check` reports drift: modified generated
  files, files that differ from the current pack, new files and removed files.
- **Acceptance:** Given a protected file edited by hand, then the report lists
  it and the exit code is non-zero.

### R-007 — Update by patches (later)

- **Requirement:** `plinth update` writes patches. Patches for `protected`
  files go to a proposals folder and are never applied.
- **Acceptance:** Given a newer pack, then protected changes appear only as
  patch files.

### R-008 — Versions manifest

- **Requirement:** `versions.toml` is the only source of framework and tool
  versions. Downloadable tools carry one sha256 per supported platform (Linux
  and macOS, each with its CPU architecture).
- **Acceptance:** Given the manifest, then no version literal exists elsewhere
  in the packs, and every downloadable tool has a sha256 for each platform.

### R-009 — Manifest bump gate

- **Requirement:** A bump to the manifest is accepted only if CI generates
  every supported stack and its pipeline passes.
- **Acceptance:** Given a failing generated pipeline, then the bump is
  rejected.

### R-010 — Pipeline modes

- **Requirement:** The generated pipeline has the modes `pre-commit`,
  `pre-push` and `ci`. There is no `verify` mode and no `make verify`. A step
  runs in the earliest mode where it can run, and a later local mode does not
  repeat it. `pre-commit` holds the fast checks of the commit: formatting,
  Markdown lint, secret scan and ast-grep. `pre-push` holds the heavier checks
  of what leaves the machine: self-tests, build, lint, tests, coverage,
  dependency policy and the guard. `ci` runs every step of both modes plus
  the SBOM, the vulnerability scan and the `tools.lock` verification, because
  local hooks can be skipped or missing. In `pre-commit`, a step that works on
  one kind of file is skipped when no staged file is of that kind, in the core
  pack and in every stack pack; `pre-push` and `ci` never skip for this
  reason. The secret scan in `pre-commit` reads only the staged content.
- **Acceptance:** Given a generated project, then `make verify` does not exist
  and the runner rejects a `verify` mode. Given the three modes, then no step
  of `pre-commit` is registered in `pre-push`, and `ci` registers every step.
  Given only a Markdown file staged, then the Rust format step is skipped in
  `pre-commit` and runs in `ci`.

### R-011 — Commit message hook

- **Requirement:** The generated `commit-msg` hook (shell, no Node) accepts
  only `type(scope): description` in English, at most 72 characters, with no
  body and no trailers. The scope is an `apps/*` folder name or `contracts`,
  `infra`, `docs` or `specs`.
- **Acceptance:** Given a message with a body, or with a `Co-Authored-By` or
  `Claude-Session` trailer, then the hook rejects it.

### R-012 — Guard step

- **Requirement:** A `guard` step rejects a change to a protected file unless
  the commit is signed by a key listed in `allowed_signers`, locally and in
  CI. A signature exists only after the commit is created, so the step cannot
  run in `pre-commit`: it runs in `pre-push` and `ci`. A `post-commit` hook
  also runs it on the new commit and reports the failure at once, so a bad
  commit is found before more commits pile on top of it. Git ignores the exit
  status of `post-commit`, so that hook warns and never blocks.
- **Acceptance:** Given an unsigned commit touching a protected file, then
  `pre-push` and `ci` fail, and the `post-commit` hook prints the failure
  right after the commit.

### R-013 — Signer key

- **Requirement:** `allowed_signers` is generated from the public key given by
  the owner. plinth never reads private keys or passphrases.
- **Acceptance:** Given `--signer-key`, then only the public key is read.

### R-014 — Claude Code and OpenCode

- **Requirement:** Both tools are supported. `AGENTS.md` is the source,
  `CLAUDE.md` imports it, roles live in `.claude/agents` and
  `.opencode/agents`, and permission rules exist for both.
- **Acceptance:** Given the generated project, then a parity test fails if a
  role exists for one tool only or differs.

### R-015 — Agent instructions

- **Requirement:** The generated `AGENTS.md` carries the git flow, the
  engineering rules (the ER-001 to ER-011 of plinth's own `AGENTS.md`, adapted
  to the project) and the protected-file list. The agent roles are
  `spec-architect`, `architecture-auditor`, `tdd-test-engineer` and one
  implementer per stack.
- **Acceptance:** Given the generated `AGENTS.md`, then it contains the flow,
  the engineering rules and every protected path.

### R-016 — Contract first

- **Requirement:** `contracts/openapi.yaml` and an error catalog
  (`contracts/errors.yaml`) with messages in the selected locales. Contracts
  of a feature live in `specs/NNN-name/contracts/`, one folder per feature
  (R-028).
- **Acceptance:** Given `--locales en,pt-BR,es`, then every error code has all
  three messages and a parity test enforces it. Given a feature folder, then
  its contracts are under `specs/NNN-name/contracts/`.

### R-017 — Terminal status

- **Requirement:** Labels are in English: `[ OK ]`, `[FAIL]`, `[SKIP]` and
  `[BLOCKED]`. Colors follow the toolkit: green, red, yellow and purple, with
  bold cyan headers.
- **Acceptance:** Given a pipeline run, then each step prints exactly one of
  the four labels.

### R-018 — Deterministic output

- **Requirement:** The same inputs and manifest produce byte-identical output
  on every supported platform.
- **Acceptance:** Given two runs, then a recursive diff is empty.

### R-019 — Safe writes

- **Requirement:** Generation never overwrites a non-empty directory and
  leaves no partial output on failure.
- **Acceptance:** Given a non-empty target, then the command fails before
  writing anything.

### R-020 — Golden test

- **Requirement:** CI generates each supported stack into a temporary
  directory and runs the generated pipeline in all three modes.
- **Acceptance:** Given a pack change that breaks the generated project, then
  CI fails.

### R-021 — English content

- **Requirement:** All repository content is English. Accented text (pt-BR
  and es) lives only in the error catalog and locale bundles.
- **Acceptance:** Given a scan for letters with diacritics, then there are no
  hits outside those files.

### R-022 — Platforms

- **Requirement:** The plinth binary and the generated pipeline run on Linux
  and macOS. Native Windows is not supported; the README tells Windows users
  to use WSL.
- **Acceptance:** Given the CI matrix, then the binary builds and its tests
  pass on a Linux job and on a macOS job.

### R-023 — Markdown lint

- **Requirement:** A `markdown` pipeline step lints all Markdown with the
  default markdownlint rules (80 columns), without suppression comments or
  relaxed configuration.
- **Acceptance:** Given a Markdown line over 80 columns, then the step fails
  in `pre-commit` and `ci`.

### R-024 — Coverage of plinth itself

- **Requirement:** plinth itself requires 100% line coverage, with no
  exclusion annotations (the same rule as `exordium-server`).
- **Acceptance:** Given a test removed from plinth, then the coverage step
  fails.

### R-025 — Health check slice

- **Requirement:** The Java pack generates a health check as a real vertical
  slice (a thin feature that crosses every layer): `GET /health` declared in
  `contracts/openapi.yaml`, a use case, a port for dependency probes and the
  endpoint, with no datastore adapter. plinth does not choose the datastore of
  a generated project: a project that adds one registers its probe in the
  change that carries the ADR choosing it. The slice reports liveness and
  readiness. It is permanent; it is not an example to delete. Its spec and
  contract live in the feature folder `specs/001-health/` (R-028).
- **Acceptance:** Given a fresh Java project, then its pipeline passes in all
  three modes with tests for the use case and the endpoint that use fake
  probes, and `GET /health` answers 200 when no registered probe fails
  (including no probe) and 503 when one fails.

### R-026 — No tests is a failure

- **Requirement:** In every generated pipeline, a test step that finds no
  tests fails. It is never skipped, and the coverage gate is never bypassed.
- **Acceptance:** Given a generated project with all its test files deleted,
  then the test step fails.

### R-027 — Coverage gate of generated projects

- **Requirement:** In every generated pipeline, the coverage step requires at
  least 80% line coverage (statement coverage for Go) for the whole project
  and for each package, in every stack, with no exclusions. The threshold
  comes from the versions manifest or the pack configuration, never from a
  literal in a step. This does not change R-024: plinth itself stays at 100%.
- **Acceptance:** Given a generated project with one package under 80%, then
  the coverage step fails. Given a coverage exclusion in the configuration,
  then the pipeline fails.

### R-028 — Feature specs

- **Requirement:** A generated project keeps one folder per feature:
  `specs/NNN-name/{spec.md,tasks.md,contracts/}`. `specs/` also holds a
  `_template` folder to copy and an index (`specs/README.md`) that lists every
  feature. A `specs-structure` step checks all of this. The first feature is
  `specs/001-health/` (R-025).
- **Acceptance:** Given a generated project, then `specs/_template`, the index
  and `specs/001-health/` exist and the pipeline passes. Given a feature
  folder without `tasks.md`, or missing from the index, then the
  `specs-structure` step fails.

### R-029 — Dependency registry

- **Requirement:** `docs/DEPENDENCIES.md` lists every direct dependency and
  tool of a generated project with the reason it is needed (what it solves,
  why the standard library or an existing dependency is not enough). A
  `dependencies` step compares the registry with the manifests of each stack
  and fails on a dependency that is not registered or a registry entry with
  no dependency.
- **Acceptance:** Given a dependency added to a manifest and not to the
  registry, then the `dependencies` step fails.

### R-030 — Pinned supply chain

- **Requirement:** Every downloaded tool is pinned in `tools.lock` with two
  sha256 values per tool and platform: one for the downloaded archive and one
  for the installed binary. GitHub Actions are pinned by full commit SHA.
  Workflow tokens have the least privilege: `permissions` is declared and
  read-only unless a job needs more.
- **Acceptance:** Given a tool with one sha256 value for a platform, an action
  pinned by a tag or branch, or a workflow without `permissions`, then the
  pipeline fails.

### R-031 — Go pack

- **Requirement:** `--api go` generates a Go back end as a pack (R-002):
  a hexagonal modular monolith with the same layers, health check slice
  (R-025), contract-first rules (R-016), coverage gate (R-027) and gates as
  the Java pack, using Go tooling. All Go tool and module versions come from
  the versions manifest (R-008).
- **Acceptance:** Given `plinth new demo --api go`, then the generated
  pipeline passes in all three modes with tests for the use case and the
  endpoint that use fake probes, and `GET /health` answers 200 when no
  registered probe fails (including no probe) and 503 when one fails.

## 4. Architecture and design evidence

- **Style (approved by the owner; recorded in ADR-001):** hexagonal inside
  a Cargo workspace.
  - `plinth-domain` (`crates/domain`): packs, manifest, lock, file classes,
    plan. Pure; no I/O.
  - `plinth-app` (`crates/app`): use cases (`new`, `update-check`) and the
    ports they need (pack source, file system).
  - `plinth-cli` (`crates/cli`): command-line adapter, file-system adapter,
    embedded packs.
- **Allowed dependencies:** `cli → app → domain`. The table lives in
  `config/architecture/dependencies.toml` (protected) and is enforced by a
  test.
- **Domain model:** `Pack`, `FileClass`, `Manifest`, `Lock`, `Plan` (a list of
  file operations). Invariants: building a `Plan` has no side effects; writes
  happen only through the file-system port; output is rendered into a
  temporary directory and moved into place at the end.
- **Data model (sketch).**
  - `pack.toml`: `id`, `kind` (`core | api | web`), `requires`,
    `placeholders`, per-file class, optional post-generation notes.
  - `versions.toml`: tool and framework versions, sha256 per platform for
    downloadable tools, manifest version.
  - `.plinth/lock.toml`: tool version, pack ids and versions, manifest
    version, `[[file]]` entries with `path`, `class`, `sha256`.
- **Generated project, core pack.** `AGENTS.md` and `CLAUDE.md`; `.claude/` and
  `.opencode/` with a parity test; `.devsecops/` (DAG executor in shell, steps,
  `tools.lock` with sha256, self-tests); `hooks/` (`pre-commit`, `pre-push`,
  `post-commit`, `commit-msg`); `config/` (ast-grep rules with their tests,
  architecture rules); `.github/` (CI, dependency updates); `contracts/`;
  `docs/` (adr, reviews); `specs/` (one folder per feature,
  `NNN-name/{spec.md,tasks.md,contracts/}`, a `_template` and an index,
  R-028); `infra/`.
- **Generated project, Java pack (first).** Spring Boot, Maven, hexagonal
  modular monolith (`shared` kernel plus bounded contexts, with a `health`
  module). Gates: secret scan, ast-grep, formatter, Checkstyle, PMD, SpotBugs
  with FindSecBugs, SBOM, Trivy, OSV, OpenAPI lint, Markdown lint, tests with
  a coverage gate, and ArchUnit and Modulith boundary tests.
- **Rules enforced by tooling on plinth itself.** `clippy` with warnings
  denied, `cargo-deny`, zero lint suppression, a pinned toolchain, 100% line
  coverage, and the generic subset of the ast-grep rules from
  `exordium-server` (no commented-out code, TODO needs an issue, no ignored
  tests, no trivial assertions, injected clock, no secrets in logs, no ignored
  results or real-time sleeps in tests, no thread RNG or thread-local state in
  the layers), plus plinth's own purity rules for the domain and application
  crates (no hash collections, no `anyhow`, no filesystem and no process
  access). Rules that only fit async code, `axum`, `sqlx`, SQL, `bevy` or the
  game domain are not ported.
- **Review plan:** the architecture-auditor role runs at the end of each
  milestone; its report and the owner's verdict go to `docs/reviews/`.

## 5. Technical plan

- **Language:** Rust, toolchain pinned in `rust-toolchain.toml` (protected).
  Library choices (CLI parser, template engine, file embedding, Markdown
  linter) are decided in ADRs after checking current maintenance. Versions
  come from Cargo at implementation time, never from this document.
- **Testing:** unit tests on the domain; snapshot tests of rendered output;
  the end-to-end golden test of R-020 on Linux (the generated Java project's
  integration tests need Docker, which macOS CI runners may lack; checked in
  M2).
- **CI matrix:** build and test of the binary on Linux and macOS.
- **Run (once M1 exists):** `cargo run -- new demo --api java`.

## 6. Milestones

- **M0 Governance.** `AGENTS.md`, `CLAUDE.md`, `.claude/`, `.opencode/`,
  pipeline derived from `exordium-server` minus game-specific rules, hooks
  including `commit-msg`, `guard`, `allowed_signers`, CI, toolchain and deny
  files. Protected files: committed by the owner, signed.
- **M1 Walking skeleton.** `plinth new` creates a core-only monorepo, writes
  the lock, golden test for the core.
- **M2 Java pack.** The generated Java project, health check included, passes
  its pipeline in all three modes.
- **M3 Go pack.** The generated Go project, health check included, passes its
  pipeline in all three modes.
- **M4 Drift and versions.** `update --check`; the versions manifest with a
  sha256 per platform and its CI-gated refresh.
- **M5 Angular.** Angular pack, API client generated from the contract, locale
  parity.
- **M6 More stacks.** Kotlin (Gradle) and Nest.js, one at a time, only when a
  showcase needs it.
- **M7 Update.** `plinth update` writing patches and proposals.

## 7. Open questions (they do not block v1)

- `[NEEDS CLARIFICATION]` Q6: how the manifest refresh runs: a Renovate custom
  manager, or a maintenance subcommand plus a scheduled workflow. Decided in
  M4.
- `[NEEDS CLARIFICATION]` Q7: library choices: template engine (ADR-002), CLI
  parser (ADR-003), pack embedding (ADR-004) and the Markdown linter for the
  pipeline (ADR-005; the Node-based markdownlint-cli2 or a native binary).
  Decided when each is first needed.

## 8. Change log

- 2026-11-29: draft v0 created.
- 2026-11-29: draft v0.1. GUI moved to never in scope. Q1: labels in English.
  Q2: 100% coverage on plinth. Q3: packs embedded. Added R-023 (Markdown
  lint) and R-024 (coverage). Requirements converted from a table to lists
  to satisfy MD013 and MD060.
- 2026-11-29: v1 frozen. Native Windows dropped (WSL instead): removed the
  PowerShell runner, the parity test and the Windows milestone. Q5 resolved
  with a permanent health check (R-025) and a rule that no tests is a failure
  (R-026).
- 2026-11-29: hexagonal Cargo workspace approved by the owner (ADR-001).
  This file became a protected file.
- 2026-11-29: R-010 now assigns steps to modes with no repetition between
  `pre-commit` and `pre-push` (R-023 now names `pre-commit` and `ci`).
  R-012: the guard cannot run in `pre-commit` because a signature needs the
  commit; added a warning-only `post-commit` hook.
- 2026-11-29: R-010: in `pre-commit`, steps that work on one kind of file are
  skipped when no staged file is of that kind, in every pack; the secret scan
  reads only the staged content.
- 2026-11-29: section 4 lists the full ast-grep rule set: the generic rules
  ported from `exordium-server` and four purity rules of plinth's own.
- 2026-11-29: the plinth crates live in `crates/<layer>` and keep the
  `plinth-` package names. Generated projects keep `docs/` for ADRs and
  reviews and get `specs/NNN-name/spec.md` for one spec per feature; plinth's
  own spec stays `docs/SPEC.md`.
- 2026-11-30: R-010 acceptance matches the no-repetition rule: a step skipped
  in `pre-commit` runs in `ci`, not in `pre-push`.
- 2026-11-30: R-003 amended per ADR-002: placeholders are `<% ... %>`
  markers in file contents and `@@name@@` markers in file names. Acceptance
  is a literal search for `<%` and `@@`.
- 2026-11-30: R-002 acceptance reworded per ADR-004: `--packs-dir`
  points at a packs root with one subdirectory per pack, including core
  and the selected API stack.
- 2026-12-05: R-015 cites the engineering rules of `AGENTS.md` instead of
  the old external rule id; no external rule id remains.
- 2026-12-05: R-016 puts feature contracts in `specs/NNN-name/contracts/`;
  R-025 points the health contract at `specs/001-health/`.
- 2026-12-05: R-011 adds the scope `specs`.
- 2026-12-05: added R-027 (generated coverage gate, 80% per project and per
  package; plinth stays at 100% by R-024).
- 2026-12-05: added R-028 (feature specs, `_template`, index and
  `specs-structure` step).
- 2026-12-05: added R-029 (dependency registry and `dependencies` step) and
  R-030 (pinned supply chain: two sha256 values, actions by commit SHA, least
  privilege tokens).
- 2026-12-05: added R-031 (Go pack). Section 6 inserts the Go pack as M3,
  right after the Java pack; Drift and versions, Angular, More stacks and
  Update became M4 to M7. Q6 now says M4.
- 2026-12-05: R-025 and R-031 drop the database from the health slice: no
  datastore adapter, fake probes in tests, 200 when no probe fails and 503
  when one fails. A project registers a datastore probe with its own ADR.
