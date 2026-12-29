#!/usr/bin/env bash
# Pipeline step: every statement of every package is covered, with no
# exclusions (R-023, ER-005). It fails on an exclusion file, a coverage
# ignore directive, a build constraint (a //go:build line or a GOOS/GOARCH
# file name suffix that leaves a Go file out of the build), a package with
# statements that writes no block to the profile, or a GOFLAGS that changes
# what is built or measured. The blocks come from the merged profile, not
# from the rounded figure that go test prints.
set -u -o pipefail
# shellcheck source=../lib/go.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/go.sh"
inherited_goflags=${GOFLAGS:-}
go_setup go-coverage

case $inherited_goflags in
  *-tags* | *-coverpkg* | *-overlay* | *-run* | *-skip* | *-short* | *-test.* | \
    *-exec* | *-toolexec*)
    printf 'go-coverage: GOFLAGS must not change the measure: %s\n' \
      "$inherited_goflags" >&2
    exit 1
    ;;
esac

bad=0
while IFS= read -r hit; do
  printf 'go-coverage: coverage exclusion file: %s\n' "${hit#./}" >&2
  bad=1
done < <(find . -name .git -prune -o -type f \
  \( -name '.codecov.yml' -o -name 'codecov.yml' -o -name '.codecov.yaml' \
  -o -name 'codecov.yaml' -o -name '.coverignore' -o -name '.covignore' \
  -o -name '.testcoverage.yml' -o -name '.testcoverage.yaml' \) -print |
  LC_ALL=C sort)

while IFS= read -r hit; do
  printf 'go-coverage: ignore directive or build constraint at %s\n' \
    "${hit#./}" >&2
  bad=1
done < <(find . -type f -name '*.go' -print0 | LC_ALL=C xargs -0 -r grep -HnE \
  '^[[:space:]]*(//[[:space:]]*(go:build|\+build)([[:space:]]|$)|//[[:space:]]*(coverage|cover|cov)[:-]?[[:space:]]*(ignore|exclude|off)|//[[:space:]]*no-?cover)|LCOV_EXCL' \
  2>/dev/null | LC_ALL=C sort || true)

# Files that go leaves out of the build, whatever the reason (a build tag or
# a _windows.go style suffix): their statements would never be measured.
while IFS= read -r hit; do
  printf 'go-coverage: file left out of the build: %s\n' "$hit" >&2
  bad=1
done < <(go list -e -f \
  '{{if .IgnoredGoFiles}}{{.ImportPath}} {{.IgnoredGoFiles}}{{end}}' \
  ./... 2>/dev/null | LC_ALL=C sort)

((bad == 0)) || {
  printf 'go-coverage: exclusions are not allowed\n' >&2
  exit 1
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-cover.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

out=$(go test -count=1 -covermode=atomic -coverprofile="$tmp/cover.out" \
  ./... 2>&1)
rc=$?
if ((rc != 0)); then
  printf '%s\n' "$out"
  exit 1
fi

files=$tmp/files.tsv
go list -f \
  '{{range .GoFiles}}{{$.ImportPath}}{{"\t"}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}' \
  ./... >"$files" || exit 1

expected=$tmp/expected.txt
: >"$expected" || exit 1
has_pkg=
while IFS=$'\t' read -r pkg file; do
  [[ -n $pkg && -n $file ]] || continue
  [[ $pkg == "$has_pkg" ]] && continue
  has_stmt=$(go tool cover -mode=atomic -var=__plinth_cover__ "$file" | awk '
    /^var __plinth_cover__ = struct \{$/ {
      in_cover = 1
      in_numstmt = 0
      has_stmt = 0
      next
    }
    in_cover && /^\tNumStmt: \[[0-9]+\]uint16\{$/ {
      in_numstmt = 1
      next
    }
    in_numstmt && /^\t\},$/ {
      in_numstmt = 0
      in_cover = 0
      next
    }
    in_numstmt && /^\t\t[0-9]+, \/\/ [0-9]+$/ {
      n = $1
      sub(/,$/, "", n)
      if (n + 0 > 0) has_stmt = 1
    }
    END {
      if (has_stmt) print "yes"
    }') || exit 1
  if [[ $has_stmt == yes ]]; then
    has_pkg=$pkg
    printf '%s\n' "$pkg" >>"$expected" || exit 1
  fi
done <"$files"

# A package with statements must write at least one block to the profile, or
# a TestMain that exits early could silence coverage for the whole package.
missing=$(awk -v expected_file="$expected" '
  BEGIN {
    while ((getline pkg < expected_file) > 0) {
      if (pkg != "") expected[pkg] = 1
    }
    close(expected_file)
  }
  NR > 1 {
    stmts = $(NF - 1)
    if (stmts + 0 <= 0) next
    package = $0
    sub(/ [0-9]+ [0-9]+$/, "", package)
    sub(/:[0-9]+\.[0-9]+,[0-9]+\.[0-9]+$/, "", package)
    sub(/\/[^\/]*$/, "", package)
    seen[package] = 1
  }
  END {
    for (pkg in expected) {
      if (!(pkg in seen)) print pkg
    }
  }' "$tmp/cover.out" | LC_ALL=C sort) || exit 1

if [[ -n $missing ]]; then
  while IFS= read -r pkg; do
    printf 'go-coverage: package has no coverage block: %s\n' "$pkg" >&2
  done <<<"$missing"
  bad=1
fi

# One profile line per block: <file>:<from>,<to> <statements> <count>. A
# package with no test files still has its blocks, with count 0.
uncovered=$(awk '
  NR > 1 {
    count = $NF
    stmts = $(NF - 1)
    if (stmts + 0 <= 0) next
    block = $0
    sub(/ [0-9]+ [0-9]+$/, "", block)
    statements[block] = stmts
    if (count + 0 > 0) hit[block] = 1
  }
  END {
    for (block in statements) {
      if (block in hit) continue
      pos = block
      sub(/.*:/, "", pos)
      package = block
      sub(/:[0-9]+\.[0-9]+,[0-9]+\.[0-9]+$/, "", package)
      file = package
      sub(/\/[^\/]*$/, "", package)
      sub(/.*\//, "", file)
      split(pos, edge, /[.,]/)
      printf "%s: %s lines %d-%d not covered\n", package, file, edge[1], edge[3]
    }
  }' "$tmp/cover.out" | LC_ALL=C sort -V) || exit 1

if [[ -n $uncovered ]]; then
  while IFS= read -r block; do
    printf 'go-coverage: %s\n' "$block" >&2
  done <<<"$uncovered"
  bad=1
fi

((bad == 0)) || exit 1
printf 'go-coverage: every statement of every package is covered\n'
