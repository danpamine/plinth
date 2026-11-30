#!/usr/bin/env bash
# Verify a tool binary against tools.lock before the pipeline uses it.
# With no arguments this runs as the ci tools-lock step for rumdl.
set -u -o pipefail

fail() {
  printf 'tools-lock: %s\n' "$1" >&2
  exit 1
}

root=${PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}
lock=${TOOLS_LOCK:-$root/.devsecops/tools.lock}
platform=${BOOTSTRAP_PLATFORM:-}
tool=rumdl
binary=${RUMDL:-}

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

hash_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{ print $1 }'
  else
    fail 'no sha256 tool is available'
  fi
}

[[ -f $lock ]] || fail "missing tools.lock: $lock"
[[ -z $platform ]] && platform=$(detect_platform)
version=$(lock_value "$lock" "$tool" version)
[[ -n $version ]] || fail "tools.lock has no version for $tool"
expected=$(lock_value "$lock" "$tool.sha256" "$platform")
[[ -n $expected ]] || fail "no sha256 for $tool on $platform"

if [[ -z $binary ]]; then
  binary=$(command -v "$tool" 2>/dev/null) ||
    fail "$tool is not installed; set RUMDL to its path or install it"
fi
[[ -f $binary ]] || fail "tool binary not found: $binary"

actual=$(hash_file "$binary")
[[ $actual == "$expected" ]] ||
  fail "sha256 mismatch for $tool on $platform (expected $expected, got $actual)"

printf 'tools-lock: %s %s verified for %s\n' "$tool" "$version" "$platform"
