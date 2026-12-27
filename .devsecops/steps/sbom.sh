#!/usr/bin/env bash
# Pipeline step: record the CycloneDX SBOM of the plinth binary in the build
# output. The app mode lists what cmd/plinth links, so test dependencies are
# left out (ADR-008).
set -u -o pipefail
# shellcheck source=../lib/go.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/go.sh"
go_setup sbom

if ! command -v cyclonedx-gomod >/dev/null 2>&1; then
  printf 'sbom: cyclonedx-gomod is not installed\n' >&2
  exit 1
fi
out=target/sbom/plinth.cdx.json
mkdir -p "${out%/*}" && rm -f "$out" || exit 1
cyclonedx-gomod app -json -output "$out" -main cmd/plinth . || exit 1
if [[ ! -s $out ]]; then
  printf 'sbom: cyclonedx-gomod wrote no SBOM\n' >&2
  exit 1
fi
printf 'sbom: recorded in %s\n' "$out"
