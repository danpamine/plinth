#!/usr/bin/env bash
# Pipeline step: compile every crate in the workspace.
set -u -o pipefail
cd "${PROJECT_ROOT:?PROJECT_ROOT is not set}" || exit 1
exec cargo build --workspace
