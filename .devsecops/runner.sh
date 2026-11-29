#!/usr/bin/env bash
# Pipeline entry point: .devsecops/runner.sh <pre-commit|pre-push|ci>
#
# The graph is composed by the tasks that add steps. This file owns the
# mode contract: there are exactly three modes and no `verify`.
set -u -o pipefail

MODE=${1:-}
case $MODE in
  pre-commit | pre-push | ci) ;;
  *)
    if [[ -n $MODE ]]; then
      printf "runner: unknown mode '%s'\n" "$MODE" >&2
    fi
    printf 'usage: %s <pre-commit|pre-push|ci>\n' "$0" >&2
    exit 2
    ;;
esac

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
export PROJECT_ROOT
export RUNNER_MODE=$MODE

# shellcheck source=logging.sh
source "$SCRIPT_DIR/logging.sh"
# shellcheck source=engine.sh
source "$SCRIPT_DIR/engine.sh"

# Steps are registered per mode. The self-tests step guards the hooks,
# the runner and the agent parity test on pre-push and ci; pre-commit
# stays fast until its own steps land.
case $MODE in
  pre-push | ci)
    engine_add_step self-tests 'Shell self-tests' '' \
      "$SCRIPT_DIR/steps/self-tests.sh"
    engine_add_step rust-build 'Rust build' '' \
      "$SCRIPT_DIR/steps/rust-build.sh"
    engine_add_step rust-format 'Rust format' '' \
      "$SCRIPT_DIR/steps/rust-format.sh"
    engine_add_step rust-clippy 'Rust clippy' '' \
      "$SCRIPT_DIR/steps/rust-clippy.sh"
    engine_add_step rust-deny 'Rust deny' '' \
      "$SCRIPT_DIR/steps/rust-deny.sh"
    engine_add_step coverage 'Coverage' '' \
      "$SCRIPT_DIR/steps/coverage.sh"
    engine_add_step secrets 'Secret scan' '' \
      "$SCRIPT_DIR/steps/secrets.sh"
    engine_add_step sbom 'SBOM' '' \
      "$SCRIPT_DIR/steps/sbom.sh"
    engine_add_step vulnerability 'Vulnerability' '' \
      "$SCRIPT_DIR/steps/vulnerability.sh"
    ;;
esac
engine_run
exit $?
