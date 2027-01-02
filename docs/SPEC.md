# plinth — Spec

> Source of truth. When the code diverges, change this file first.
> Status: v1 (amended, proposal) · Date: 2026-12-25 · Owner: danpamine
> Protected file: changes only in a commit signed by the owner.

## 1. Why this project exists

- **Claim it proves:** I architect and govern agent-written, production-grade
  monorepos. Pipeline, protected files and reviews are enforced by machine,
  not by good intentions.
- **Resonance with day-to-day:** JVM and front-end daily work, and the
  DevSecOps pipelines that the owner already runs on production-grade
  projects.
- **Type of proof:** differentiator.
- **60-second conclusion for a reader:** this person turned their own
  engineering standards into a tool that creates governed projects and keeps
  them up to date.

## 2. Problem and scope

**Problem.** Template repositories go stale and cannot update a project after
it is created. The same configuration also drifts when it is copied by hand
from one project to the next.

**What it does.**

- Creates a monorepo (`apps/`, `docs/`, `infra/`, `specs/`, pipeline at the
  root) from composable **packs**: a core pack, optionally one back-end
  language pack and one front-end language pack.
- Records what it generated in a lock file, reports drift, and proposes
  updates.
- Takes every language and tool version from a **versions manifest** that is
  tested in CI before a bump is accepted.
- Generated projects work with Claude Code, OpenCode and the Antigravity CLI.
- Runs on Linux. Windows users run it inside WSL (Windows Subsystem for
  Linux).

**What it does not decide.** plinth has an opinion on how the work is verified:
the pipeline, the agent roles, the specs, the commits and the protected files.
It has no opinion on what is built. The architecture, the framework and the
datastore of a generated project belong to the specs of that project. Packs for
frameworks, datastores and architectures may come later as opt-in packs; none
is ever selected by default.

**Never in scope.** A GUI (graphical interface), native Windows support and
macOS support. plinth is and stays a command-line tool for Linux.

**Out of scope for v1.** Authentication, rate-limit and finance packs;
microservices and multi-repo layouts; deploy and hosting; creating the GitHub
repository (the owner runs `gh repo create`); managing signing keys.

**Threat model of the pipeline.** The pipeline (R-010, R-012) catches mistakes
and carelessness of cooperative agents and of the owner. Code of the tree that
is written to deceive the pipeline is out of scope, such as test code that
forges results, rewrites a protected file or the list of changed paths. The
review of the owner and the commit signed by the owner are the controls against
deceptive code.

When a review rates a finding against the pipeline, it is high only when the
pipeline fails or passes wrongly without bad faith. A finding that needs code
written to attack the pipeline is rated low and is recorded in the review, with
no follow-up issue.

## 3. Requirements

Each requirement has an acceptance criterion that a test or a command can
check.

### R-001 — Create a monorepo

- **Requirement:** `plinth new <name> [--api <pack>] [--web <pack>]
  [--signer-key <public-key-file>] [--owner <login>]` creates a monorepo in
  `./<name>`. `--api` and `--web` select a pack of that kind by name. plinth
  names no framework in any option. When `--owner <login>` is given, plinth
  writes `.github/CODEOWNERS` with one line `/<path> @<login>` per generated
  file of class `protected`, sorted by path; without `--owner`, no file is
  written. The login follows the GitHub format: letters, digits and hyphens,
  no leading hyphen, at most 39 characters.
- **Acceptance:** Given an empty or missing target, when the command runs,
  then `docs/`, `infra/`, `specs/` and the pipeline files exist and the exit
  code is 0. Given `--api <name>`, then the pack of that name is applied under
  `apps/api`; given `--web <name>`, under `apps/web`. Given a name that is
  not a pack, then the command fails and lists the packs that exist.

### R-002 — Packs are data

- **Requirement:** A pack is a directory with a `pack.toml` and a `files/`
  tree. Stacks are data, not code. The `kind` of a pack is a name: `core`,
  `api` and `web` exist today, and a pack of another kind is valid. Packs are
  embedded in the binary; a `--packs-dir` option overrides them for
  development.
- **Acceptance:** Given a directory that contains one subdirectory per
  pack, each with a valid `pack.toml`, including the core pack and the
  selected stack, when it is passed with `--packs-dir`, then `plinth new`
  can use it without changing plinth's code.

### R-003 — Placeholders

- **Requirement:** Placeholders (`project_name`, `root_package` and
  `signer`) are `<% ... %>` markers in file contents and `@@name@@` markers in
  file names, rendered into the generated tree. `project_name` is `<name>`.
  `root_package` is `<name>` lowercased with every character outside `a-z` and
  `0-9` dropped (`my-app` becomes `myapp`); if the result is empty or starts
  with a digit, `root_package` is omitted so any pack using it fails naming
  `root_package`. `signer` is the `allowed_signers` line
  (`<principal> <type> <data>`) built from `--signer-key`, where `<principal>`
  is the comment field (the third field of the key file, matching
  `.devsecops/steps/guard.sh --signer-key`), or empty when omitted;
  `--signer-key` accepts only a single-line public key file with type, data
  and comment, and rejects anything else without reading further.
- **Acceptance:** Given `plinth new demo` with the core pack, a literal
  search for `<%` finds nothing in any generated file, and a literal
  search for `@@` finds nothing in any generated file name. The core
  pack emits no literal `<%`; `text/template` has no raw block, so a
  future pack writes a literal `<%` as an action (`<% "<%" %>`) and is
  verified by that pack's golden test (ADR-011).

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

- **Requirement:** `versions.toml` is the only source of language and tool
  versions. Downloadable tools carry the sha256 values that R-028 requires
  per supported platform: Linux on x86_64.
- **Acceptance:** Given the manifest, then no version literal exists elsewhere
  in the packs, and every downloadable tool has a binary sha256 for Linux
  x86_64.

### R-009 — Manifest bump gate

- **Requirement:** A bump to the manifest is accepted only if CI generates
  every supported stack and its pipeline passes.
- **Acceptance:** Given a failing generated pipeline, then the bump is
  rejected.

### R-010 — Pipeline modes

- **Requirement:** The generated pipeline has the modes `pre-commit`,
  `pre-push` and `ci`. There is no `verify` mode and no `make verify`. A step
  runs in the earliest mode where it can run, and a later local mode does not
  repeat it. `pre-commit` holds the fast checks of the commit: Go build, vet
  and lint, formatting, Markdown lint, secret scan and ast-grep. `pre-push`
  holds the heavier checks of what leaves the machine: self-tests, tests,
  coverage, dependency policy, the SBOM, the vulnerability scan and the guard.
  `ci` runs every step of both modes plus the `tools.lock` verification,
  because local hooks can be skipped or missing. In `pre-commit`, a step that
  works on one kind of file is skipped when no staged file is of that kind,
  in the core pack and in every stack pack; `pre-push` and `ci` never skip
  for this reason. Separately from that staged-file rule (which `pre-push`
  and `ci` never apply), a step may also be skipped when none of the paths it
  declares as inputs changed; `guard` and `secrets` always run. The secret
  scan in `pre-commit` reads only the staged content. A finding of any local
  step, including one that the issue did not introduce (a new advisory on
  the standard library, for example), is fixed on the branch of the issue and
  counts as part of delivering it (ER-011); a protected file stays
  uncommitted for the owner to sign.
- **Acceptance:** Given a generated project, then `make verify` does not exist
  and the runner rejects a `verify` mode. Given the three modes, then no step
  of `pre-commit` is registered in `pre-push`, and `ci` registers every step.
  Given only a Markdown file staged, then the format step of a stack is
  skipped in `pre-commit` and runs in `ci`.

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
  status of `post-commit`, so that hook warns and never blocks. When
  `GUARD_BASE` is unset, the guard resolves its base from
  `origin/$GITHUB_BASE_REF` (when `GITHUB_BASE_REF` is set), then
  `@{upstream}`, then `origin/main`. When no base resolves, it fails naming
  `origin/main` and explaining how to configure `remote.origin.fetch` and
  fetch `origin`.
- **Acceptance:** Given an unsigned commit touching a protected file, then
  `pre-push` and `ci` fail, and the `post-commit` hook prints the failure
  right after the commit. Given a repository where no guard base resolves,
  then the `guard` step fails with a message that names `origin/main` and
  tells how to create it.

### R-013 — Signer key

- **Requirement:** `allowed_signers` is generated from the public key given by
  the owner. plinth never reads private keys or passphrases.
- **Acceptance:** Given `--signer-key`, then only the public key is read.

### R-014 — Claude Code, OpenCode and the Antigravity CLI

- **Requirement:** The three tools are supported. `AGENTS.md` is the source,
  `CLAUDE.md` imports it, and roles live in `.claude/agents`,
  `.opencode/agents` and `.agents/agents`. Permission rules exist for Claude
  Code and OpenCode. The Antigravity CLI reads its permission rules only from
  the user's global settings, so a runbook lists them instead. The Antigravity
  CLI cuts a rules file at 24,000 bytes, so `AGENTS.md` stays under it.
- **Acceptance:** Given the generated project, then a parity test fails if a
  role exists for one tool only or differs, or if `AGENTS.md` has more than
  24,000 bytes.

### R-015 — Agent instructions

- **Requirement:** The generated `AGENTS.md` carries the git flow, the
  engineering rules (the ER-001 to ER-011 of plinth's own `AGENTS.md`, adapted
  to the project) and the protected-file list. ER-010 is conditional there:
  when the specs of the project choose an architecture, tests enforce it.
  The agent roles are `spec-architect`, `architecture-auditor`,
  `tdd-test-engineer` and one implementer per stack. The instructions impose
  no architecture, framework or datastore.
- **Acceptance:** Given the generated `AGENTS.md`, then it contains the flow,
  the engineering rules and every protected path, and no rule that names an
  architecture, a framework or a datastore.

### R-016 — Terminal status

- **Requirement:** Labels are in English: `[ OK ]`, `[FAIL]`, `[SKIP]` and
  `[BLOCKED]`. Colors follow the toolkit: green, red, yellow and purple, with
  bold cyan headers.
- **Acceptance:** Given a pipeline run, then each step prints exactly one of
  the four labels.

### R-017 — Deterministic output

- **Requirement:** The same inputs and manifest produce byte-identical output.
- **Acceptance:** Given two runs, then a recursive diff is empty.

### R-018 — Safe writes

- **Requirement:** Generation never overwrites a non-empty directory and
  leaves no partial output on failure.
- **Acceptance:** Given a non-empty target, then the command fails before
  writing anything.

### R-019 — Golden test

- **Requirement:** CI generates each supported stack into a temporary
  directory and runs the generated pipeline in all three modes.
- **Acceptance:** Given a pack change that breaks the generated project, then
  CI fails.

### R-020 — English content

- **Requirement:** All repository content is English. An opt-in pack that
  ships locale bundles may hold accented text (pt-BR and es) only in those
  bundles.
- **Acceptance:** Given a scan for letters with diacritics, then there are no
  hits outside locale bundles.

### R-021 — Platforms

- **Requirement:** The plinth binary and the generated pipeline run on Linux
  (x86_64). Native Windows and macOS are not supported; the README tells
  Windows users to use WSL.
- **Acceptance:** Given the CI, then the binary builds and its tests pass on
  a Linux job.

### R-022 — Markdown lint

- **Requirement:** A `markdown` pipeline step lints all Markdown with the
  default markdownlint rules (80 columns), without suppression comments or
  relaxed configuration.
- **Acceptance:** Given a Markdown line over 80 columns, then the step fails
  in `pre-commit` and `ci`.

### R-023 — Coverage of plinth itself

- **Requirement:** plinth itself requires 100% statement coverage, with no
  exclusion annotations.
- **Acceptance:** Given a test removed from plinth, then the coverage step
  fails.

### R-024 — No tests is a failure

- **Requirement:** In every generated pipeline, a test step that finds the
  sources of its stack and no tests fails. While no source of that stack
  exists, the step prints `[SKIP]` with the reason. The coverage gate is never
  bypassed.
- **Acceptance:** Given a generated project with sources and all its test
  files deleted, then the test step fails. Given a project with no source of
  the stack, then the step prints `[SKIP]` and the pipeline passes. Given a
  source added, then the coverage gate runs.

### R-025 — Coverage gate of generated projects

- **Requirement:** In every generated pipeline, the coverage step requires at
  least the configured line coverage (statement coverage for Go) for the whole
  project and for each package, in every stack, with no exclusions. The
  threshold is 80% by default and comes from the pack configuration, never
  from a literal in a step. This does not change R-023: plinth itself stays at
  100%.
- **Acceptance:** Given a generated project with one package under 80%, then
  the coverage step fails. Given a coverage exclusion in the configuration,
  then the pipeline fails.

### R-026 — Feature specs

- **Requirement:** A generated project keeps one folder per feature:
  `specs/NNN-name/{spec.md,tasks.md,contracts/}`. The `contracts/` folder holds
  at least one file; plinth prescribes no contract format, and the project's
  specs choose it. `specs/` also holds a `_template` folder to copy and an
  index (`specs/README.md`) that lists every feature. A `specs-structure` step
  checks all of this. plinth generates no feature.
- **Acceptance:** Given a generated project, then `specs/_template` and the
  index exist, no feature folder exists, and the pipeline passes. Given a
  feature folder without `tasks.md`, without a `contracts/` folder that holds
  a file, or missing from the index, then the `specs-structure` step fails.

### R-027 — Dependency registry

- **Requirement:** `docs/DEPENDENCIES.md` lists every direct dependency and
  tool of a generated project with the reason it is needed (what it solves,
  why the standard library or an existing dependency is not enough). A
  `dependencies` step compares the registry with the manifests of each stack
  and fails on a dependency that is not registered or a registry entry with
  no dependency.
- **Acceptance:** Given a dependency added to a manifest and not to the
  registry, then the `dependencies` step fails.

### R-028 — Pinned supply chain

- **Requirement:** Every downloaded tool is pinned in `tools.lock` with two
  sha256 values per tool and platform: one for the downloaded archive and one
  for the installed binary. A tool built from its module has no release archive
  and is pinned by its binary sha256 alone. GitHub Actions are pinned by full
  commit SHA. Workflow tokens have the least privilege: `permissions` is
  declared and read-only unless a job needs more.
- **Acceptance:** Given a tool with a release archive that has only one sha256
  value for a platform, an action pinned by a tag or branch, or a workflow
  without `permissions`, then the pipeline fails. Given a tool built from its
  module with only a binary sha256 value, then it passes.

### R-029 — Go pack

- **Requirement:** `--api go` generates a Go back end as a pack (R-002): one
  module with one `main` and one small function with its test, the coverage
  gate (R-025) and the gates of the other stacks, using Go tooling. The pack
  generates no layers, no health check and no HTTP layer: the specs of the
  project decide them. All Go tool and module versions come from the versions
  manifest (R-008).
- **Acceptance:** Given `plinth new demo --api go`, then the generated
  pipeline passes in all three modes with the test of the skeleton, and the
  pack holds no file that names a layer, a framework or a datastore.

### R-030 — TypeScript pack

- **Requirement:** `--web typescript` generates a TypeScript front end under
  `apps/web` as a pack (R-002): it builds, type-checks, lints and tests with
  the tools that ADR-013 chooses, with the coverage gate (R-025) and the gates
  of the other stacks. The pack has no framework, no router and no UI library,
  so it works under any front-end framework. All versions come from the
  versions manifest (R-008).
- **Acceptance:** Given `plinth new demo --web typescript`, then the generated
  pipeline passes in all three modes with the test of the skeleton, and the
  dependency list of the project names no framework.

### R-031 — Kotlin pack

- **Requirement:** `--api kotlin` generates a Kotlin back end as a pack
  (R-002), with Gradle for the build, the tools that ADR-014 chooses, the
  coverage gate (R-025) and the gates of the other stacks. The pack generates
  no layers, no health check and no framework. All versions come from the
  versions manifest (R-008).
- **Acceptance:** Given `plinth new demo --api kotlin`, then the generated
  pipeline passes in all three modes with the test of the skeleton.

### R-032 — Community files and repository settings

- **Requirement:** The plinth repository has `CONTRIBUTING.md`,
  `SECURITY.md`, issue forms, a pull request template, `docs/LABELS.md` and
  `docs/PROJECT-BOARD.md`. A runbook, `docs/runbooks/repository-settings.md`,
  lists the settings that protect `main` and the repository, with a command
  that checks each one. A code of conduct is not part of this requirement. The
  files that `plinth new` generates for a project are listed in the section
  on the core pack.
- **Acceptance:** Given the repository, then each file above exists, the
  protected ones are on the guard list, and every command of the runbook
  returns the value that the runbook expects.

## 4. Architecture and design evidence

This section describes plinth itself. It does not describe the projects that
plinth generates: those have no architecture imposed by plinth.

- **Style (approved by the owner; recorded in ADR-001 and kept by ADR-010):**
  hexagonal inside one Go module.
  - `internal/domain`: packs, manifest, lock, file classes, plan. Pure; no
    I/O.
  - `internal/app`: use cases (`new`, `update-check`) and the ports they need
    (pack source, file system).
  - `internal/adapters`: command-line adapter, file-system adapter, embedded
    packs.
  - `internal/testkit`: helpers for tests.
  - `cmd/plinth`: the only `main`; it calls the adapter and holds no logic.
- **Allowed dependencies:** `cmd` and `adapters` point to `app`, and `app`
  points to `domain`. The table lives in `config/architecture/dependencies.toml`
  (protected). The pipeline step `go-architecture` is the only enforcement; it
  runs outside the test binary of the tree under test.
- **Domain model:** `Pack`, `FileClass`, `Manifest`, `Lock`, `Plan` (a list of
  file operations). Invariants: building a `Plan` has no side effects; writes
  happen only through the file-system port; output is rendered into a
  temporary directory and moved into place at the end.
- **Data model.** `pack.toml`, `versions.toml` and `.plinth/lock.toml` are
  exact.
  - `pack.toml` (all keys strict: an unknown key is an error; paths are relative
    to the `files/` tree of the pack):
    - `id` (string, required): the name of the pack.
    - `kind` (string, required): a name; any valid name is accepted (R-002).
    - `requires` (array of strings, optional, default empty): ids of other
      packs.
    - `placeholders` (array of strings, optional, default empty): the
      placeholder names that the pack uses.
    - `default_class` (string, required): `protected`, `managed` or `owned`; the
      class of every file that `[files]` does not list.
    - `[files]` (table, optional): path to class, for the files whose class
      differs from `default_class`. Exact paths only, no globs.
    - `executable` (array of strings, optional): paths of the files that get
      mode 0755 (ADR-011).
    - `empty_dirs` (array of strings, optional): directories to create although
      they hold no file (ADR-011).
    - Formats: a name (`id`, `kind`, each entry of `requires`) uses lowercase
      letters and digits with single hyphens between them, starting with a
      letter, at most 64 characters (`api-go`, `core`). A placeholder name uses
      lowercase letters, digits and underscores, starting with a letter (read as
      `<% .name %>` and `@@name@@`). A path uses slash separators and is not
      empty, not absolute, with no `.` or `..` element, no empty element and no
      trailing slash.
    - Out of the schema: `version` (the version recorded for each pack in the
      lock is the version of the plinth that generated the project, for both
      embedded packs and packs of `--packs-dir`), post-generation notes
      (rejected by the strict decode until a later issue adds the key) and
      path globs.
  - `versions.toml` (all keys strict: an unknown key is an error):
    - `version` (string, required): version of the manifest.
    - `[languages]` (table, optional): language name to version string.
    - `[tools.<name>]` (table, optional): downloadable tool entry.
      - `version` (string, required): version of the tool.
      - `[tools.<name>.sha256]` (table, required): platform to lowercase
        64-character hexadecimal SHA-256 digest of the installed binary, one
        per supported platform, matching `.devsecops/tools.lock`.
      - `[tools.<name>.archive]` (table, optional): platform to lowercase
        64-character hexadecimal SHA-256 digest of the downloaded release
        archive, with the same supported platform set and format.
    - Formats: language and tool names use the `pack.toml` name format.
      `version` values must be non-empty (not blank whitespace). The
      supported platform key is `x86_64-unknown-linux-gnu` (Linux on
      x86_64), matching `.devsecops/tools.lock`. Every supported platform
      must appear in each tool's `[tools.<name>.sha256]` table, and
      unsupported platform keys are rejected in both tables.
    - Out of the schema for now: `source`, `build` and `module` (the
      `tools.lock` generation issue adds them and enforces R-028's two-hash
      rule for tools with a release archive).
    - Pack check: pack files must not contain literal `major.minor.patch`
      version numbers; versions come from `versions.toml` only.
  - `.plinth/lock.toml` (all keys strict: an unknown key is an error; one
    `[[file]]` entry per written file, directories are not listed):
    - `tool_version` (string, required): version of plinth that wrote the lock.
    - `manifest_version` (string, required): version of the versions manifest.
    - `[[pack]]` (array of tables, optional, sorted by `id` when built from a
      plan):
      - `id` (string, required): unique pack id, in the `pack.toml` name format.
      - `version` (string, required): version of the plinth that generated the
        project, for both embedded packs and packs of `--packs-dir`;
        `pack.toml` has no `version` key.
    - `[[file]]` (array of tables, optional, sorted by `path` when built from a
      plan):
      - `path` (string, required): unique path, in the `pack.toml` path format.
      - `class` (string, required): `protected`, `managed` or `owned`.
      - `sha256` (string, required): lowercase 64-character hexadecimal SHA-256
        digest of the written file content.
    - Formats: `tool_version`, `manifest_version` and each pack `version` must
      be non-empty (not blank whitespace). Every written file's pack id must
      appear in `[[pack]]` when building a lock from a plan.
- **Generated project, core pack.** `AGENTS.md` and `CLAUDE.md`; `.claude/`,
  `.opencode/` and `.agents/` with a parity test; `.devsecops/` (DAG executor
  in shell, steps, `tools.lock` with sha256, self-tests); `hooks/`
  (`pre-commit`, `pre-push`, `post-commit`, `commit-msg`); `config/` (ast-grep
  rules with their tests); `.github/` (CI, pull request template, dependency
  updates); `docs/` (adr, reviews); `specs/` (one folder per feature,
  `NNN-name/{spec.md,tasks.md,contracts/}`, a `_template` and an index,
  R-026); `infra/`; a generic `.gitignore`.
- **Generated project, Java pack (first).** Maven and a minimal skeleton with
  no framework and no layers. Gates: secret scan, ast-grep, formatter,
  Checkstyle, PMD, SpotBugs with FindSecBugs, SBOM, Trivy, OSV, Markdown lint,
  and tests with a coverage gate.
- **Generated project, TypeScript pack (second).** A framework-less skeleton
  under `apps/web`. Tools are chosen in ADR-013; gates follow R-030.
- **Generated project, Go pack (third).** One module with one `main`. Tools
  are chosen in ADR-007; gates follow R-029.
- **Generated project, Kotlin pack (fourth).** Gradle. Tools are chosen in
  ADR-014; gates follow R-031.
- **Rules enforced by tooling on plinth itself.** `golangci-lint` with a
  strict configuration, `go vet`, `govulncheck`, zero lint suppression, a
  pinned Go toolchain, 100% statement coverage, no comments in the Go code
  except a `//go:` directive, an `Example` output block or a one-line `// why:`,
  and the generic ast-grep rules for Go (no ignored errors, no commented-out
  code, TODO needs an issue, no ignored tests, no trivial assertions, no
  secrets in logs, no ignored results or real-time sleeps in tests), plus
  plinth's own purity rules for `domain` and `app` (no filesystem, process,
  network, environment, system clock, global randomness or map iteration).
  Rules that only make sense for one product are not part of plinth.
- **Review plan:** every milestone is a version and has a review issue. The
  architecture-auditor role runs before the release; its report and the
  owner's verdict go to `docs/reviews/`. A finding that is not fixed in the
  review's own pull request becomes its own issue: a high-priority one goes to
  a patch release, any other one to the next release.

## 5. Technical plan

- **Language:** Go, with the toolchain version taken from the versions
  manifest and `go.mod`. Library choices are decided in ADRs after checking
  current maintenance: the template engine and the embedding of packs
  (ADR-011), the CLI parser (ADR-012) and the Markdown linter (ADR-005).
  Versions come from the release pages at implementation time, never from
  this document.
- **Testing:** unit tests on the domain; snapshot tests of rendered output;
  the end-to-end golden test of R-019 on Linux (the generated Java project's
  integration tests need Docker).
- **CI:** build and test of the binary on Linux.
- **Run (once v0.1.0 exists):** `go run ./cmd/plinth new demo --api java`.

## 6. Milestones

A milestone is a version: its title is the tag, and its release is a signed tag
of the owner. Every milestone has a review issue and a release issue. A
finding that slips from a review becomes a patch release (high priority) or
moves to the next release.

- **v0.0.1 Governance.** `AGENTS.md`, `CLAUDE.md`, `.claude/`, `.opencode/`,
  the generic pipeline, hooks including `commit-msg`, `guard`,
  `allowed_signers`, CI, toolchain and deny files. Protected files:
  committed by the owner, signed. Pre-release, notes only.
- **v0.0.2 Governance hardening.** The gaps that the first review found.
  Pre-release, notes only.
- **v0.0.3 Community and repository hardening.** `CONTRIBUTING.md`,
  `SECURITY.md`, issue forms, pull request template, labels and board
  documents, license, repository settings runbook. Pre-release, notes only.
- **v0.0.4 Go migration.** plinth is written in Go: ADR-010, this spec, the Go
  module, the Go pipeline steps, `tools.lock` for Linux x86_64, AST rules, the
  Antigravity folder, CI, and the removal of Rust. Pre-release, notes only.
- **v0.1.0 Walking skeleton.** `plinth new` creates a core-only monorepo,
  writes the lock, golden test for the core, the release workflow and the
  first binary.
- **v0.2.0 Java pack.** The generated Java project passes its pipeline in all
  three modes.
- **v0.3.0 TypeScript pack.** The generated TypeScript front end, with no
  framework, passes its pipeline in all three modes.
- **v0.4.0 Go pack.** The generated Go project passes its pipeline in all
  three modes.
- **v0.5.0 Drift and versions.** `update --check`; the versions manifest with a
  sha256 per tool for Linux x86_64 and its CI-gated refresh.
- **v0.6.0 Kotlin pack.** Kotlin (Gradle), one pack like the others.
- **v0.7.0 Update.** `plinth update` writing patches and proposals.
- **Backlog.** No release. Optional packs for frameworks (Angular, Nest.js,
  Spring Boot, Quarkus, Gin, Fiber), datastores (PostgreSQL, SQLite),
  architectures, OpenAPI contracts and locales, and the way they are selected.

## 7. Open questions (they do not block v1)

- `[NEEDS CLARIFICATION]` Q6: how the manifest refresh runs: a Renovate custom
  manager, or a maintenance subcommand plus a scheduled workflow. Decided in
  v0.5.0.
- `[NEEDS CLARIFICATION]` Q8: how optional packs for frameworks and datastores
  are selected, for example with a generic `--with <pack>` flag. Decided in the
  Backlog spike.
- `[NEEDS CLARIFICATION]` Q9: the name of the proposals folder of R-007.
  Decided in v0.7.0.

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
  and four purity rules of plinth's own.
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
- 2026-12-25: proposal, pending the owner's signed commit. plinth moves from
  Rust to Go (ADR-010) and stops deciding the architecture, framework and
  datastore of generated projects. Linux x86_64 is the only platform; macOS is
  dropped. The Antigravity CLI is the third agent tool (R-014). Locales leave
  the placeholders and the core pack (R-003, R-020). `--owner` joins R-001,
  and the root `contracts/` folder leaves R-001 and the core pack, because
  contracts live in the feature folders. Angular and Nest.js leave the scope
  and become opt-in packs in the Backlog; TypeScript (R-030) and Kotlin
  (R-031) join as packs, and R-032 covers the community files and the
  repository settings. Milestones M0 to M7 became versions v0.0.1 to v0.7.0.
  Two requirements are deleted, the contract-first rule R-016 (its folder
  rule moved into R-026) and the health check slice R-025, and the rest are
  renumbered. Old id to new id:
  - R-001 to R-015 keep their ids; R-001, R-002, R-003, R-008, R-014 and
    R-015 are amended, and R-010 only changes an example.
  - R-016 is deleted. R-017 is now R-016, R-018 is R-017, R-019 is R-018,
    R-020 is R-019, R-021 is R-020, R-022 is R-021, R-023 is R-022 and R-024
    is R-023.
  - R-025 is deleted. R-026 is now R-024 (amended: `[SKIP]` while the stack
    has no source), R-027 is R-025 (the threshold is configurable), R-028 is
    R-026, R-029 is R-027, R-030 is R-028 and R-031 is R-029 (amended: no
    layers and no health check).
  - New: R-030 (TypeScript pack), R-031 (Kotlin pack) and R-032 (community
    files and repository settings).
  Closed issues and merged pull requests keep the old ids.
- 2026-12-27: removed Q7 from section 7 because ADR-005, ADR-011 and ADR-012
  decided its three parts. R-003 acceptance now says `text/template` has no raw
  block and a literal `<%` is written as an action (ADR-011). Section 4 lists
  executable files and empty directories in `pack.toml` (ADR-011). R-023 and
  section 4 now require 100% statement coverage (ADR-008). R-010 adds
  input-based skipping with `guard` and `secrets` always running, separate from
  the staged-file rule that `pre-push` and `ci` never apply. R-028 now pins a
  tool built from its module by its binary sha256 alone (ADR-008).
- 2026-12-31: section 2 adds the threat model of the pipeline and how reviews
  rate findings against it (ER-001).
- 2026-12-31: section 4 pins the exact `pack.toml` schema (issue #21, ER-001).
  `version`, post-generation notes and path globs stay out of the schema for
  now.
- 2026-12-31: section 4 pins the exact `.plinth/lock.toml` schema (issue #23,
  ER-001). `pack.toml` has no `version` key; callers supply pack versions and
  the issue that wires embedded and override packs decides their source.
- 2026-12-31: R-008 and section 4 pin the exact `versions.toml` schema (issue
  #24, ER-001). Downloadable tools carry the sha256 values that R-028
  requires per supported platform (`x86_64-unknown-linux-gnu`): a required
  installed-binary `[tools.<name>.sha256]` table and an optional release
  archive `[tools.<name>.archive]` table. `source`, `build` and `module` stay
  out of the schema for now, and pack files reject version literals.
- 2026-12-31: R-001 defines `--owner` login validation and
  `.github/CODEOWNERS` generation; R-003 names the placeholder keys
  (`project_name`, `root_package` and `signer`), `root_package` derivation and
  `signer` formatting; section 4 sets each lock pack `version` to the version
  of the plinth that generated the project, for embedded and `--packs-dir`
  packs (issue #28, ER-001).
- 2027-01-02: R-010 moves Go build, vet and lint to `pre-commit`, moves the
  SBOM and the vulnerability scan to `pre-push`, leaves `tools.lock` in `ci`
  only, and requires fixing any local step finding on the issue branch
  (ER-011; issue #290).
- 2027-01-02: R-012 records guard base resolution and the missing
  `origin/main` failure message for bare clones with worktrees (ER-001;
  issue #355).
