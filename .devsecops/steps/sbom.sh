#!/usr/bin/env bash
# Pipeline step: record a CycloneDX SBOM in the build output. A workspace
# produces one file per crate; every file is moved into target/sbom.
set -u -o pipefail
root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
if ! command -v cargo-cyclonedx >/dev/null 2>&1; then
  printf 'sbom: cargo-cyclonedx is not installed\n' >&2
  exit 1
fi
cd "$root" || exit 1
out="${CARGO_TARGET_DIR:-$root/target}/sbom"
mkdir -p "$out" || exit 1
find "$root" \
  \( -path "$root/target" -o -path "$root/.git" -o -path "$root/.devsecops" \) -prune \
  -o -name plinth-sbom.json -type f -exec rm -f {} +
cargo cyclonedx --format json --override-filename plinth-sbom || exit 1
count=0
while IFS= read -r -d '' file; do
  if [[ ! -s $file ]]; then
    printf 'sbom: %s is empty\n' "$file" >&2
    exit 1
  fi
  rel=${file#"$root"/}
  dir=${rel%/plinth-sbom.json}
  if [[ $dir == "$rel" ]]; then
    name=workspace
  else
    name=${dir//\//_}
  fi
  mv -f "$file" "$out/$name.json" || exit 1
  count=$((count + 1))
done < <(find "$root" \
  \( -path "$root/target" -o -path "$root/.git" -o -path "$root/.devsecops" \) -prune \
  -o -name plinth-sbom.json -type f -print0)
if ((count == 0)); then
  printf 'sbom: cargo-cyclonedx wrote no SBOM\n' >&2
  exit 1
fi
printf 'SBOM: %d file(s) recorded in %s\n' "$count" "$out"
