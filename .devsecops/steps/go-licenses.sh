#!/usr/bin/env bash
# Pipeline step: fail when a Go dependency has a license outside the allow list
# in config/go-licence-detector.json (ADR-008). Downloads every module first,
# fails when any non-main module has no directory, and fails on empty or failed
# go list output because go-licence-detector exits 0 in those cases.
set -u -o pipefail
# shellcheck source=../lib/go.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/go.sh"
go_setup go-licenses

fail() {
  printf 'go-licenses: %s\n' "$1" >&2
  exit 1
}

rules=config/go-licence-detector.json
[[ -f $rules ]] || fail "rules file not found: $rules"
command -v go-licence-detector >/dev/null 2>&1 ||
  fail 'go-licence-detector is not installed'

go mod download all || fail 'go mod download all failed'

modules=$(mktemp "${TMPDIR:-/tmp}/plinth-go-licenses-modules.XXXXXX") ||
  fail 'cannot create a temporary module list'
trap 'rm -f "$modules"' EXIT HUP INT TERM

go list -m -json all > "$modules" || fail 'go list -m -json all failed'
[[ -s $modules ]] || fail 'go list -m -json all returned no module'

dirs=$(go list -m -f '{{if not .Main}}{{.Path}}{{"\t"}}{{.Dir}}{{end}}' all) ||
  fail 'go list -m -f failed'
missing=0
while IFS=$'\t' read -r path dir; do
  [[ -n $path ]] || continue
  if [[ -z $dir || ! -d $dir ]]; then
    printf 'go-licenses: module has no directory: %s\n' "$path" >&2
    missing=1
  fi
done <<< "$dirs"
((missing == 0)) || fail 'non-main module has no directory in the module cache'

go-licence-detector -includeIndirect -rules "$rules" -in "$modules" || exit 1
