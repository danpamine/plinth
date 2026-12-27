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

if [[ -n ${TOOLS_BIN:-} ]]; then
  tools_bin=$TOOLS_BIN
elif [[ -n ${RUNNER_TEMP:-} ]]; then
  tools_bin=$RUNNER_TEMP/plinth-tools/bin
else
  tools_bin=${XDG_DATA_HOME:-$HOME/.local/share}/plinth/tools/bin
fi
if [[ -d $tools_bin ]]; then
  case $PATH in
    "$tools_bin":* | "$tools_bin") ;;
    *)
      PATH=$tools_bin:$PATH
      export PATH
      ;;
  esac
elif [[ ${GITHUB_ACTIONS:-} != true ]]; then
  printf 'runner: pinned tools not found in %s; run .devsecops/install-tools.sh\n' \
    "$tools_bin" >&2
fi

# shellcheck source=logging.sh
source "$SCRIPT_DIR/logging.sh"
# shellcheck source=engine.sh
source "$SCRIPT_DIR/engine.sh"

# Every step names the modes that run it. A step runs in the earliest mode
# where it can run, and a later local mode does not repeat it: pre-commit
# holds the fast checks of the commit, pre-push holds the heavier checks of
# what leaves the machine. ci runs every step, because local hooks can be
# skipped or missing.
register_step() {
  local modes=$1
  shift
  case " $modes " in
    *" $MODE "*) engine_add_step "$@" ;;
  esac
}

register_step 'pre-push ci' self-tests 'Shell self-tests' '' \
  "$SCRIPT_DIR/steps/self-tests.sh"
register_step 'pre-push ci' rust-build 'Rust build' '' \
  "$SCRIPT_DIR/steps/rust-build.sh"
register_step 'pre-push ci' go-build 'Go build' '' \
  "$SCRIPT_DIR/steps/go-build.sh"
register_step 'pre-commit ci' rust-format 'Rust format' '' \
  "$SCRIPT_DIR/steps/rust-format.sh"
register_step 'pre-commit ci' go-format 'Go format' '' \
  "$SCRIPT_DIR/steps/go-format.sh"
register_step 'ci' tools-lock 'Tools lock' '' \
  "$SCRIPT_DIR/steps/tools-lock.sh"
register_step 'pre-push ci' dependencies 'Dependencies' '' \
  "$SCRIPT_DIR/steps/dependencies.sh"
register_step 'pre-commit ci' markdown 'Markdown lint' '' \
  "$SCRIPT_DIR/steps/markdown.sh"
register_step 'pre-commit ci' astgrep 'ast-grep' '' \
  "$SCRIPT_DIR/steps/astgrep.sh"
register_step 'pre-commit ci' ast-rules-catalog 'AST rules catalog' '' \
  "$SCRIPT_DIR/steps/ast-rules-catalog.sh"
register_step 'pre-push ci' rust-clippy 'Rust clippy' '' \
  "$SCRIPT_DIR/steps/rust-clippy.sh"
register_step 'pre-push ci' go-vet 'Go vet' '' \
  "$SCRIPT_DIR/steps/go-vet.sh"
register_step 'pre-push ci' go-lint 'Go lint' '' \
  "$SCRIPT_DIR/steps/go-lint.sh"
register_step 'pre-push ci' go-test 'Go test' '' \
  "$SCRIPT_DIR/steps/go-test.sh"
register_step 'pre-push ci' rust-deny 'Rust deny' '' \
  "$SCRIPT_DIR/steps/rust-deny.sh"
register_step 'pre-push ci' go-licenses 'Go licenses' '' \
  "$SCRIPT_DIR/steps/go-licenses.sh"
register_step 'pre-push ci' go-coverage 'Go coverage' '' \
  "$SCRIPT_DIR/steps/go-coverage.sh"
register_step 'pre-commit ci' secrets 'Secret scan' '' \
  "$SCRIPT_DIR/steps/secrets.sh"
register_step 'ci' sbom 'SBOM' '' \
  "$SCRIPT_DIR/steps/sbom.sh"
register_step 'ci' vulnerability 'Vulnerability' '' \
  "$SCRIPT_DIR/steps/vulnerability.sh"
register_step 'pre-push ci' guard 'Guard' '' \
  "$SCRIPT_DIR/steps/guard.sh"

engine_run
exit $?
