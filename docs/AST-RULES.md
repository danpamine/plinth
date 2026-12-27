# AST rules

This is the catalog of every ast-grep rule under `config/ast-grep/rules/`
(ER-010). Each entry gives the rule id and the reason it exists. The
`ast-rules-catalog` pipeline step fails when a rule file has no entry here,
when an entry has no rule file, or when an entry has no reason.

## Rules

- `no-anyhow-in-layers`: Domain and application return typed errors, so
  callers can match on them. `anyhow` belongs to the CLI adapter (ADR-001).
- `no-commented-out-code`: Commented-out code rots and hides intent. Delete
  it or reference an issue (ER-005).
- `no-comments`: Go code, tests included, says what it does through names
  and extracted functions, because a comment drifts from the code. Only a
  `//go:` directive, an `Example` output block and a one-line `// why:`
  comment of at most 100 characters stay, the last for a constraint the code
  cannot show. A TODO becomes an open issue.
- `no-context-background-in-layers`: Domain and app never create root
  contexts with `context.Background` or `context.TODO` (ADR-010). Accept
  `ctx` from the caller.
- `no-coverage-hiding`: Coverage is 100% with no exclusion annotations. Do
  not hide code from the report (ER-005).
- `no-curl-pipe-shell`: Piping a download into a shell runs code nobody
  reviewed or verified. Download the file, check it, then run it.
- `no-defer-in-loop`: No defer inside a loop: it runs when the function
  returns, not at the end of the iteration. Move the body into a function.
- `no-error-string-compare`: Do not compare error text. Use `errors.Is` or
  `errors.As` with a sentinel or a typed error.
- `no-filesystem-or-process-in-layers`: No file-system or process access in
  domain and app. Put it in `internal/adapters` (ADR-010).
- `no-fs-in-layers`: No file-system I/O in domain and application. File
  access belongs in the CLI adapter (ADR-001).
- `no-global-rand-in-layers`: Domain and app never draw from a global random
  generator (ADR-010, R-017). Inject the generator.
- `no-hash-collections-in-layers`: `HashMap` and `HashSet` iterate in an
  unstable order, which breaks deterministic output. Use `BTreeMap`,
  `BTreeSet` or a `Vec`.
- `no-ignored-error`: Do not discard an error with the blank identifier.
  Check it, wrap it with `%w` or return it.
- `no-ignored-result-in-test-files`: In the integration tests folder,
  `let _ =` swallows a `Result` and hides a failure. Assert on it or use `?`.
- `no-ignored-result-in-test`: In test code, discarding a return value with
  `_` hides a failure. Check or assert on the result.
- `no-ignored-test`: No skipped tests via `t.Skip` or an always-true condition
  (ER-005). Fix the test or delete it.
- `no-init-func`: No `init` function. Build state in the composition root.
- `no-lint-suppression`: No lint suppression of any kind (ER-005). Fix the
  cause.
- `no-map-range-in-layers`: Map iteration order is random in Go, which breaks
  byte-identical output (R-017). Sort the keys first with
  `slices.Sorted(maps.Keys(m))`.
- `no-naked-goroutine`: Goroutines belong in adapters only. Start them from
  `internal/adapters` and give the caller a way to stop and wait.
- `no-net-in-layers`: No network access in domain and app. Put it in
  `internal/adapters` (ADR-010).
- `no-os-env-in-layers`: Domain and app never read or write environment
  variables (ADR-010). Read them in `internal/adapters` and pass them in.
- `no-package-level-mutable-state`: No package-level mutable state. Keep the
  value in a struct or pass it in. Blank-identifier (`_`) interface checks,
  sentinel errors (`errors.New`), compiled regular expressions
  (`regexp.MustCompile`), `embed.FS` variables, and a string-literal
  `version` variable in `package main` are allowed.
- `no-panic-in-internal`: No panic under `internal/`. Return an error
  wrapped with `%w`.
- `no-print-or-global-log-in-layers`: No `print`, `println`, `fmt.Print*` or
  global `log`/`slog` calls in domain and app (ADR-010). Return values or
  inject a logger.
- `no-process-in-layers`: No process spawning in domain and application.
  Processes belong in the CLI adapter (ADR-001).
- `no-pull-request-target-checkout`: A `pull_request_target` workflow runs
  with secrets and a write token. Checking out pull request code there would
  run untrusted code with those privileges.
- `no-real-hosts-in-tests`: Tests use local hosts only (ER-004). Use
  `httptest` or a loopback address instead of a real host URL.
- `no-real-sleep`: No real sleep in domain, app or tests (ER-004). Inject
  the clock or wait on a channel.
- `no-real-time-sleep-in-test-files`: Real waiting in the integration tests
  folder makes tests slow and flaky, and tests never use the real clock
  (ER-004). Inject the clock.
- `no-real-time-sleep-in-test`: Real waiting in tests (`thread::sleep`,
  `time::sleep`) makes them slow and flaky, and tests never use the real
  clock (ER-004). Inject the clock.
- `no-secrets-in-logs`: Never log a password, token or secret (ER-009).
  Remove the field from the log call.
- `no-system-clock-in-layers`: Domain and app never read the system clock or
  use real timers (ADR-010, ER-004). Inject the clock.
- `no-third-party-in-domain`: `internal/domain` never imports third-party
  modules. Keep the domain pure (ADR-010).
- `no-thread-local`: `thread_local!` is hidden global state. Pass the context
  explicitly so behavior stays deterministic and testable.
- `no-thread-rng-in-layers`: Domain and application never draw from a global
  random generator (ADR-001). Inject the generator.
- `no-trivial-assertion`: An assertion that can never fail proves nothing and
  inflates coverage (ER-004, ER-005).
- `shell-needs-strict-mode`: A shell script without `set -u` hides typos in
  variable names. Bash scripts also need `set -o pipefail`, so a failing
  stage of a pipe is not lost. A POSIX `sh` hook cannot rely on `pipefail`.
- `test-needs-assertion`: A test without an assertion passes whatever the
  code does. Call `t.Error`, `t.Fatal`, `t.Run` or a helper that takes `t`.
- `todo-needs-issue-reference`: A TODO, FIXME or XXX without an issue
  reference is never tracked. Name an issue such as `#123`.
- `workflow-action-pinned-by-sha`: A tag or branch can move after review. Pin
  every `uses:` by a full commit SHA to resist supply chain changes.
- `workflow-least-privilege-permissions`: Declare top-level `permissions` and
  grant no write access there. A job asks for more only where it needs it,
  which limits what a compromised step can do.
