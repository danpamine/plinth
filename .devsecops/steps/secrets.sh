#!/usr/bin/env bash
# Pipeline step: scan for secrets. Findings are redacted; a missing scanner
# is a failure, never a silent pass. Scanner configuration files and inline
# allow comments are rejected. In pre-commit only the staged content is
# scanned (the index version, not the working tree); pre-push scans the
# working tree; ci scans the working tree and the commits from the scan base
# to HEAD.
set -u -o pipefail
root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
if ! command -v gitleaks >/dev/null 2>&1; then
  printf 'secrets: gitleaks is not installed\n' >&2
  exit 1
fi
cd "$root" || exit 1
# shellcheck source=../lib/staged.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/staged.sh"
staged_skip_unless 'files' '.*'

scan() {
  local configs allows allow_marker
  if ! configs=$(
    find . -path './.git' -prune -o \
      \( -name '.gitleaks*' -o -name 'gitleaks.toml' -o -name 'gitleaksignore' \) \
      -print
  ); then
    printf 'secrets: failed to scan for scanner configuration files\n' >&2
    exit 1
  fi
  if [[ -n $configs ]]; then
    printf '%s\n' "$configs" | LC_ALL=C sort >&2
    printf 'secrets: scanner configuration files are not allowed\n' >&2
    exit 1
  fi
  allow_marker='gitleaks'':allow'
  allows=$(
    find . -path './.git' -prune -o -type f \
      -exec grep -HalF "$allow_marker" {} +
  )
  if [[ -n $allows ]]; then
    printf '%s\n' "$allows" | LC_ALL=C sort >&2
    printf 'secrets: %s is not allowed\n' "$allow_marker" >&2
    exit 1
  fi
  unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
  gitleaks dir --no-banner --redact --ignore-gitleaks-allow \
    --report-format json --report-path - .
}

scan_base() {
  local base=${GUARD_BASE:-${PIPELINE_BASE:-}}
  if [[ -z $base ]]; then
    if [[ -n ${GITHUB_BASE_REF:-} ]] &&
      git rev-parse --verify --quiet "origin/$GITHUB_BASE_REF" >/dev/null; then
      base="origin/$GITHUB_BASE_REF"
    elif git rev-parse --verify --quiet origin/main >/dev/null; then
      base=origin/main
    elif git rev-parse --verify --quiet '@{upstream}' >/dev/null; then
      base='@{upstream}'
    else
      printf 'secrets: cannot determine the scan base; set GUARD_BASE\n' >&2
      exit 1
    fi
  fi
  git rev-parse --verify "$base^{commit}" 2>/dev/null || {
    printf 'secrets: invalid scan base: %s\n' "$base" >&2
    exit 1
  }
}

scan_history() {
  local base_commit
  base_commit=$(scan_base) || exit 1
  unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
  gitleaks git --no-banner --redact --ignore-gitleaks-allow \
    --report-format json --report-path - \
    --log-opts="$base_commit..HEAD" .
}

if [[ ${RUNNER_MODE:-} == pre-commit ]]; then
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-secrets.XXXXXX") || exit 1
  trap 'rm -rf "$tmp"' EXIT
  if ! staged_export "$tmp"; then
    printf 'secrets: cannot export the staged files\n' >&2
    exit 1
  fi
  cd "$tmp" || exit 1
  scan
  exit $?
fi

if [[ ${RUNNER_MODE:-} == ci ]]; then
  scan || exit $?
  scan_history
  exit $?
fi

scan
