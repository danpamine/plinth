#!/usr/bin/env bash
# Self-tests for the offline path of install-tools.sh. Fake archives carry
# the real asset names from tools.lock; no network or released binary is used.
set -u -o pipefail
LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || exit 1
script=$root/.devsecops/install-tools.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-install-tools.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

failures=0
total=0

check() {
  local name=$1 actual=$2 expected=$3
  total=$((total + 1))
  if [[ $actual == "$expected" ]]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: expected "%s", got "%s"\n' "$name" "$expected" "$actual"
    failures=$((failures + 1))
  fi
}

check_failure() {
  local name=$1 actual=$2
  total=$((total + 1))
  if [ "$actual" -ne 0 ]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: expected a non-zero exit, got 0\n' "$name"
    failures=$((failures + 1))
  fi
}

assert_contains() {
  local name=$1 haystack=$2 needle=$3
  total=$((total + 1))
  if [[ $haystack == *"$needle"* ]]; then
    printf '[ OK ] %s\n' "$name"
  else
    printf '[FAIL] %s: missing %s\n' "$name" "$needle"
    printf '%s\n' "$haystack" | sed 's/^/    /' >&2
    failures=$((failures + 1))
  fi
}

hash_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  else
    sha256sum "$1" | awk '{ print $1 }'
  fi
}

tools=(rumdl ast-grep gitleaks trivy cargo-deny cargo-llvm-cov cargo-cyclonedx
  golangci-lint cyclonedx-gomod go-licence-detector)
versions=(0.3.10 0.51.3 8.30.1 0.76.2 0.22.2 0.9.2 0.5.10 2.16.0 1.12.0 0.11.1)
platform=x86_64-unknown-linux-gnu

fixture=$tmp/fixture
archives=$tmp/archives
bin=$tmp/bin
mkdir -p "$fixture" "$archives" "$bin" || exit 1
printf 'a locked tool binary\n' > "$fixture/tool"
digest=$(hash_of "$fixture/tool")

# Asset names are the ones published for this platform by each tool.
assets=(
  "rumdl-v0.3.10-x86_64-unknown-linux-gnu.tar.gz"
  "app-x86_64-unknown-linux-gnu.zip"
  "gitleaks_8.30.1_linux_x64.tar.gz"
  "trivy_0.76.2_Linux-64bit.tar.gz"
  "cargo-deny-0.22.2-x86_64-unknown-linux-musl.tar.gz"
  "cargo-llvm-cov-x86_64-unknown-linux-gnu.tar.gz"
  "cargo-cyclonedx-x86_64-unknown-linux-gnu.tar.xz"
  "golangci-lint-2.16.0-linux-amd64.tar.gz"
  "cyclonedx-gomod_1.12.0_linux_amd64.tar.gz"
  "go-licence-detector"
)

make_archive() {
  local tool=$1 asset=$2 stage
  stage=$archives/stage-$tool
  mkdir -p "$stage" || exit 1
  cp "$fixture/tool" "$stage/$tool" || exit 1
  case $asset in
    "$tool")
      cp "$stage/$tool" "$archives/$asset" || exit 1
      ;;
    *.zip)
      (cd "$stage" && zip -q "$archives/$asset" "$tool") || exit 1
      ;;
    *.tar.xz)
      (cd "$stage" && tar -cJf "$archives/$asset" "$tool") || exit 1
      ;;
    *)
      (cd "$stage" && tar -czf "$archives/$asset" "$tool") || exit 1
      ;;
  esac
}

for i in "${!tools[@]}"; do
  make_archive "${tools[$i]}" "${assets[$i]}"
done

lock=$fixture/tools.lock
{
  printf 'version = 1\n'
  for i in "${!tools[@]}"; do
    printf '\n[tools.%s]\nversion = "%s"\n' "${tools[$i]}" "${versions[$i]}"
    printf 'source = "checksum-file"\n'
    printf '\n[tools.%s.archive]\n%s = "%s"\n' \
      "${tools[$i]}" "$platform" "$(hash_of "$archives/${assets[$i]}")"
    printf '\n[tools.%s.sha256]\n%s = "%s"\n' \
      "${tools[$i]}" "$platform" "$digest"
  done
  printf '\n[tools.govulncheck]\nversion = "1.11.0"\nbuild = "go-install"\n'
  printf 'module = "golang.org/x/vuln/cmd/govulncheck"\ngo = "1.27.5"\n'
  printf 'source = "module-build"\n'
  printf '\n[tools.govulncheck.sha256]\n%s = "%s"\n' "$platform" "$digest"
} > "$lock"

stubs=$tmp/stubs
mkdir -p "$stubs" || exit 1
cat > "$stubs/go" <<'EOF'
#!/usr/bin/env bash
if [[ $1 == env ]]; then
  printf '%s\n' "$STUB_MODCACHE"
  exit 0
fi
{
  printf 'args=%s\n' "$*"
  for name in GOBIN GOENV GOFLAGS GOEXPERIMENT GOFIPS140 GOAMD64 \
    GOTOOLCHAIN CGO_ENABLED GOOS GOARCH GOMODCACHE; do
    printf '%s=%s\n' "$name" "${!name-unset}"
  done
} > "$STUB_RECORD"
mkdir -p "$GOPATH/bin" || exit 1
printf '%s\n' "${STUB_CONTENT:-a locked tool binary}" \
  > "$GOPATH/bin/govulncheck"
EOF
chmod +x "$stubs/go" || exit 1
PATH=$stubs:$PATH
export STUB_MODCACHE=$tmp/modcache STUB_RECORD=$tmp/go-record

run_install() {
  local log=$1 archive_dir=${2:-$archives} lock_file=${3:-$lock} bin_dir=${4:-$bin}
  : > "$log"
  TOOLS_LOCK="$lock_file" TOOLS_BIN="$bin_dir" TOOLS_ARCHIVE_DIR="$archive_dir" \
    BOOTSTRAP_PLATFORM="$platform" GITHUB_PATH="$tmp/github-path" \
    PROJECT_ROOT="$fixture" bash "$script" > "$log" 2>&1
}

GOBIN=/elsewhere GOFLAGS=-tags=junk GOAMD64=v3 GOEXPERIMENT=junk \
  run_install "$tmp/good.log"
rc=$?
check 'install-tools succeeds with pinned archives' "$rc" 0
for i in "${!tools[@]}"; do
  tool=${tools[$i]}
  check "$tool is installed" \
    "$([[ -x $bin/$tool ]] && printf yes || printf no)" yes
  check "$tool keeps the locked hash" "$(hash_of "$bin/$tool")" "$digest"
  assert_contains "$tool is reported" "$(cat "$tmp/good.log")" \
    "$tool ${versions[$i]} installed"
done
assert_contains 'GITHUB_PATH receives the binary directory' \
  "$(cat "$tmp/github-path")" "$bin"

check 'govulncheck is built and installed' \
  "$([[ -x $bin/govulncheck ]] && printf yes || printf no)" yes
assert_contains 'govulncheck is reported' "$(cat "$tmp/good.log")" \
  'govulncheck 1.11.0 installed'
record=$(cat "$STUB_RECORD" 2>/dev/null)
for line in \
  'args=install -trimpath golang.org/x/vuln/cmd/govulncheck@v1.11.0' \
  'GOBIN=unset' 'GOENV=off' 'GOFLAGS=' 'GOEXPERIMENT=' 'GOFIPS140=off' \
  'GOAMD64=v1' 'GOTOOLCHAIN=go1.27.5' 'CGO_ENABLED=0' 'GOOS=linux' \
  'GOARCH=amd64' "GOMODCACHE=$STUB_MODCACHE"; do
  check "the build runs with $line" \
    "$(grep -Fxc -- "$line" <<<"$record")" 1
done

STUB_CONTENT=different run_install "$tmp/built.log" "$archives" "$lock" \
  "$tmp/built-bin"
rc=$?
check_failure 'a built binary that differs from the lock fails' "$rc"
assert_contains 'the built mismatch names the tool and platform' \
  "$(cat "$tmp/built.log")" "binary sha256 mismatch for govulncheck on $platform"
check 'a mismatching built binary is not installed' \
  "$([[ -e $tmp/built-bin/govulncheck ]] && printf yes || printf no)" no

bare=$tmp/bare
mkdir -p "$bare" || exit 1
for asset in "${assets[@]}"; do
  cp "$archives/$asset" "$bare/" || exit 1
done
printf 'tampered\n' > "$bare/go-licence-detector"
run_install "$tmp/bare.log" "$bare" "$lock" "$tmp/bare-bin"
rc=$?
check_failure 'a tampered bare binary fails installation' "$rc"
assert_contains 'the tampered bare binary is named' \
  "$(cat "$tmp/bare.log")" 'archive sha256 mismatch for go-licence-detector'

tampered=$tmp/tampered
mkdir -p "$tampered" || exit 1
for asset in "${assets[@]}"; do
  cp "$archives/$asset" "$tampered/" || exit 1
done
stage=$tmp/tampered-stage
mkdir -p "$stage" || exit 1
printf 'tampered\n' > "$stage/trivy"
(cd "$stage" && tar -czf "$tampered/trivy_0.76.2_Linux-64bit.tar.gz" trivy) ||
  exit 1
bad_bin=$tmp/bad-bin
run_install "$tmp/tampered.log" "$tampered" "$lock" "$bad_bin"
rc=$?
check_failure 'a tampered archive fails installation' "$rc"
assert_contains 'the tampered tool is named' \
  "$(cat "$tmp/tampered.log")" 'archive sha256 mismatch for trivy on'
assert_contains 'the tampered platform is named' \
  "$(cat "$tmp/tampered.log")" "on $platform"
check 'a tampered archive is not extracted' \
  "$([[ -e $bad_bin/trivy ]] && printf yes || printf no)" no

# An archive that cannot be extracted must still fail on its hash first.
garbled=$tmp/garbled
mkdir -p "$garbled" || exit 1
for asset in "${assets[@]}"; do
  cp "$archives/$asset" "$garbled/" || exit 1
done
printf 'not an archive\n' > "$garbled/trivy_0.76.2_Linux-64bit.tar.gz"
run_install "$tmp/garbled.log" "$garbled" "$lock" "$tmp/garbled-bin"
rc=$?
check_failure 'a garbled archive fails installation' "$rc"
assert_contains 'the archive hash is checked before extraction' \
  "$(cat "$tmp/garbled.log")" 'archive sha256 mismatch for trivy'

wrong_binary=$tmp/wrong-binary.lock
awk '
  /^\[tools\.gitleaks\.sha256\]$/ { inside = 1; print; next }
  /^\[/ { inside = 0 }
  inside && /^x86_64-unknown-linux-gnu = / {
    print "x86_64-unknown-linux-gnu = \"" sprintf("%064d", 0) "\""
    next
  }
  { print }
' "$lock" > "$wrong_binary"
run_install "$tmp/wrong-binary.log" "$archives" "$wrong_binary" \
  "$tmp/wrong-binary-bin"
rc=$?
check_failure 'a wrong binary hash fails installation' "$rc"
assert_contains 'the binary mismatch names the tool and platform' \
  "$(cat "$tmp/wrong-binary.log")" "binary sha256 mismatch for gitleaks on $platform"

no_archive=$tmp/no-archive.lock
awk '
  /^\[tools\.cargo-llvm-cov\.archive\]$/ { inside = 1; next }
  /^\[/ { inside = 0 }
  !inside { print }
' "$lock" > "$no_archive"
run_install "$tmp/no-archive.log" "$archives" "$no_archive" \
  "$tmp/no-archive-bin"
rc=$?
check_failure 'a missing archive hash fails installation' "$rc"
assert_contains 'the missing archive hash is reported' \
  "$(cat "$tmp/no-archive.log")" 'no archive sha256 for cargo-llvm-cov'

missing=$tmp/missing.lock
awk '
  /^\[tools\.cargo-deny\.sha256\]$/ { inside = 1; print; next }
  /^\[/ { inside = 0 }
  !inside { print }
' "$lock" > "$missing"
run_install "$tmp/missing.log" "$archives" "$missing" "$tmp/missing-bin"
rc=$?
check_failure 'a missing platform hash fails installation' "$rc"
assert_contains 'the missing hash is reported' \
  "$(cat "$tmp/missing.log")" 'no sha256 for cargo-deny'

run_install_env() {
  local log=$1
  shift
  : > "$log"
  mkdir -p "$tmp/tmpdir" || exit 1
  env -u TOOLS_BIN -u RUNNER_TEMP -u GITHUB_ACTIONS -u GITHUB_PATH \
    -u XDG_DATA_HOME TMPDIR="$tmp/tmpdir" "$@" \
    TOOLS_LOCK="$lock" TOOLS_ARCHIVE_DIR="$archives" \
    BOOTSTRAP_PLATFORM="$platform" PROJECT_ROOT="$fixture" \
    bash "$script" > "$log" 2>&1
}

xdg_home=$tmp/xdg-data
xdg_bin=$xdg_home/plinth/tools/bin
run_install_env "$tmp/xdg.log" XDG_DATA_HOME="$xdg_home" HOME="$tmp/home"
rc=$?
check 'install-tools uses XDG_DATA_HOME outside GitHub Actions' "$rc" 0
check 'rumdl is installed under XDG_DATA_HOME' \
  "$([[ -x $xdg_bin/rumdl ]] && printf yes || printf no)" yes
assert_contains 'install-tools prints the XDG_DATA_HOME directory' \
  "$(cat "$tmp/xdg.log")" "$xdg_bin"

default_home=$tmp/default-home
home_bin=$default_home/.local/share/plinth/tools/bin
run_install_env "$tmp/home.log" HOME="$default_home"
rc=$?
check 'install-tools falls back to HOME/.local/share' "$rc" 0
check 'rumdl is installed under HOME/.local/share' \
  "$([[ -x $home_bin/rumdl ]] && printf yes || printf no)" yes
assert_contains 'install-tools prints the HOME/.local/share directory' \
  "$(cat "$tmp/home.log")" "$home_bin"

runner_temp=$tmp/runner-temp
gha_bin=$runner_temp/plinth-tools/bin
gha_path=$tmp/gha-path
run_install_env "$tmp/gha.log" GITHUB_ACTIONS=true RUNNER_TEMP="$runner_temp" \
  GITHUB_PATH="$gha_path" HOME="$tmp/gha-home"
rc=$?
check 'install-tools keeps RUNNER_TEMP in GitHub Actions' "$rc" 0
check 'rumdl is installed under RUNNER_TEMP' \
  "$([[ -x $gha_bin/rumdl ]] && printf yes || printf no)" yes
assert_contains 'GITHUB_PATH receives RUNNER_TEMP directory' \
  "$(cat "$gha_path")" "$gha_bin"

printf '\n%d test(s), %d failure(s)\n' "$total" "$failures"
[ "$failures" -eq 0 ]
