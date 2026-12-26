#!/usr/bin/env bash
# Pipeline step: go vet on every package of the Go module.
set -u -o pipefail
# shellcheck source=../lib/go.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/go.sh"
go_setup go-vet
exec go vet ./...
