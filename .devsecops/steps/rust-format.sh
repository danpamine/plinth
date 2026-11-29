#!/usr/bin/env bash
# Pipeline step: check formatting without rewriting any file.
set -u -o pipefail
cd "${PROJECT_ROOT:?PROJECT_ROOT is not set}" || exit 1
exec cargo fmt --all -- --check
