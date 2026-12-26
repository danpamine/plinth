#!/usr/bin/env bash
# Verify tool binaries against tools.lock before the pipeline uses them.
# With no arguments every locked tool is verified from TOOLS_BIN or PATH.
# --tool and --binary verify one tool, which keeps the fixture tests small.
set -u -o pipefail

fail() {
  printf 'tools-lock: %s\n' "$1" >&2
  exit 1
}

root=${PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}
lock=${TOOLS_LOCK:-$root/.devsecops/tools.lock}
platform=${BOOTSTRAP_PLATFORM:-}
tool=
binary=

while (($#)); do
  case $1 in
    --lock | --platform | --tool | --binary)
      [[ $# -ge 2 ]] || fail "$1 needs a value"
      case $1 in
        --lock) lock=$2 ;;
        --platform) platform=$2 ;;
        --tool) tool=$2 ;;
        --binary) binary=$2 ;;
      esac
      shift 2
      ;;
    *) fail "unknown argument '$1'" ;;
  esac
done

detect_platform() {
  local os arch
  case $(uname -s) in
    Linux) os=unknown-linux-gnu ;;
    Darwin) os=apple-darwin ;;
    *) fail 'unsupported operating system' ;;
  esac
  case $(uname -m) in
    x86_64 | amd64) arch=x86_64 ;;
    arm64 | aarch64) arch=aarch64 ;;
    *) fail 'unsupported CPU architecture' ;;
  esac
  printf '%s-%s\n' "$arch" "$os"
}

lock_value() {
  awk -v section="[tools.$2]" -v key="$3" '
    $0 == section { inside = 1; next }
    /^\[/ { inside = 0 }
    inside && $1 == key {
      value = $3
      gsub(/"/, "", value)
      print value
      exit
    }
  ' "$1"
}

lock_tools() {
  awk '/^\[tools\./ {
    name = $0
    sub(/^\[tools\./, "", name)
    sub(/\]$/, "", name)
    if (name !~ /\.(sha256|archive)$/) print name
  }' "$1"
}

hash_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{ print $1 }'
  else
    fail 'no sha256 tool is available'
  fi
}

reported_version() {
  local name=$1 path=$2
  case $name in
    rumdl | gitleaks | golangci-lint | cyclonedx-gomod) "$path" version ;;
    ast-grep | trivy | cargo-deny) "$path" --version ;;
    cargo-llvm-cov) "$path" llvm-cov --version ;;
    cargo-cyclonedx) "$path" cyclonedx --version ;;
    govulncheck | go-licence-detector)
      go version -m "$path" | awk '$1 == "mod" { print $3 }'
      ;;
    *) return 1 ;;
  esac
}

verify_tool() {
  local name=$1 path=$2 version expected actual reported
  version=$(lock_value "$lock" "$name" version)
  [[ -n $version ]] || fail "tools.lock has no version for $name"
  expected=$(lock_value "$lock" "$name.sha256" "$platform")
  [[ -n $expected ]] || fail "no sha256 for $name on $platform"
  if [[ -z $path ]]; then
    path=$(command -v "$name" 2>/dev/null) ||
      fail "$name is not installed; install it from tools.lock"
  fi
  [[ -f $path ]] || fail "tool binary not found: $path"
  actual=$(hash_file "$path")
  [[ $actual == "$expected" ]] ||
    fail "sha256 mismatch for $name on $platform (expected $expected, got $actual)"
  reported=$(reported_version "$name" "$path" 2>/dev/null) ||
    fail "cannot read the version of $name"
  grep -Eq "(^|[^0-9.])v?${version//./\\.}([^0-9.]|\$)" <<<"$reported" ||
    fail "version mismatch for $name: tools.lock says $version"
  printf 'tools-lock: %s %s verified for %s\n' "$name" "$version" "$platform"
}

if [[ -n $tool && -z $binary && $tool == rumdl && -n ${RUMDL:-} ]]; then
  binary=$RUMDL
fi

[[ -f $lock ]] || fail "missing tools.lock: $lock"
[[ -z $platform ]] && platform=$(detect_platform)

if [[ -n $tool ]]; then
  verify_tool "$tool" "$binary"
else
  [[ -z $binary ]] || fail '--binary needs --tool'
  names=$(lock_tools "$lock")
  [[ -n $names ]] || fail 'tools.lock has no tools'
  while IFS= read -r name; do
    [[ -n $name ]] || continue
    path=
    if [[ -n ${TOOLS_BIN:-} && -f $TOOLS_BIN/$name ]]; then
      path=$TOOLS_BIN/$name
    fi
    verify_tool "$name" "$path"
  done <<<"$names"
fi
