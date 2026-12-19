#!/usr/bin/env bash
# Offline tests for install.sh. Runs everything inside temporary directories
# and never touches the caller's real $HOME or makes network requests.

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/clip-test-install.XXXXXXXX")
trap 'rm -rf -- "$TMP"' EXIT

PASS=0
FAIL=0

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  FAIL=$((FAIL + 1))
}

pass() {
  printf '  ok: %s\n' "$*"
  PASS=$((PASS + 1))
}

assert_eq() {
  local expected=$1 actual=$2 msg=$3
  if [[ $actual != "$expected" ]]; then
    fail "$msg (expected '$expected', got '$actual')"
    return 1
  fi
}

assert_contains() {
  local haystack=$1 needle=$2 msg=$3
  if [[ $haystack != *"$needle"* ]]; then
    fail "$msg (expected to contain '$needle')"
    return 1
  fi
}

# --- Build local release fixtures -------------------------------------------

FIXTURES="$TMP/fixtures"
mkdir -p -- "$FIXTURES/deno-stage"

# Fake yt-dlp binary (handles all asset names ytdlp_asset() may pick)
cat >"$FIXTURES/yt-dlp" <<'EOF'
#!/usr/bin/env bash
if [[ ${1:-} == --version ]]; then
  echo "2026.01.01"
  exit 0
fi
EOF
chmod +x "$FIXTURES/yt-dlp"
cp "$FIXTURES/yt-dlp" "$FIXTURES/yt-dlp_linux"
cp "$FIXTURES/yt-dlp" "$FIXTURES/yt-dlp_linux_aarch64"

(
  cd "$FIXTURES"
  sha256sum yt-dlp yt-dlp_linux yt-dlp_linux_aarch64 >SHA2-256SUMS
)

# Fake Deno zip (both x86_64 and aarch64)
cat >"$FIXTURES/deno-stage/deno" <<'EOF'
#!/usr/bin/env bash
if [[ ${1:-} == --version ]]; then
  echo "deno 2.5.0 (stable, release)"
  exit 0
fi
EOF
chmod +x "$FIXTURES/deno-stage/deno"

for triple in x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu; do
  zip_name="deno-$triple.zip"
  python3 - "$FIXTURES/deno-stage/deno" "$FIXTURES/$zip_name" <<'PY'
import sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(dst, "w") as zf:
    zf.write(src, "deno")
PY
  (
    cd "$FIXTURES"
    sha256sum "$zip_name" >"$zip_name.sha256sum"
  )
done

# Tampered fixtures for checksum-failure test
BAD_FIXTURES="$TMP/bad-fixtures"
cp -a "$FIXTURES" "$BAD_FIXTURES"
printf '# tampered\n' >>"$BAD_FIXTURES/yt-dlp"
printf '# tampered\n' >>"$BAD_FIXTURES/yt-dlp_linux"
printf '# tampered\n' >>"$BAD_FIXTURES/yt-dlp_linux_aarch64"

# Build an isolated system bin dir so host yt-dlp, deno, or clip binaries in
# /usr/local/bin or /usr/bin cannot leak into install.sh tests.
SYS_BIN="$TMP/sys-bin"
mkdir -p -- "$SYS_BIN"
for cmd in \
  awk bash chmod cmp cp curl dirname env ffmpeg ffprobe grep head install \
  mkdir mktemp mv od python3 readlink rm rmdir sed sha256sum sort tail \
  touch tr uname unzip; do
  if cmd_path=$(type -P "$cmd"); then
    ln -s -- "$cmd_path" "$SYS_BIN/$cmd"
  fi
done

# Helper: run install.sh in a clean sandboxed HOME with stubbed network calls.
# Usage: run_installer SANDBOX_DIR FIXTURE_DIR [install.sh args...]
run_installer() {
  local sb=$1 fx=$2
  shift 2
  (
    export HOME="$sb/home"
    export XDG_DATA_HOME="$HOME/.local/share"
    export XDG_CONFIG_HOME="$HOME/.config"
    # Isolated PATH: only explicit system tools (never host yt-dlp/deno/clip)
    export PATH="${SB_PATH:-$SYS_BIN}"
    if [[ ${SB_UNSET_SHELL:-0} == 1 ]]; then
      unset SHELL
    else
      export SHELL="${SB_SHELL:-/bin/bash}"
    fi
    # shellcheck source-path=SCRIPTDIR source=../install.sh
    source "$ROOT/install.sh"
    # shellcheck disable=SC2317 # invoked by install.sh main()
    latest_tag() {
      case $1 in
        yt-dlp/yt-dlp) echo "2026.01.01" ;;
        denoland/deno) echo "v2.5.0" ;;
        *) return 1 ;;
      esac
    }
    # shellcheck disable=SC2317 # invoked by install.sh main()
    fetch() {
      local name=${1##*/}
      cp -- "$fx/$name" "$2"
    }
    main "$@"
  )
}

new_sandbox() {
  local sb
  sb=$(mktemp -d "$TMP/sb.XXXXXXXX")
  mkdir -p -- "$sb/home"
  printf 'export EXISTING=1\n' >"$sb/home/.bashrc"
  printf '%s\n' "$sb"
}

# --- Test cases -------------------------------------------------------------

test_dry_run() {
  local sb out
  sb=$(new_sandbox)
  out=$(run_installer "$sb" "$FIXTURES" --dry-run)
  assert_contains "$out" "Dry run" "dry-run banner"
  [[ ! -e $sb/home/.local/bin/clip ]] || { fail "dry-run created clip"; return 1; }
  [[ ! -e $sb/home/.local/share/clip/manifest ]] || { fail "dry-run created manifest"; return 1; }
  [[ ! -e $sb/home/.local/share/man/man1/clip.1 ]] || { fail "dry-run created man page"; return 1; }
  assert_eq "export EXISTING=1" "$(cat "$sb/home/.bashrc")" "dry-run left .bashrc untouched"
  pass "dry-run creates nothing"
}

test_install_rerun_uninstall() {
  local sb out rc_before m1 m2
  sb=$(new_sandbox)
  rc_before=$(cat "$sb/home/.bashrc")

  out=$(run_installer "$sb" "$FIXTURES")
  for f in "$sb/home/.local/bin/clip" "$sb/home/.local/bin/yt-dlp" "$sb/home/.local/bin/deno"; do
    [[ -x $f ]] || { fail "missing executable $f"; return 1; }
  done
  [[ -f $sb/home/.local/share/man/man1/clip.1 ]] || { fail "missing man page"; return 1; }
  assert_eq "4" "$(wc -l <"$sb/home/.local/share/clip/manifest")" "manifest entry count"
  assert_eq "$rc_before" "$(cat "$sb/home/.bashrc")" ".bashrc untouched without --modify-path"
  assert_contains "$out" "is not in your PATH" "PATH advice printed"

  if command -v man >/dev/null 2>&1; then
    local resolved
    resolved=$(PATH="$sb/home/.local/bin:/usr/bin:/bin" MANPATH="" man -w clip 2>/dev/null || true)
    assert_eq "$sb/home/.local/share/man/man1/clip.1" "$resolved" "man clip resolves automatically"
  fi

  # Idempotent rerun leaves mtime unchanged
  m1=$(stat -c '%Y' "$sb/home/.local/bin/clip")
  out=$(run_installer "$sb" "$FIXTURES")
  m2=$(stat -c '%Y' "$sb/home/.local/bin/clip")
  assert_eq "$m1" "$m2" "rerun kept clip mtime"
  assert_contains "$out" "already up to date" "rerun reported up to date"

  # --modify-path twice adds only one block
  run_installer "$sb" "$FIXTURES" --modify-path >/dev/null
  run_installer "$sb" "$FIXTURES" --modify-path >/dev/null
  assert_eq "1" "$(grep -cF '# >>> clip installer >>>' "$sb/home/.bashrc")" "single PATH block"

  # Uninstall removes everything and restores .bashrc
  run_installer "$sb" "$FIXTURES" --uninstall >/dev/null
  for f in \
    "$sb/home/.local/bin/clip" \
    "$sb/home/.local/bin/yt-dlp" \
    "$sb/home/.local/bin/deno" \
    "$sb/home/.local/share/man/man1/clip.1" \
    "$sb/home/.local/share/clip/manifest"; do
    [[ ! -e $f ]] || { fail "uninstall left $f behind"; return 1; }
  done
  [[ ! -d $sb/home/.local/share/man/man1 ]] || { fail "uninstall left empty man1 dir"; return 1; }
  assert_eq "$rc_before" "$(cat "$sb/home/.bashrc")" "uninstall restored .bashrc"

  # Second uninstall is a no-op
  out=$(run_installer "$sb" "$FIXTURES" --uninstall)
  assert_contains "$out" "Nothing to uninstall" "second uninstall is no-op"
  pass "install, rerun, --modify-path, man lookup, and uninstall"
}

test_fish_uninstall() {
  local sb fish_file
  sb=$(new_sandbox)
  fish_file="$sb/home/.config/fish/conf.d/clip-installer.fish"
  SB_SHELL=/usr/bin/fish run_installer "$sb" "$FIXTURES" --modify-path >/dev/null
  [[ -s $fish_file ]] || { fail "fish config not created"; return 1; }
  SB_SHELL=/usr/bin/fish run_installer "$sb" "$FIXTURES" --uninstall >/dev/null
  [[ ! -e $fish_file ]] || { fail "uninstall left empty fish config behind"; return 1; }
  pass "fish --modify-path and clean --uninstall"
}

test_symlink_bashrc_and_broken_markers() {
  local sb real_rc
  sb=$(new_sandbox)
  real_rc="$sb/home/real_bashrc"
  printf 'export SYM=1\n' >"$real_rc"
  ln -sf "$real_rc" "$sb/home/.bashrc"

  run_installer "$sb" "$FIXTURES" --modify-path >/dev/null
  run_installer "$sb" "$FIXTURES" --uninstall >/dev/null
  [[ -L $sb/home/.bashrc ]] || { fail ".bashrc symlink was broken"; return 1; }
  assert_eq "export SYM=1" "$(cat "$real_rc")" "symlink target restored"

  # Corrupted block (end marker removed manually): uninstall must not eat lines
  run_installer "$sb" "$FIXTURES" --modify-path >/dev/null
  sed -i '/# <<< clip installer <<</d' "$real_rc"
  printf 'export KEEP_ME=1\n' >>"$real_rc"
  local out
  out=$(run_installer "$sb" "$FIXTURES" --uninstall)
  assert_contains "$out" "no end marker" "warned on missing end marker"
  grep -qxF 'export KEEP_ME=1' "$real_rc" || { fail "uninstall ate lines after broken marker"; return 1; }
  pass "symlinked .bashrc preserved and corrupted markers handled safely"
}

test_tampered_checksum() {
  local sb
  sb=$(new_sandbox)
  if run_installer "$sb" "$BAD_FIXTURES" >/dev/null 2>&1; then
    fail "tampered yt-dlp should have failed"
    return 1
  fi
  [[ ! -e $sb/home/.local/bin/yt-dlp ]] || { fail "tampered yt-dlp was installed"; return 1; }
  pass "tampered SHA-256 rejected"
}

test_foreign_binary_untouched() {
  local sb out
  sb=$(new_sandbox)
  mkdir -p -- "$sb/home/.local/bin"
  printf '#!/usr/bin/env bash\necho foreign\n' >"$sb/home/.local/bin/clip"
  chmod +x "$sb/home/.local/bin/clip"

  out=$(run_installer "$sb" "$FIXTURES")
  assert_contains "$out" "leaving it alone" "warned on foreign clip"
  assert_eq "foreign" "$("$sb/home/.local/bin/clip")" "foreign clip kept on install"

  run_installer "$sb" "$FIXTURES" --uninstall >/dev/null
  assert_eq "foreign" "$("$sb/home/.local/bin/clip")" "foreign clip kept on uninstall"
  pass "foreign binary preserved through install and uninstall"
}

test_reuses_existing_recent_ytdlp() {
  local sb ext_bin out
  sb=$(new_sandbox)
  ext_bin="$sb/ext-bin"
  mkdir -p -- "$ext_bin"
  cp "$FIXTURES/yt-dlp" "$ext_bin/yt-dlp"

  out=$(SB_PATH="$ext_bin:$SYS_BIN" run_installer "$sb" "$FIXTURES")
  assert_contains "$out" "using the one you already have" "reused recent yt-dlp"
  [[ ! -e $sb/home/.local/bin/yt-dlp ]] || { fail "installed duplicate yt-dlp"; return 1; }
  pass "reuses recent yt-dlp already in PATH"
}

test_unset_shell_and_piped_stdin() {
  local sb out
  sb=$(new_sandbox)
  SB_UNSET_SHELL=1 run_installer "$sb" "$FIXTURES" --dry-run >/dev/null

  if out=$(cd /tmp && HOME="$sb/home" PATH="$SYS_BIN" bash <"$ROOT/install.sh" 2>&1); then
    fail "piped install.sh from /tmp should have failed"
    return 1
  fi
  assert_contains "$out" "Clone the repo" "clone hint on piped stdin"
  pass "unset SHELL safe and piped install.sh fails with clone hint"
}

printf 'Running install.sh tests...\n'
test_dry_run
test_install_rerun_uninstall
test_fish_uninstall
test_symlink_bashrc_and_broken_markers
test_tampered_checksum
test_foreign_binary_untouched
test_reuses_existing_recent_ytdlp
test_unset_shell_and_piped_stdin

printf '\ninstall.sh tests: %d passed, %d failed\n' "$PASS" "$FAIL"
((FAIL == 0))
