#!/usr/bin/env bash
# Pipeline step: enforce the cargo-deny policy in deny.toml.
set -u -o pipefail
cd "${PROJECT_ROOT:?PROJECT_ROOT is not set}" || exit 1
exec cargo deny check
