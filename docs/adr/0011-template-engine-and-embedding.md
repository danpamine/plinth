# 0011 - Template engine and pack embedding in Go

- Status: proposed
- Date: 2026-12-26
- Deciders: danpamine
- Spec: docs/SPEC.md R-002, R-003, R-017, section 4, section 5 and
  section 7 Q7
- Rules: the owner decides; ER-003 (written reason)

## Context

ADR-010 moved plinth to Go, so the choices of ADR-002 (template engine)
and ADR-004 (pack embedding) are made again. The spec binds them:

- R-002: a pack is a `pack.toml` and a `files/` tree, embedded in the
  binary, and `--packs-dir` overrides the embedded packs.
- R-003: placeholders are `<% ... %>` in contents and `@@name@@` in file
  names.
- R-017: the same inputs and manifest produce byte-identical output.

The behavior of `embed` and `text/template` described below was checked
with throwaway programs outside the repository, with the Go 1.27.5
toolchain of `go.mod`. The exception is the rule for empty directories,
which comes from the `embed` documentation. What is said about the other
engines comes from their source. Version and maintenance data were read
on 2026-12-26 (see Sources).

## Template engine options

Engines that need templates compiled into the program, such as
`quicktemplate`, cannot render a file read from `--packs-dir`, so R-002
rules them out. `quicktemplate` also had its last release, v1.8.0, on
2024-07-04.

Module counts are the modules outside the standard library that the
package needs, without the engine itself, from `go list -deps`.

| Engine            | Latest, published   | License      | Modules |
| ----------------- | ------------------- | ------------ | ------- |
| `text/template`   | with the toolchain  | BSD-3-Clause | 0       |
| `pongo2` v8       | v8.2.0, 2026-12-23  | MIT          | 1       |
| `gonja` v2        | v2.10.0, 2026-12-02 | MIT          | 9       |
| `jet` v6          | v6.3.3, 2026-09-24  | Apache-2.0   | 1       |
| `mustache`        | v1.4.2, 2026-08-30  | MIT          | 0       |
| `liquid`          | v1.9.2, 2026-08-16  | MIT          | 2       |

None of these repositories is archived. What each one needs to meet
R-003 and to fail on an unknown placeholder:

- `text/template` sets `<%` and `%>` with `Delims`, and
  `missingkey=error` makes a missing map key an error that names it. It
  does not escape output.
- `pongo2` has `{{` and `{%` written into its lexer, with no option to
  change them, so it cannot meet R-003. It also published v7.0.0 and
  v8.0.0 on the same day, 2026-12-14.
- `gonja` has configurable delimiters. Strict undefined values and
  keeping the trailing newline are both off by default.
- `jet` has `WithDelims`. It escapes HTML by default, which has to be
  replaced for pack files.
- `mustache` changes delimiters only through a tag inside each template,
  as far as its source shows. A missing variable renders as empty by
  default, and the setting is a package global.
- `liquid` has `Delims`. Strict variables are opt-in.

## Embedding options

| Option              | Latest, published   | Note                        |
| ------------------- | ------------------- | --------------------------- |
| `embed`             | with the toolchain  | No generated code           |
| `go-bindata`        | v3.1.3, 2020-02-26  | Generates Go code           |
| `go-bindata` fork   | v4.0.3, 2026-11-23  | `kevinburke`, same model    |
| `statik`            | v0.1.8, 2026-01-10  | Generates Go code           |
| `go.rice`           | v1.0.3, 2022-11-16  | Own build or append step    |
| `packr` v2          | v2.8.3, 2021-11-23  | Repository archived         |

Every third-party option adds a tool to run around the build, and those
that generate Go code add files that can drift from the pack tree.
`embed` reads the tree at compile time and exposes it as an `fs.FS`, the
same interface that `os.DirFS` gives for `--packs-dir`.

## What `embed` does to a pack tree

The probe found behavior that the decision has to handle:

- Without the `all:` prefix, files and directories that start with `.`
  or `_` are left out. `.claude/` and `files/_template/` disappeared.
- A directory that holds a `go.mod` is left out, with or without `all:`,
  and the build reports no error. The Go pack needs a `go.mod`.
- A symlink found while walking a directory is left out, with no error.
- Every file has mode `0444`, so executable bits are lost.

Also, a `.go` file in the pack tree becomes a package of the plinth
module, which the build, the tests and the architecture test would see.

## Decision

Use the standard library for both: `text/template` to render and `embed`
to carry the packs. No direct dependency is added, so ER-003 asks for no
new entry in `docs/DEPENDENCIES.md`.

### Contents

- Every pack file is rendered with `Delims("<%", "%>")` and
  `Option("missingkey=error")`. A placeholder is written `<% .name %>`.
- The data is a map. Every flag that a condition reads is always set.
- The built-in `printf` is replaced by a function that returns an error,
  because `%p` prints a memory address and would break R-017.
- A literal `<%` is written as the action `<% "<%" %>`.
- The renderer is a pure function of text and values.

### File names

- `@@name@@` tokens are replaced by a strict scanner, not by the engine.
  An unknown or leftover `@@` is an error.
- A rendered path segment that is empty, `.` or `..`, or that holds `/`
  or a NUL byte, is an error.
- A trailing `.tmpl` is removed from the name in the generated tree. A
  file that the Go or Git tools would act on inside the plinth
  repository is stored with it: `go.mod.tmpl`, `main.go.tmpl`,
  `.gitignore.tmpl`.

### Embedding and `--packs-dir`

- The packs live in `internal/adapters/packs/<pack-id>/`, embedded by
  the existing `internal/adapters` package with `//go:embed all:packs`.
  The dependency table does not change.
- The pack source is an `fs.FS` rooted at the packs root: the embedded
  tree, or `os.DirFS` of the `--packs-dir` value. One loader reads both.
- With `--packs-dir`, the embedded packs are not read. There is no
  merging and no fallback.
- The loader walks with `fs.WalkDir`, which visits names in sorted
  order. An entry that is neither a directory nor a regular file, such
  as a symlink, is an error.

### Modes

File modes never come from the pack source. `pack.toml` declares which
files are executable. The file-system adapter sets `0755` on those and
on directories, and `0644` on other files, independently of the umask.
An override tree and the embedded packs then give the same result.

## Consequences

- plinth adds no module for rendering or embedding, and both follow the
  Go toolchain of `go.mod`.
- A test must compare the embedded tree with the tree on disk, file by
  file and byte by byte. It is the control against files that `embed`
  drops without an error.
- A test of the embedded packs must reject a pack file named `go.mod`
  or ending in `.go`.
- Shell or other text that holds `<%`, such as `printf '<%s>'`, is read
  as an action. The probe shows a parse error, not wrong output.
- `text/template` has no raw block. A file with many literal `<%`, such
  as JSP or ERB, needs one action for each.
- Built-ins other than `printf` stay available. On a `map[string]any`,
  `index` with a missing key does not fail, even with `missingkey=error`:
  it renders the text `<no value>`. Pack files read placeholders with the
  dot form.
- A condition alone on a line leaves an empty line. Pack authors trim it
  with `<%-` or `-%>`, and the golden test catches mistakes.
- Editing an embedded pack needs a rebuild. `--packs-dir` avoids it
  during development.
- Protected path patterns that match at any depth, such as
  `**/.claude/**` and `**/AGENTS.md`, also match files of the core pack
  inside plinth. The owner signs those commits.
- A pack that needs an empty directory declares it in `pack.toml`,
  because `embed` leaves empty directories out.
- A Go toolchain upgrade that changes rendering shows up in the golden
  and snapshot tests.

## Spec impact

Q7 is resolved once ADR-005, ADR-011 and ADR-012 are accepted. The owner
then changes `docs/SPEC.md` in a signed commit:

- Section 7: remove Q7.
- R-003: reword the acceptance sentence that says "through a raw block".
  `text/template` has no raw block, and a literal `<%` is written as an
  action.
- Section 4: add to the `pack.toml` fields the executable files and the
  empty directories that this ADR relies on.

## Sources

All read on 2026-12-26.

- Versions and publication dates: the Go module proxy, at
  `https://proxy.golang.org/<module>/@latest`, for the modules
  `github.com/flosch/pongo2/v8`, `github.com/nikolalohinski/gonja/v2`,
  `github.com/CloudyKit/jet/v6`, `github.com/cbroglie/mustache`,
  `github.com/osteele/liquid`, `github.com/valyala/quicktemplate`,
  `github.com/go-bindata/go-bindata/v3`,
  `github.com/kevinburke/go-bindata/v4`, `github.com/rakyll/statik`,
  `github.com/GeertJohan/go.rice` and `github.com/gobuffalo/packr/v2`
- License and archive status: the GitHub API, at
  `https://api.github.com/repos/<owner>/<repository>`, for the
  repositories of those modules
- Delimiters and defaults of the engines: the source of the versions in
  the table
- `embed`: <https://pkg.go.dev/embed>
- `text/template`: <https://pkg.go.dev/text/template>

## Amendments

None.
