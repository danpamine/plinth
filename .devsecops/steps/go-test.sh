#!/usr/bin/env bash
# Pipeline step: go test with the race detector and shuffled order (R-010).
# A package with no test file, no executed declared TestXxx function, or any
# declared TestXxx function that did not execute fails, and so does a module
# with no tests or a skipped test: the step never passes -short, -skip or -run,
# rejects skip calls in test files, and fails on any test that reports SKIP at
# run time. Execution is proved via a -overlay nonce written by each declared
# test body, not by test2json run events or printed text.
set -u -o pipefail
# shellcheck source=../lib/go.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/go.sh"
go_setup go-test

bad=0
while IFS= read -r hit; do
  printf 'go-test: skipped test at %s\n' "$hit" >&2
  bad=1
done < <(find . -type f -name '*_test.go' -print0 |
  xargs -0 -r grep -HnE '\.Skip(Now|f)?\(' 2>/dev/null || true)
((bad == 0)) || {
  printf 'go-test: skipped tests are not allowed\n' >&2
  exit 1
}

untested=$(go list -f \
  '{{if not (or .TestGoFiles .XTestGoFiles)}}{{.ImportPath}}{{end}}' ./...) ||
  exit 1
if [[ -n $untested ]]; then
  while IFS= read -r package; do
    printf 'go-test: package without a test file: %s\n' "$package" >&2
  done <<<"$untested"
  exit 1
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-go-test.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

expected_file=$tmp/packages.txt
go list -f \
  '{{if or .TestGoFiles .XTestGoFiles}}{{.ImportPath}}{{end}}' ./... \
  >"$expected_file" || exit 1

list_json=$tmp/list.json
go list -json ./... >"$list_json" || exit 1

cat <<'EOF' >"$tmp/prepare_tests.go" || exit 1
package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"unicode"
	"unicode/utf8"
)

type pkgInfo struct {
	ImportPath   string
	Dir          string
	TestGoFiles  []string
	XTestGoFiles []string
}

type declEntry struct {
	id   int
	pkg  string
	name string
}

type edit struct {
	offset int
	text   string
}

func isTestName(name string) bool {
	if len(name) < len("Test") || name[:len("Test")] != "Test" {
		return false
	}
	if len(name) == len("Test") {
		return true
	}
	r, _ := utf8.DecodeRuneInString(name[len("Test"):])
	return !unicode.IsLower(r)
}

func testingImports(file *ast.File) (map[string]bool, bool) {
	names := map[string]bool{}
	dot := false
	for _, spec := range file.Imports {
		path, err := strconv.Unquote(spec.Path.Value)
		if err != nil || path != "testing" {
			continue
		}
		if spec.Name == nil {
			names["testing"] = true
			continue
		}
		switch spec.Name.Name {
		case "_":
		case ".":
			dot = true
		default:
			names[spec.Name.Name] = true
		}
	}
	return names, dot
}

func isTestingT(expr ast.Expr, names map[string]bool, dot bool) bool {
	star, ok := expr.(*ast.StarExpr)
	if !ok {
		return false
	}
	if ident, ok := star.X.(*ast.Ident); ok {
		return dot && ident.Name == "T"
	}
	sel, ok := star.X.(*ast.SelectorExpr)
	if !ok || sel.Sel.Name != "T" {
		return false
	}
	ident, ok := sel.X.(*ast.Ident)
	return ok && names[ident.Name]
}

func isTestFunc(fn *ast.FuncDecl, names map[string]bool, dot bool) bool {
	if fn.Recv != nil || fn.Body == nil || !isTestName(fn.Name.Name) {
		return false
	}
	if fn.Type.TypeParams != nil && fn.Type.TypeParams.NumFields() > 0 {
		return false
	}
	if fn.Type.Results != nil && fn.Type.Results.NumFields() > 0 {
		return false
	}
	params := fn.Type.Params
	if params == nil || len(params.List) != 1 || len(params.List[0].Names) > 1 {
		return false
	}
	return isTestingT(params.List[0].Type, names, dot)
}

func applyEdits(src []byte, edits []edit) []byte {
	sort.Slice(edits, func(i, j int) bool {
		return edits[i].offset < edits[j].offset
	})
	var out []byte
	pos := 0
	for _, e := range edits {
		out = append(out, src[pos:e.offset]...)
		out = append(out, e.text...)
		pos = e.offset
	}
	return append(out, src[pos:]...)
}

func fatal(err error) {
	fmt.Fprintf(os.Stderr, "go-test: %v\n", err)
	os.Exit(1)
}

func makeNonce() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		fatal(err)
	}
	return hex.EncodeToString(b[:])
}

func main() {
	nonce := makeNonce()
	workDir, err := filepath.Abs(".")
	if err != nil {
		fatal(err)
	}
	proofPath := filepath.Join(workDir, "proof.tsv")
	proofFile, err := os.OpenFile(proofPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o600)
	if err != nil {
		fatal(err)
	}
	if err := proofFile.Close(); err != nil {
		fatal(err)
	}
	overlayDir := filepath.Join(workDir, "overlay")
	if err := os.MkdirAll(overlayDir, 0o700); err != nil {
		fatal(err)
	}
	if err := os.WriteFile(filepath.Join(workDir, "nonce.txt"), []byte(nonce+"\n"), 0o600); err != nil {
		fatal(err)
	}

	f, err := os.Open(os.Args[1])
	if err != nil {
		fatal(err)
	}
	defer f.Close()

	dec := json.NewDecoder(f)
	fset := token.NewFileSet()
	replace := map[string]string{}
	var decls []declEntry
	nextID := 0
	fileIdx := 0

	for {
		var pkg pkgInfo
		err := dec.Decode(&pkg)
		if err == io.EOF {
			break
		}
		if err != nil {
			fatal(err)
		}
		files := append([]string{}, pkg.TestGoFiles...)
		files = append(files, pkg.XTestGoFiles...)
		for _, name := range files {
			path := filepath.Join(pkg.Dir, name)
			src, err := os.ReadFile(path)
			if err != nil {
				fatal(err)
			}
			parsed, err := parser.ParseFile(fset, path, src, 0)
			if err != nil {
				fatal(err)
			}
			names, dot := testingImports(parsed)
			if len(names) == 0 && !dot {
				continue
			}
			tokFile := fset.File(parsed.Pos())
			var edits []edit
			for _, decl := range parsed.Decls {
				fn, ok := decl.(*ast.FuncDecl)
				if !ok || !isTestFunc(fn, names, dot) {
					continue
				}
				id := nextID
				nextID++
				decls = append(decls, declEntry{id: id, pkg: pkg.ImportPath, name: fn.Name.Name})
				stmt := fmt.Sprintf(
					"if __pf, __pe := __plinth_os_%s.OpenFile(%s, __plinth_os_%s.O_APPEND|__plinth_os_%s.O_WRONLY, 0o600); __pe != nil { panic(__pe) } else { if _, __we := __pf.WriteString(%s); __we != nil { panic(__we) }; if __ce := __pf.Close(); __ce != nil { panic(__ce) } };",
					nonce, strconv.Quote(proofPath), nonce, nonce, strconv.Quote(fmt.Sprintf("%s\t%d\n", nonce, id)),
				)
				edits = append(edits, edit{offset: tokFile.Offset(fn.Body.Lbrace) + 1, text: stmt})
			}
			if len(edits) == 0 {
				continue
			}
			lastImportEnd := 0
			for _, decl := range parsed.Decls {
				gd, ok := decl.(*ast.GenDecl)
				if ok && gd.Tok == token.IMPORT {
					lastImportEnd = tokFile.Offset(gd.End())
				}
			}
			edits = append(edits, edit{
				offset: lastImportEnd,
				text:   fmt.Sprintf(";import __plinth_os_%s \"os\";", nonce),
			})
			patched := applyEdits(src, edits)
			dst := filepath.Join(overlayDir, fmt.Sprintf("%d.go", fileIdx))
			fileIdx++
			if err := os.WriteFile(dst, patched, 0o600); err != nil {
				fatal(err)
			}
			replace[path] = dst
		}
	}

	sort.Slice(decls, func(i, j int) bool {
		if decls[i].pkg != decls[j].pkg {
			return decls[i].pkg < decls[j].pkg
		}
		if decls[i].name != decls[j].name {
			return decls[i].name < decls[j].name
		}
		return decls[i].id < decls[j].id
	})
	var declBuf []byte
	for _, d := range decls {
		declBuf = append(declBuf, fmt.Sprintf("%d\t%s\t%s\n", d.id, d.pkg, d.name)...)
	}
	if err := os.WriteFile(filepath.Join(workDir, "declared.tsv"), declBuf, 0o600); err != nil {
		fatal(err)
	}
	overlayJSON, err := json.Marshal(struct{ Replace map[string]string }{Replace: replace})
	if err != nil {
		fatal(err)
	}
	if err := os.WriteFile(filepath.Join(workDir, "overlay.json"), overlayJSON, 0o600); err != nil {
		fatal(err)
	}
}
EOF

(cd "$tmp" && go run prepare_tests.go list.json) || exit 1
declared_file=$tmp/declared.tsv
proof_file=$tmp/proof.tsv
overlay_file=$tmp/overlay.json
IFS= read -r proof_nonce <"$tmp/nonce.txt" || exit 1

events=$tmp/events.jsonl
go test -json -race -shuffle=on -count=1 -overlay="$overlay_file" ./... \
  >"$events" 2>&1
rc=$?

json_helpers='
function hex_val(c,    pos) {
  pos = index("0123456789abcdef", tolower(c))
  return pos > 0 ? pos - 1 : -1
}
function unescape_u(h,    v, i, d) {
  v = 0
  for (i = 1; i <= 4; i++) {
    d = hex_val(substr(h, i, 1))
    if (d < 0) {
      return "\\u" h
    }
    v = v * 16 + d
  }
  if (v < 128) {
    return sprintf("%c", v)
  }
  if (v < 2048) {
    return sprintf("%c%c", 192 + int(v / 64), 128 + (v % 64))
  }
  return sprintf("%c%c%c", 224 + int(v / 4096), 128 + (int(v / 64) % 64),
    128 + (v % 64))
}
function read_json_str(s, pos,    n, out, rest, q, b, c) {
  n = length(s)
  if (substr(s, pos, 1) != "\"") {
    json_pos = pos
    json_ok = 0
    return ""
  }
  pos++
  out = ""
  while (pos <= n) {
    rest = substr(s, pos)
    q = index(rest, "\"")
    b = index(rest, "\\")
    if (q == 0) {
      json_ok = 0
      return ""
    }
    if (b == 0 || q < b) {
      out = out substr(rest, 1, q - 1)
      json_pos = pos + q
      json_ok = 1
      return out
    }
    out = out substr(rest, 1, b - 1)
    pos += b
    if (pos > n) {
      json_ok = 0
      return ""
    }
    c = substr(s, pos, 1)
    pos++
    if (c == "\"" || c == "\\" || c == "/") out = out c
    else if (c == "n") out = out "\n"
    else if (c == "r") out = out "\r"
    else if (c == "t") out = out "\t"
    else if (c == "b") out = out "\b"
    else if (c == "f") out = out "\f"
    else if (c == "u") {
      out = out unescape_u(substr(s, pos, 4))
      pos += 4
    } else {
      out = out c
    }
  }
  json_ok = 0
  return ""
}
function parse_event(line,    n, pos, ch, key, val, depth) {
  split("", ev)
  n = length(line)
  if (n < 2 || substr(line, 1, 1) != "{") {
    return 0
  }
  pos = 2
  while (pos <= n) {
    while (pos <= n && substr(line, pos, 1) ~ /[ \t\r,]/) pos++
    if (pos > n) return 0
    ch = substr(line, pos, 1)
    if (ch == "}") return 1
    if (ch != "\"") return 0
    key = read_json_str(line, pos)
    if (!json_ok) return 0
    pos = json_pos
    while (pos <= n && substr(line, pos, 1) ~ /[ \t\r]/) pos++
    if (substr(line, pos, 1) != ":") return 0
    pos++
    while (pos <= n && substr(line, pos, 1) ~ /[ \t\r]/) pos++
    ch = substr(line, pos, 1)
    if (ch == "\"") {
      val = read_json_str(line, pos)
      if (!json_ok) return 0
      pos = json_pos
      ev[key] = val
    } else {
      depth = 0
      while (pos <= n) {
        ch = substr(line, pos, 1)
        if (ch == "\"") {
          read_json_str(line, pos)
          if (!json_ok) return 0
          pos = json_pos
          continue
        }
        if (ch == "{" || ch == "[") depth++
        else if (ch == "}" || ch == "]") {
          if (depth == 0) break
          depth--
        } else if (ch == "," && depth == 0) {
          break
        }
        pos++
      }
    }
  }
  return 0
}
'

print_failure_summary() {
  local limit=${ENGINE_TAIL_LINES:-25}
  awk -v limit="$limit" "$json_helpers"'
    function format_pkg(p,    pkg, meta, line) {
      pkg = failed_pkgs[p]
      meta = ""
      if (pkg_shuffle[pkg] != "") {
        meta = "-test.shuffle " pkg_shuffle[pkg]
      }
      if (pkg_race[pkg]) {
        meta = (meta == "" ? "data race" : meta ", data race")
      }
      if (pkg_panic[pkg]) {
        meta = (meta == "" ? "panic" : meta ", panic")
      }
      if (pkg_reason[pkg] != "") {
        meta = (meta == "" ? pkg_reason[pkg] : meta ", " pkg_reason[pkg])
      }
      line = "  FAIL " pkg
      if (meta != "") {
        line = line " (" meta ")"
      }
      return line
    }
    function handle_line(pkg, line,    name, reason) {
      if (line ~ /^-test\.shuffle [^[:space:]]+/) {
        split(line, parts, /[[:space:]]+/)
        pkg_shuffle[pkg] = parts[2]
        return
      }
      if (line ~ /^WARNING: DATA RACE$/) {
        pkg_race[pkg] = 1
        return
      }
      if (line ~ /^panic: /) {
        pkg_panic[pkg] = 1
        return
      }
      if (line ~ /^[[:space:]]*--- FAIL: [^[:space:]]+/) {
        name = line
        sub(/^[[:space:]]*--- FAIL: /, "", name)
        sub(/ \([^)]*\)$/, "", name)
        pkg_tests[pkg, ++pkg_ntests[pkg]] = name
        return
      }
      if (line ~ /^FAIL\t/) {
        reason = ""
        if (match(line, /\[[^\]]+\]$/)) {
          reason = substr(line, RSTART + 1, RLENGTH - 2)
        }
        pkg_reason[pkg] = reason
      }
    }
    function feed(pkg, text,    nl, line) {
      pending[pkg] = pending[pkg] text
      while ((nl = index(pending[pkg], "\n")) > 0) {
        line = substr(pending[pkg], 1, nl - 1)
        pending[pkg] = substr(pending[pkg], nl + 1)
        handle_line(pkg, line)
      }
    }
    function flush_pkg(pkg) {
      if (pending[pkg] != "") {
        handle_line(pkg, pending[pkg])
        pending[pkg] = ""
      }
    }
    BEGIN {
      if (limit < 3) {
        limit = 3
      }
      pcount = 0
      tcount = 0
    }
    {
      if (!parse_event($0)) {
        print
        next
      }
      action = ev["Action"]
      if (action == "build-output") {
        printf "%s", ev["Output"]
        next
      }
      if (action == "output") {
        printf "%s", ev["Output"]
        if (ev["Package"] != "") {
          feed(ev["Package"], ev["Output"])
        }
        next
      }
      if (action == "fail" && ev["Test"] == "" && ev["Package"] != "") {
        pkg = ev["Package"]
        flush_pkg(pkg)
        if (!(pkg in failed_seen)) {
          failed_seen[pkg] = 1
          failed_pkgs[++pcount] = pkg
          tcount += pkg_ntests[pkg]
        }
      }
    }
    END {
      print "go-test: failure summary"
      if (pcount == 0) {
        print "  no package failure summary available"
        exit 0
      }
      if (1 + pcount > limit || (1 + pcount == limit && tcount > 0)) {
        shown = limit - 2
        for (p = 1; p <= shown; p++) {
          print format_pkg(p)
        }
        omitted_pkgs = pcount - shown
        if (tcount > 0) {
          printf "  ... and %d more failed package(s), %d failing test(s) omitted\n", omitted_pkgs, tcount
        } else {
          printf "  ... and %d more failed package(s) omitted\n", omitted_pkgs
        }
        exit 0
      }
      for (p = 1; p <= pcount; p++) {
        print format_pkg(p)
      }
      if (tcount == 0) {
        exit 0
      }
      rem = limit - 1 - pcount
      emit_n = 0
      for (p = 1; p <= pcount; p++) {
        next_idx[p] = 1
      }
      while (emit_n < tcount) {
        progressed = 0
        for (p = 1; p <= pcount; p++) {
          pkg = failed_pkgs[p]
          if (next_idx[p] <= pkg_ntests[pkg]) {
            emit_n++
            ordered_pkg[emit_n] = pkg
            ordered_test[emit_n] = pkg_tests[pkg, next_idx[p]]
            next_idx[p]++
            progressed = 1
          }
        }
        if (!progressed) {
          break
        }
      }
      if (tcount <= rem) {
        for (i = 1; i <= tcount; i++) {
          printf "  test %s: %s\n", ordered_pkg[i], ordered_test[i]
        }
      } else {
        show_tests = rem - 1
        for (i = 1; i <= show_tests; i++) {
          printf "  test %s: %s\n", ordered_pkg[i], ordered_test[i]
        }
        omitted_tests = tcount - show_tests
        printf "  ... and %d more failing test(s) omitted\n", omitted_tests
      }
    }
  ' "$1"
}

if ((rc != 0)); then
  print_failure_summary "$events"
  exit 1
fi

awk -v expected_file="$expected_file" -v declared_file="$declared_file" \
  -v proof_file="$proof_file" -v proof_nonce="$proof_nonce" \
  "$json_helpers"'
  function handle_line(pkg, line) {
    if (line ~ /^[[:space:]]*--- SKIP/) {
      print line > "/dev/stderr"
      skip_seen = 1
      skip_printed = 1
      return
    }
    if (line ~ /^(ok|\?)[[:space:]]/) {
      summary[++scount] = line
    }
  }
  function feed(pkg, text,    nl, line) {
    pending[pkg] = pending[pkg] text
    while ((nl = index(pending[pkg], "\n")) > 0) {
      line = substr(pending[pkg], 1, nl - 1)
      pending[pkg] = substr(pending[pkg], nl + 1)
      handle_line(pkg, line)
    }
  }
  BEGIN {
    expected_count = 0
    while ((getline pkg < expected_file) > 0) {
      if (pkg != "") {
        expected[++expected_count] = pkg
      }
    }
    close(expected_file)
    declared_count = 0
    while ((getline line < declared_file) > 0) {
      t1 = index(line, "\t")
      if (t1 > 1) {
        id = substr(line, 1, t1 - 1)
        rest = substr(line, t1 + 1)
        t2 = index(rest, "\t")
        if (t2 > 1) {
          pkg = substr(rest, 1, t2 - 1)
          name = substr(rest, t2 + 1)
          if (name != "") {
            declared_count++
            declared_id[declared_count] = id
            declared_pkg[declared_count] = pkg
            declared_name[declared_count] = name
          }
        }
      }
    }
    close(declared_file)
    while ((getline line < proof_file) > 0) {
      t1 = index(line, "\t")
      if (t1 > 1 && substr(line, 1, t1 - 1) == proof_nonce) {
        proved[substr(line, t1 + 1)] = 1
      }
    }
    close(proof_file)
    scount = 0
    skip_seen = 0
    skip_printed = 0
    any_ran = 0
  }
  {
    if (!parse_event($0)) {
      next
    }
    action = ev["Action"]
    pkg = ev["Package"]
    if (action == "skip" && ev["Test"] != "") {
      skip_seen = 1
      if (!skip_printed) {
        printf "go-test: skipped %s: %s\n", pkg, ev["Test"] > "/dev/stderr"
      }
      next
    }
    if (action == "output" && pkg != "") {
      feed(pkg, ev["Output"])
    }
  }
  END {
    for (pkg in pending) {
      if (pending[pkg] != "") {
        handle_line(pkg, pending[pkg])
      }
    }
    if (skip_seen) {
      print "go-test: a test was skipped at run time" > "/dev/stderr"
      exit 1
    }
    for (i = 1; i <= scount; i++) {
      print summary[i]
    }
    missed_count = 0
    for (i = 1; i <= declared_count; i++) {
      id = declared_id[i]
      pkg = declared_pkg[i]
      name = declared_name[i]
      if (id in proved) {
        ran[pkg] = 1
        any_ran = 1
      } else if (!((pkg, name) in missed_seen)) {
        missed_seen[pkg, name] = 1
        missed_count++
        missed_pkg[missed_count] = pkg
        missed_name[missed_count] = name
      }
    }
    missing = 0
    for (i = 1; i <= expected_count; i++) {
      pkg = expected[i]
      if (!(pkg in ran)) {
        printf "go-test: package ran no test: %s\n", pkg > "/dev/stderr"
        missing = 1
      }
    }
    for (i = 1; i <= missed_count; i++) {
      printf "go-test: test did not run: %s: %s\n", missed_pkg[i], missed_name[i] > "/dev/stderr"
      missing = 1
    }
    if (!any_ran) {
      print "go-test: the module has no tests" > "/dev/stderr"
      missing = 1
    }
    exit missing
  }
' "$events"
