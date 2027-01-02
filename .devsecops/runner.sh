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

# changed_paths: prints the changed paths of the mode, NUL-separated, and
# fails when they are unknown, so that every step runs.
#   pre-commit  the staged files
#   pre-push    the files changed since the merge base with origin/main,
#               the working tree and untracked files included
#   ci          the files between PIPELINE_BASE and HEAD; unknown when
#               PIPELINE_BASE is empty or unset
changed_paths() {
  local base
  case $MODE in
    pre-commit)
      git -C "$PROJECT_ROOT" diff --cached --name-only --no-renames -z
      ;;
    pre-push)
      git -C "$PROJECT_ROOT" rev-parse --verify --quiet origin/main \
        >/dev/null || return 1
      base=$(git -C "$PROJECT_ROOT" merge-base origin/main HEAD) || return 1
      git -C "$PROJECT_ROOT" diff --name-only --no-renames -z "$base" ||
        return 1
      git -C "$PROJECT_ROOT" ls-files --others --exclude-standard -z
      ;;
    ci)
      [[ -n ${PIPELINE_BASE:-} ]] || return 1
      git -C "$PROJECT_ROOT" diff --name-only --no-renames -z \
        "$PIPELINE_BASE" HEAD
      ;;
  esac
}

unset PIPELINE_CHANGED_FILE
RUNNER_CHANGED_TMP=$(mktemp "${TMPDIR:-/tmp}/plinth-changed.XXXXXX") || exit 2
trap 'rm -f "${RUNNER_CHANGED_TMP:-}"' EXIT
if changed_paths >"$RUNNER_CHANGED_TMP" 2>/dev/null; then
  engine_load_changed "$RUNNER_CHANGED_TMP"
fi
rm -f "$RUNNER_CHANGED_TMP"
unset RUNNER_CHANGED_TMP
trap - EXIT

# Every step names the modes that run it. A step runs in the earliest mode
# where it can run, and a later local mode does not repeat it: pre-commit
# holds the fast checks of the commit, pre-push holds the heavier checks of
# what leaves the machine. ci runs every step, because local hooks can be
# skipped or missing.
#
# register_step <modes> <id> <label> <deps> <script> [inputs]: inputs is a
# space-separated list of pathspecs the step reads; without it the step
# always runs. Every repository path a step reads has to be in its list,
# except the step script, runner, engine, logging helper and lib/, which
# always count as inputs. When the changed paths are known, a step whose
# inputs have no changed path is skipped; ci registers every step and skips
# unchanged ones on pull requests.
register_step() {
  local modes=$1
  shift
  case " $modes " in
    *" $MODE "*) engine_add_step "$@" ;;
  esac
}

# Steps with no inputs list read the history, the staged set or the whole
# tree (self-tests filters per file using `# inputs:`).
register_step 'pre-push ci' self-tests 'Shell self-tests' '' \
  "$SCRIPT_DIR/steps/self-tests.sh"
register_step 'pre-commit ci' go-build 'Go build' '' \
  "$SCRIPT_DIR/steps/go-build.sh" \
  '*.go go.mod go.sum internal/ cmd/'
register_step 'pre-commit ci' go-format 'Go format' '' \
  "$SCRIPT_DIR/steps/go-format.sh" \
  '*.go go.mod'
register_step 'ci' tools-lock 'Tools lock' '' \
  "$SCRIPT_DIR/steps/tools-lock.sh" \
  '.devsecops/tools.lock'
register_step 'pre-push ci' dependencies 'Dependencies' '' \
  "$SCRIPT_DIR/steps/dependencies.sh" \
  'go.mod docs/DEPENDENCIES.md .devsecops/tools.lock'
register_step 'pre-commit ci' markdown 'Markdown lint' '' \
  "$SCRIPT_DIR/steps/markdown.sh" \
  '*.md *.markdown *rumdl.toml *markdownlint* pyproject.toml .devsecops/tools.lock'
register_step 'pre-commit ci' astgrep 'ast-grep' '' \
  "$SCRIPT_DIR/steps/astgrep.sh"
register_step 'pre-commit ci' ast-rules-catalog 'AST rules catalog' '' \
  "$SCRIPT_DIR/steps/ast-rules-catalog.sh" \
  'config/ast-grep/rules/ docs/AST-RULES.md'
register_step 'pre-commit ci' go-vet 'Go vet' '' \
  "$SCRIPT_DIR/steps/go-vet.sh" \
  '*.go go.mod go.sum internal/ cmd/'
register_step 'pre-commit ci' go-lint 'Go lint' '' \
  "$SCRIPT_DIR/steps/go-lint.sh" \
  '*.go go.mod go.sum internal/ cmd/ .golangci.yml *.golangci.* *golangci.* .devsecops/tools.lock'
register_step 'pre-push ci' go-test 'Go test' '' \
  "$SCRIPT_DIR/steps/go-test.sh" \
  '*.go go.mod go.sum internal/ cmd/ config/architecture/'
register_step 'pre-push ci' go-architecture 'Go architecture' '' \
  "$SCRIPT_DIR/steps/go-architecture.sh" \
  '*.go go.mod go.sum internal/ cmd/ config/architecture/'
register_step 'pre-push ci' go-licenses 'Go licenses' '' \
  "$SCRIPT_DIR/steps/go-licenses.sh" \
  'go.mod go.sum config/go-licence-detector.json .devsecops/tools.lock'
register_step 'pre-push ci' go-coverage 'Go coverage' '' \
  "$SCRIPT_DIR/steps/go-coverage.sh" \
  '*.go go.mod go.sum internal/ cmd/ config/architecture/ *codecov* *coverignore *covignore *testcoverage*'
register_step 'pre-commit ci' secrets 'Secret scan' '' \
  "$SCRIPT_DIR/steps/secrets.sh"
register_step 'pre-push ci' sbom 'SBOM' '' \
  "$SCRIPT_DIR/steps/sbom.sh" \
  '*.go go.mod go.sum internal/ cmd/ .devsecops/tools.lock'
register_step 'pre-push ci' vulnerability 'Vulnerability' '' \
  "$SCRIPT_DIR/steps/vulnerability.sh" \
  '*.go go.mod go.sum internal/ cmd/ .devsecops/tools.lock'
register_step 'pre-push ci' guard 'Guard' '' \
  "$SCRIPT_DIR/steps/guard.sh"

engine_run
exit $?
