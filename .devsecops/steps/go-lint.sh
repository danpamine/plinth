#!/usr/bin/env bash
# Pipeline step: golangci-lint with the strict .golangci.yml (ER-005).
# Anything that could hide a finding fails the step: a changed or second
# configuration, a suppression comment, or a Go file that ./... leaves out.
set -u -o pipefail
# shellcheck source=../lib/go.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/go.sh"
go_setup go-lint

# git hash-object of .golangci.yml; both files are protected.
locked_config=a6daaac78dd41ca831cc94e5177aad942ded5f97

fail() {
  printf 'go-lint: %s\n' "$1" >&2
  exit 1
}

[[ -f .golangci.yml ]] || fail 'configuration not found: .golangci.yml'
[[ $(git hash-object --no-filters .golangci.yml) == "$locked_config" ]] ||
  fail '.golangci.yml differs from the locked configuration'
extra=$(find . -name .git -prune -o -type f \
  \( -name '.golangci.*' -o -name 'golangci.*' \) ! -path ./.golangci.yml \
  -print) || exit 1
[[ -z $extra ]] || fail "extra configuration file: $extra"

files=$(find . -name .git -prune -o -type f -name '*.go' -print | sed 's|^\./||' |
  LC_ALL=C sort) || exit 1

if grep -rnE --include='*.go' \
  '//[/[:space:]]*(nolint|#nosec|revive:disable|lint:(file-)?ignore)' .; then
  fail 'suppression comment is not allowed'
fi

listed=$(go list -f '{{range .GoFiles}}{{$.Dir}}/{{.}}
{{end}}{{range .CgoFiles}}{{$.Dir}}/{{.}}
{{end}}{{range .TestGoFiles}}{{$.Dir}}/{{.}}
{{end}}{{range .XTestGoFiles}}{{$.Dir}}/{{.}}
{{end}}' ./...) || exit 1
while IFS= read -r file; do
  [[ -n $file ]] || continue
  grep -qxF -- "$PWD/$file" <<<"$listed" ||
    fail "Go file is not linted: $file"
done <<<"$files"

command -v golangci-lint >/dev/null 2>&1 || fail 'golangci-lint is not installed'
exec golangci-lint run --allow-parallel-runners --config .golangci.yml ./...
