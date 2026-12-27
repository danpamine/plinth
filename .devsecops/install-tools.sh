#!/usr/bin/env bash
# Install every tool pinned in tools.lock into one directory.
# GITHUB_PATH receives that directory when running in GitHub Actions.
# TOOLS_ARCHIVE_DIR can supply already downloaded archives for offline tests.
set -u -o pipefail

fail() {
  printf 'install-tools: %s\n' "$1" >&2
  exit 1
}

root=${PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
lock=${TOOLS_LOCK:-$root/.devsecops/tools.lock}
if [[ -n ${TOOLS_BIN:-} ]]; then
  bin_dir=$TOOLS_BIN
elif [[ -n ${RUNNER_TEMP:-} ]]; then
  bin_dir=$RUNNER_TEMP/plinth-tools/bin
else
  bin_dir=${XDG_DATA_HOME:-$HOME/.local/share}/plinth/tools/bin
fi
archive_dir=${TOOLS_ARCHIVE_DIR:-}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-install-tools.XXXXXX") ||
  fail 'cannot create a temporary directory'
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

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

repo_for() {
  case $1 in
    rumdl) printf 'rvben/rumdl' ;;
    ast-grep) printf 'ast-grep/ast-grep' ;;
    gitleaks) printf 'gitleaks/gitleaks' ;;
    trivy) printf 'aquasecurity/trivy' ;;
    cargo-deny) printf 'EmbarkStudios/cargo-deny' ;;
    cargo-llvm-cov) printf 'taiki-e/cargo-llvm-cov' ;;
    cargo-cyclonedx) printf 'CycloneDX/cyclonedx-rust-cargo' ;;
    golangci-lint) printf 'golangci/golangci-lint' ;;
    cyclonedx-gomod) printf 'CycloneDX/cyclonedx-gomod' ;;
    go-licence-detector) printf 'elastic/go-licence-detector' ;;
    *) fail "unknown tool '$1'" ;;
  esac
}

tag_for() {
  case $1 in
    rumdl | gitleaks | trivy | cargo-llvm-cov | golangci-lint | \
      cyclonedx-gomod | go-licence-detector) printf 'v%s' "$2" ;;
    ast-grep | cargo-deny) printf '%s' "$2" ;;
    cargo-cyclonedx) printf 'cargo-cyclonedx-%s' "$2" ;;
    *) fail "unknown tool '$1'" ;;
  esac
}

asset_for() {
  local tool=$1 version=$2 platform=$3 name
  case $tool in
    rumdl)
      printf 'rumdl-v%s-%s.tar.gz' "$version" "$platform"
      ;;
    ast-grep)
      printf 'app-%s.zip' "$platform"
      ;;
    gitleaks)
      case $platform in
        x86_64-unknown-linux-gnu) name=linux_x64 ;;
        aarch64-unknown-linux-gnu) name=linux_arm64 ;;
        x86_64-apple-darwin) name=darwin_x64 ;;
        aarch64-apple-darwin) name=darwin_arm64 ;;
        *) fail "no gitleaks asset for $platform" ;;
      esac
      printf 'gitleaks_%s_%s.tar.gz' "$version" "$name"
      ;;
    trivy)
      case $platform in
        x86_64-unknown-linux-gnu) name=Linux-64bit ;;
        aarch64-unknown-linux-gnu) name=Linux-ARM64 ;;
        x86_64-apple-darwin) name=macOS-64bit ;;
        aarch64-apple-darwin) name=macOS-ARM64 ;;
        *) fail "no trivy asset for $platform" ;;
      esac
      printf 'trivy_%s_%s.tar.gz' "$version" "$name"
      ;;
    cargo-deny)
      case $platform in
        x86_64-unknown-linux-gnu) name=x86_64-unknown-linux-musl ;;
        aarch64-unknown-linux-gnu) name=aarch64-unknown-linux-musl ;;
        aarch64-apple-darwin) name=aarch64-apple-darwin ;;
        *) fail "no cargo-deny asset for $platform" ;;
      esac
      printf 'cargo-deny-%s-%s.tar.gz' "$version" "$name"
      ;;
    cargo-llvm-cov)
      printf 'cargo-llvm-cov-%s.tar.gz' "$platform"
      ;;
    cargo-cyclonedx)
      printf 'cargo-cyclonedx-%s.tar.xz' "$platform"
      ;;
    golangci-lint)
      printf 'golangci-lint-%s-linux-amd64.tar.gz' "$version"
      ;;
    cyclonedx-gomod)
      printf 'cyclonedx-gomod_%s_linux_amd64.tar.gz' "$version"
      ;;
    go-licence-detector)
      printf 'go-licence-detector'
      ;;
    *)
      fail "unknown tool '$tool'"
      ;;
  esac
}

extract_binary() {
  local tool=$1 archive=$2 dir=$3 binary
  mkdir -p "$dir" || fail "cannot create $dir"
  case $archive in
    */"$tool")
      printf '%s\n' "$archive"
      return
      ;;
    *.zip) unzip -oq "$archive" -d "$dir" || fail "cannot unzip $archive" ;;
    *.tar.gz) tar -xzf "$archive" -C "$dir" || fail "cannot untar $archive" ;;
    *.tar.xz) tar -xJf "$archive" -C "$dir" || fail "cannot untar $archive" ;;
    *) fail "unsupported archive '$archive'" ;;
  esac
  binary=$(find "$dir" -type f -name "$tool" -print | head -n 1)
  [[ -n $binary ]] || fail "no $tool binary in $archive"
  printf '%s\n' "$binary"
}

# Every variable that changes the compiler or linker output is reset, so the
# hash of the built binary does not depend on the machine.
build_binary() {
  local tool=$1 version=$2 dir=$3 module go_version modcache
  module=$(lock_value "$lock" "$tool" module)
  go_version=$(lock_value "$lock" "$tool" go)
  [[ -n $module && -n $go_version ]] ||
    fail "tools.lock has no module or go version for $tool"
  command -v go >/dev/null 2>&1 || fail "go is needed to build $tool"
  modcache=$(go env GOMODCACHE) || fail 'cannot read GOMODCACHE'
  env -u GOBIN GOENV=off GOFLAGS= GOEXPERIMENT= GOFIPS140=off \
    GOAMD64=v1 GOTOOLCHAIN="go$go_version" CGO_ENABLED=0 \
    GOOS=linux GOARCH=amd64 GOPATH="$dir" GOMODCACHE="$modcache" \
    go install -trimpath "$module@v$version" >&2 ||
    fail "go install failed for $tool $version"
  [[ -f $dir/bin/$tool ]] || fail "go install produced no $tool binary"
  printf '%s\n' "$dir/bin/$tool"
}

download_binary() {
  local tool=$1 version=$2 asset archive expected actual url
  expected=$(lock_value "$lock" "$tool.archive" "$platform")
  [[ -n $expected ]] || fail "no archive sha256 for $tool on $platform"

  asset=$(asset_for "$tool" "$version" "$platform")
  archive=$tmp/$asset
  if [[ -n $archive_dir && -f $archive_dir/$asset ]]; then
    cp "$archive_dir/$asset" "$archive" || fail "cannot copy $asset"
  else
    url="https://github.com/$(repo_for "$tool")/releases/download"
    url="$url/$(tag_for "$tool" "$version")/$asset"
    curl -fsSL "$url" -o "$archive" || fail "download failed: $url"
  fi

  actual=$(hash_file "$archive")
  [[ $actual == "$expected" ]] ||
    fail "archive sha256 mismatch for $tool on $platform (expected $expected, got $actual)"

  extract_binary "$tool" "$archive" "$tmp/extract-$tool"
}

[[ -f $lock ]] || fail "missing tools.lock: $lock"
platform=${BOOTSTRAP_PLATFORM:-}
[[ -n $platform ]] || platform=$(detect_platform)
mkdir -p "$bin_dir" || fail "cannot create $bin_dir"

names=$(lock_tools "$lock")
[[ -n $names ]] || fail 'tools.lock has no tools'
while IFS= read -r name; do
  [[ -n $name ]] || continue
  version=$(lock_value "$lock" "$name" version)
  [[ -n $version ]] || fail "tools.lock has no version for $name"
  expected=$(lock_value "$lock" "$name.sha256" "$platform")
  [[ -n $expected ]] || fail "no sha256 for $name on $platform"
  if [[ $(lock_value "$lock" "$name" build) == go-install ]]; then
    binary=$(build_binary "$name" "$version" "$tmp/build-$name") || exit 1
  else
    binary=$(download_binary "$name" "$version") || exit 1
  fi
  actual=$(hash_file "$binary")
  [[ $actual == "$expected" ]] ||
    fail "binary sha256 mismatch for $name on $platform (expected $expected, got $actual)"
  install -m 755 "$binary" "$bin_dir/$name" ||
    fail "cannot install $name into $bin_dir"
  printf 'install-tools: %s %s installed\n' "$name" "$version"
done <<<"$names"

if [[ -n ${GITHUB_PATH:-} ]]; then
  printf '%s\n' "$bin_dir" >> "$GITHUB_PATH" ||
    fail "cannot add $bin_dir to GITHUB_PATH"
fi
printf 'install-tools: binaries in %s\n' "$bin_dir"
