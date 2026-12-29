#!/usr/bin/env bash
# Pipeline step: go test with the race detector and shuffled order (R-010).
# A package with no test file or no test run event fails, and so does a
# module with no tests or a skipped test: the step never passes -short,
# -skip or -run, rejects skip calls in test files, and fails on any test
# that reports SKIP at run time.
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

events=$tmp/events.jsonl
go test -json -race -shuffle=on -count=1 ./... >"$events" 2>&1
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

awk -v expected_file="$expected_file" "$json_helpers"'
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
    if (action == "run" && ev["Test"] != "" && pkg != "") {
      ran[pkg] = 1
      any_ran = 1
      next
    }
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
    missing = 0
    for (i = 1; i <= expected_count; i++) {
      pkg = expected[i]
      if (!(pkg in ran)) {
        printf "go-test: package ran no test: %s\n", pkg > "/dev/stderr"
        missing = 1
      }
    }
    if (!any_ran) {
      print "go-test: the module has no tests" > "/dev/stderr"
      missing = 1
    }
    exit missing
  }
' "$events"
