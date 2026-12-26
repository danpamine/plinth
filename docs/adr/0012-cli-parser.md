# 0012 - Command-line parser in Go

- Status: accepted
- Date: 2026-12-26
- Deciders: danpamine
- Spec: docs/SPEC.md R-001, R-002, R-006, R-007, sections 4, 5 and 7 (Q7)
- Rules: the owner decides; ER-003 (written reason), ER-010 (tested layers)

## Context

ADR-010 moves plinth to Go and leaves the parser choice of ADR-003 to be
made again. The spec fixes these commands:

- `plinth new <name> [--api <pack>] [--web <pack>]
  [--signer-key <file>] [--owner <login>]` (R-001), with `--packs-dir <dir>`
  (R-002).
- `plinth update --check` (R-006).
- `plinth update` (R-007, later).

Two commands sit outside `new` and `update`: a top-level `plinth --help` and
`plinth --version` (issue #166). The adapter handles them before the dispatch
on the first argument, and `flag` needs no extra code for them beyond that
check.

The parser must take a name before or after the flags, take flags with
values, and print generated help. It lives in `internal/adapters`.

The surface is small: two commands, one positional, five flags with values
and one boolean flag.

## Options

Versions and dates are in [Maintenance](#maintenance). Behavior was observed
on 2026-12-26 with throwaway programs that declare `new <name> --api --web`
and `update --check`, built with Go 1.27.5 on Linux x86_64.

### Standard library `flag`

No dependency. One `FlagSet` per command; the command is a `switch` on the
first argument. It accepts `-api` and `--api`, `--api=go` and `--api go`, and
rejects unknown flags and missing values. It generates the flag list of a
command.

Gaps that the adapter has to close:

- Parsing stops at the first positional, so `new demo --api go` needs a loop
  that takes the positional and parses the rest.
- That loop parses flags that follow a `--` terminator.
- The number of positionals is not checked.
- There is no command list: `plinth --help` is written by hand.
- `-h` and `--help` return `flag.ErrHelp`, which the adapter maps to success.
- `--api --web` takes `--web` as the value of `--api`.

### spf13/pflag

The GNU-style flag package. It takes flags after positionals, honors `--` and
rejects `-api`. It has no commands, so the `switch`, the command list and the
positional check stay hand-written. It also takes `--web` as the value of
`--api`.

### spf13/cobra

Commands, positional checks and help at every level, on top of pflag. It
rejects extra or missing positionals when the command declares a check. It
also takes `--web` as the value of `--api`. It adds a `completion` command by
default, which the spec does not ask for.

### urfave/cli v3

Commands and help at every level, with no module in the build but its own. It
accepts extra positionals unless the code checks them, takes `--web` as the
value of `--api`, and reports a parse error twice unless the code changes the
error handling.

### alecthomas/kong

Commands declared as a struct with tags. It was the strictest: it rejects a
missing or extra positional, and a flag given as a value. It exits with code
80 on a usage error unless configured. The grammar is read by reflection, so
a wrong tag shows at run time, not at compile time.

### Not prototyped

- `jessevdk/go-flags`: no release since June 2024, and it requires
  `golang.org/x/sys`.
- `peterbourgon/ff`: the last stable release, v3.4.0, is from July 2023, and
  v4 is a beta.

## Comparison

### Dependency weight

"Modules in build" counts third-party modules that are linked. "Module graph"
counts the lines of `go list -m all` without the main module. Size is the
prototype binary built with `-trimpath -ldflags='-s -w'`; it only compares the
options.

| Option | Modules in build | Module graph | Size (bytes) |
| --- | --- | --- | --- |
| `flag` | 0 | 0 | 1593504 |
| pflag | 1 | 1 | 1888519 |
| cobra | 2 | 7 | 2527495 |
| urfave/cli v3 | 1 | 3 | 3829920 |
| kong | 1 | 4 | 4280583 |

### Maintenance

| Option | Latest version | Released | Last push | License |
| --- | --- | --- | --- | --- |
| `flag` | with Go | with Go | with Go | BSD-3-Clause |
| pflag | v1.1.0 | 2026-10-29 | 2026-12-23 | BSD-3-Clause |
| cobra | v1.10.2 | 2025-12-03 | 2026-12-19 | Apache-2.0 |
| urfave/cli | v3.16.3 | 2026-12-24 | 2026-12-26 | MIT |
| kong | v1.17.0 | 2026-10-30 | 2026-12-20 | MIT |
| go-flags | v1.6.1 | 2024-06-15 | 2026-10-10 | BSD-3-Clause |
| ff | v3.4.0 | 2023-07-20 | 2026-10-26 | Apache-2.0 |

None of the repositories is archived. `urfave/cli` published four releases
from 2026-12-18 to 2026-12-24. cobra 1.10.2 requires pflag 1.0.9, one minor
version behind the latest. The OSV database returned no advisory for the
versions of pflag, cobra, `urfave/cli` and kong above, nor for pflag 1.0.9.

## Decision

Use the standard library `flag` package. plinth adds no parser dependency.

The reason is that the gaps are few and local to one adapter: a dispatch on
two commands, a loop for flags after the name, a positional count, a command
list and the check of a value that starts with `-`. A library would add a
module to review, pin and scan for a surface of this size, and three of the
four libraries tried still need code for at least one of these gaps.

The case against is real. The adapter owns that code and its tests, and cobra
or kong would give the command list and the positional checks for free.

Fallback: cobra, if plinth gets nested commands, more than a few commands or a
need for shell completion. kong, if strict parsing matters more than the
rest. Either change is a new ADR.

## Consequences

- No entry is added to `docs/DEPENDENCIES.md`, and the layer table needs no
  change.
- `internal/adapters` gets the command dispatch, the parse loop, the usage
  text and the error messages, with 100% line coverage.
- The adapter builds each `FlagSet` with `ContinueOnError` and returns the
  exit code to `main`, because `ExitOnError` calls `os.Exit` and would break
  tests and the 100% coverage. The exit code for a usage error is left to the
  issue that implements `plinth new`; the spec fixes only 0 on success and
  non-zero on failure.
- The adapter must stop parsing flags after `--`, reject a wrong number of
  positionals, reject a flag value that starts with `-`, and treat a request
  for help as success. Tests cover each case. A path that starts with `-` is
  written as `./-name`.
- `-api` is accepted as well as `--api`. The help text of `flag` prints one
  dash; the adapter replaces the default usage function to print two.
- An empty value, as in `--api=`, reads the same as a flag that is not given.
  The adapter has to tell them apart if it wants to reject the empty one.
- A repeated flag keeps the last value, as in every library tried.
- There is no shell completion and no "did you mean" suggestion.
- The parser is updated with the Go toolchain.

## Spec impact

None. R-001, R-002 and R-006 already fix the commands and flags, and no
requirement changes. Q7 stays open until ADR-011 is decided.

## Sources

All observed on 2026-12-26. URLs are quoted, not pinned as versions.

- Standard library `flag`: <https://pkg.go.dev/flag> and `go doc flag`
- Go module proxy, for versions, their dates and `go.mod` files:
  <https://proxy.golang.org>
- GitHub API, for releases, tags, last push, license and archive state of the
  repositories below
- pflag: <https://github.com/spf13/pflag>
- cobra: <https://github.com/spf13/cobra>
- urfave/cli: <https://github.com/urfave/cli>
- kong: <https://github.com/alecthomas/kong>
- go-flags: <https://github.com/jessevdk/go-flags>
- ff: <https://github.com/peterbourgon/ff>
- OSV query API: <https://api.osv.dev/v1/query>

## Amendments

None.
