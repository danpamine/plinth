#!/usr/bin/env bash
# Pipeline step: check formatting without rewriting any file. In pre-commit
# it is skipped when no Rust file or Rust formatting setting is staged.
set -u -o pipefail
cd "${PROJECT_ROOT:?PROJECT_ROOT is not set}" || exit 1
# shellcheck source=../lib/staged.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/staged.sh"
staged_skip_unless 'Rust files' '\.rs$' '^Cargo\.toml$' '^.*/Cargo\.toml$' \
  '^rust-toolchain\.toml$' '^rustfmt\.toml$' '^\.rustfmt\.toml$'
exec cargo fmt --all -- --check
