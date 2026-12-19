#!/usr/bin/env bash
# install.sh: install clip, yt-dlp and Deno into ~/.local/bin, and the clip man
# page into ~/.local/share/man/man1.
#
# Without asking, this script never:
#   - edits a shell config file (.bashrc, .zshrc, ...); that takes --modify-path
#   - uses sudo; missing system packages are installed only if you answer yes
#     at the prompt or pass --install-deps (Debian/Ubuntu/Mint, via apt)
#   - overwrites a file it did not install; that takes --force
#
# Everything it installs is recorded in ~/.local/share/clip/manifest, and
# ./install.sh --uninstall removes exactly that and nothing else.
#
# yt-dlp and Deno are official release binaries from GitHub, checked against
# the SHA-256 sums published in the same release.

set -euo pipefail

readonly YTDLP_REPO="yt-dlp/yt-dlp"
readonly YTDLP_MIN_VERSION="2025.11.12" # first release with JS runtime (EJS) support for YouTube
readonly DENO_REPO="denoland/deno"
readonly MARK_BEGIN="# >>> clip installer >>>"
readonly MARK_END="# <<< clip installer <<<"
readonly OWNED_NAMES="clip yt-dlp deno clip-installer.fish clip.1" # the only files --uninstall may delete

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-.}")" && pwd)
BIN_DIR="$HOME/.local/bin"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/clip"
MANIFEST="$DATA_DIR/manifest"
MAN_DIR="" # set in main, after --bin-dir is known
WORK_DIR=""

DRY_RUN=0
MODIFY_PATH=0
FORCE=0
UNINSTALL=0
SKIP_YTDLP=0
SKIP_DENO=0
INSTALL_DEPS=0
missing_deps=()

done_items=()
unchanged_items=()
warnings=()
next_steps=()

usage() {
  cat <<EOF
Usage: ./install.sh [options]

Installs clip, yt-dlp and Deno into $BIN_DIR without touching your configuration.
Missing system packages (curl, ca-certificates, ffmpeg, ...) are offered for install through apt.

Options:
  -n, --dry-run       show everything that would be done, change nothing
      --install-deps  install missing system packages with 'sudo apt install'
                      without asking (otherwise it asks, or just tells you)
      --modify-path   add $BIN_DIR to PATH in your shell's config file
                      (a marked block that --uninstall removes)
      --bin-dir DIR   install into DIR instead of $BIN_DIR
      --skip-yt-dlp   do not install yt-dlp
      --skip-deno     do not install Deno
  -f, --force         reinstall and replace files even if they already exist,
                      including ones this script did not install
      --uninstall     remove everything this script installed
  -h, --help          show this help
EOF
}

# --- Output -------------------------------------------------------------------

if [[ -t 1 ]]; then
  c_bold=$'\e[1m' c_yellow=$'\e[33m' c_red=$'\e[31m' c_reset=$'\e[0m'
else
  c_bold="" c_yellow="" c_red="" c_reset=""
fi

info() { printf '%s\n' "$*"; }
step() { printf '%s==>%s %s\n' "$c_bold" "$c_reset" "$*"; }
die() {
  printf '%serror:%s %s\n' "$c_red" "$c_reset" "$*" >&2
  exit 1
}

# run CMD...: run a command, or only print it with --dry-run.
run() {
  if ((DRY_RUN)); then
    printf '    [dry-run]'
    printf ' %q' "$@"
    printf '\n'
    return 0
  fi
  "$@"
}

# --- Helpers ------------------------------------------------------------------

has() { command -v "$1" >/dev/null 2>&1; }

# version_ge A B: true if version A >= version B
version_ge() {
  [[ -n $1 ]] || return 1
  [[ $(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1) == "$2" ]]
}

# tool_version CMD: first line of its version output, or nothing
tool_version() {
  case ${1##*/} in
    deno) "$1" --version 2>/dev/null | awk 'NR == 1 { print $2 }' || true ;;
    *) "$1" --version 2>/dev/null | head -n1 || true ;;
  esac
}

curl_https() {
  curl --proto '=https' --proto-redir '=https' --tlsv1.2 \
    --fail --silent --show-error --location --retry 3 --connect-timeout 15 "$@"
}

# fetch URL DEST: download over HTTPS only
fetch() {
  curl_https --output "$2" "$1"
}

# latest_tag OWNER/REPO: print the tag of the repo's latest GitHub release
latest_tag() {
  local url tag
  has curl || return 1
  url=$(curl_https --head --output /dev/null --write-out '%{url_effective}' \
    "https://github.com/$1/releases/latest") || return 1
  tag=${url##*/tag/}
  [[ $tag != "$url" && $tag =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  printf '%s\n' "$tag"
}

# verify_sha256 FILE EXPECTED
verify_sha256() {
  local actual
  actual=$(sha256sum -- "$1" | awk '{ print $1 }')
  [[ ${actual,,} == "${2,,}" ]]
}

manifest_add() {
  ((DRY_RUN)) && return 0
  mkdir -p -- "$DATA_DIR"
  touch -- "$MANIFEST"
  grep -qxF -- "$1" "$MANIFEST" || printf '%s\n' "$1" >>"$MANIFEST"
}

in_manifest() {
  [[ -f $MANIFEST ]] && grep -qxF -- "file $1" "$MANIFEST"
}

# install_file SRC NAME: copy SRC to $BIN_DIR/NAME (mode 755) and record it
install_file() {
  run install -m 0755 -- "$1" "$BIN_DIR/$2"
  manifest_add "file $BIN_DIR/$2"
}

# --- Checks -------------------------------------------------------------------

preflight() {
  [[ $(uname -s) == Linux ]] || die "this installer only supports Linux"
  ((EUID != 0)) || die "do not run this as root or with sudo: it installs everything in your user account (it calls sudo itself only for system packages)"
  [[ $BIN_DIR == /* ]] || die "--bin-dir must be an absolute path"
  has sha256sum || die "sha256sum not found. $(package_hint coreutils)"
}

package_hint() {
  if has apt-get; then
    printf 'Install with: sudo apt install %s' "$*"
  else
    printf "Install with your distro's package manager: %s" "$*"
  fi
}

# find_missing_deps: fill missing_deps with the system packages still needed
find_missing_deps() {
  missing_deps=()
  has curl || missing_deps+=(curl)
  [[ -r /etc/ssl/certs/ca-certificates.crt ]] || missing_deps+=(ca-certificates)
  { has ffmpeg && has ffprobe; } || missing_deps+=(ffmpeg)
  if ((!SKIP_DENO)) && { ! has deno || ((FORCE)); } && ! has unzip && ! has python3; then
    missing_deps+=(unzip)
  fi
  return 0
}

# ensure_system_deps: offer to install missing packages through apt
ensure_system_deps() {
  local answer=n installed
  find_missing_deps
  ((${#missing_deps[@]})) || return 0

  if has apt-get; then
    if ((INSTALL_DEPS)); then
      answer=y
    elif ((!DRY_RUN)) && [[ -t 0 && -t 1 ]]; then
      step "Missing system packages: ${missing_deps[*]}"
      read -r -p "Install them now with 'sudo apt install ${missing_deps[*]}'? [y/N] " answer || answer=n
    fi
  fi

  if [[ $answer == [yY]* ]]; then
    has sudo || die "sudo not found. As root, $(package_hint "${missing_deps[@]}" | sed 's/^I/i/'), then run ./install.sh again"
    installed=${missing_deps[*]}
    run sudo apt-get install -y -- "${missing_deps[@]}"
    if ((!DRY_RUN)); then
      find_missing_deps
      ((${#missing_deps[@]} == 0)) || die "still missing after apt: ${missing_deps[*]}"
    fi
    done_items+=("system packages installed with apt: $installed")
    return 0
  fi

  if ! has curl && ((!DRY_RUN)); then
    die "curl is required to download yt-dlp and Deno. $(package_hint curl), or run ./install.sh --install-deps"
  fi
  next_steps+=("Missing system packages: ${missing_deps[*]}. $(package_hint "${missing_deps[@]}"), or run ./install.sh --install-deps")
}

# --- Components ---------------------------------------------------------------

install_clip() {
  local src="$SCRIPT_DIR/bin/clip" target="$BIN_DIR/clip"
  [[ -f $src ]] || die "bin/clip not found next to install.sh. Clone the repo and run ./install.sh from that folder."

  if [[ -e $target ]] && ! in_manifest "$target" && ((!FORCE)); then
    warnings+=("$target already exists and was not installed by this script: leaving it alone (use --force to replace it)")
    return
  fi
  if [[ -e $target ]] && cmp -s -- "$src" "$target" && ((!FORCE)); then
    unchanged_items+=("clip is already up to date at $target")
    return
  fi
  install_file "$src" clip
  done_items+=("clip → $target")

  local found
  found=$(command -v clip || true)
  if [[ -n $found && $found != "$target" ]]; then
    warnings+=("Another clip at $found comes first in your PATH: check your PATH order")
  fi
}

# man_dir: where the man page goes. man-db maps each <prefix>/bin in PATH to
# <prefix>/share/man, so `man clip` works without touching MANPATH.
man_dir() {
  if [[ $BIN_DIR == */bin ]]; then
    printf '%s/share/man/man1' "${BIN_DIR%/bin}"
  else
    printf '%s/man/man1' "${XDG_DATA_HOME:-$HOME/.local/share}"
  fi
}

install_man() {
  local src="$SCRIPT_DIR/man/clip.1" target="$MAN_DIR/clip.1"
  if [[ -e $target ]] && ! in_manifest "$target" && ((!FORCE)); then
    warnings+=("$target already exists and was not installed by this script: leaving it alone (use --force to replace it)")
    return
  fi
  if [[ -e $target ]] && cmp -s -- "$src" "$target" && ((!FORCE)); then
    unchanged_items+=("man page is already up to date at $target")
    return
  fi
  [[ -d $MAN_DIR ]] || run mkdir -p -- "$MAN_DIR"
  run install -m 0644 -- "$src" "$target"
  manifest_add "file $target"
  done_items+=("man page → $target (read it with: man clip)")
}

ytdlp_asset() {
  # The zipimport build is the one yt-dlp recommends on Linux; it needs Python 3.10+.
  if has python3 && python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2>/dev/null; then
    echo yt-dlp
    return
  fi
  case $(uname -m) in
    x86_64) echo yt-dlp_linux ;;
    aarch64 | arm64) echo yt-dlp_linux_aarch64 ;;
    *) return 1 ;;
  esac
}

install_ytdlp() {
  local target="$BIN_DIR/yt-dlp" found ver asset tag base expected
  if ((SKIP_YTDLP)); then
    unchanged_items+=("yt-dlp: skipped (--skip-yt-dlp)")
    return
  fi

  if [[ -e $target ]] && ((!FORCE)); then
    ver=$(tool_version "$target")
    if ! in_manifest "$target"; then
      unchanged_items+=("yt-dlp: $target (${ver:-unknown version}) exists and was not installed by this script; leaving it alone")
    else
      unchanged_items+=("yt-dlp ${ver:-} already installed; update it with: yt-dlp -U")
    fi
    if ! version_ge "$ver" "$YTDLP_MIN_VERSION"; then
      warnings+=("The yt-dlp at $target is older than $YTDLP_MIN_VERSION and may fail on YouTube: update it with '$target -U'")
    fi
    return
  fi

  found=$(command -v yt-dlp || true)
  if [[ -n $found && $found != "$target" ]] && ((!FORCE)); then
    ver=$(tool_version "$found")
    if version_ge "$ver" "$YTDLP_MIN_VERSION"; then
      unchanged_items+=("yt-dlp: using the one you already have at $found ($ver)")
      return
    fi
    warnings+=("The yt-dlp at $found (${ver:-unknown version}) is old; installing a new one at $target. For it to be used, $BIN_DIR must come first in your PATH")
  fi

  asset=$(ytdlp_asset) || die "no yt-dlp binary for this architecture ($(uname -m)) and no Python 3.10 or newer"
  if ! tag=$(latest_tag "$YTDLP_REPO"); then
    ((DRY_RUN)) || die "could not determine the latest yt-dlp version (is there internet access?)"
    tag="(latest)"
  fi
  base="https://github.com/$YTDLP_REPO/releases/download/$tag"
  info "    yt-dlp $tag ($asset)"

  if ((DRY_RUN)); then
    run fetch "$base/$asset" "$WORK_DIR/$asset"
    run fetch "$base/SHA2-256SUMS" "$WORK_DIR/yt-dlp.SHA2-256SUMS"
    info "    [dry-run] verify the SHA-256 of $asset against SHA2-256SUMS"
  else
    fetch "$base/$asset" "$WORK_DIR/$asset" || die "download of $asset failed"
    fetch "$base/SHA2-256SUMS" "$WORK_DIR/yt-dlp.SHA2-256SUMS" || die "download of SHA2-256SUMS failed"
    expected=$(awk -v f="$asset" '{ n = $2; sub(/^\*/, "", n) } n == f { print $1; exit }' "$WORK_DIR/yt-dlp.SHA2-256SUMS")
    [[ $expected =~ ^[0-9A-Fa-f]{64}$ ]] || die "checksum for $asset not found in SHA2-256SUMS"
    verify_sha256 "$WORK_DIR/$asset" "$expected" ||
      die "SHA-256 of $asset does not match the published one: installing nothing"
  fi
  install_file "$WORK_DIR/$asset" yt-dlp
  done_items+=("yt-dlp $tag → $target (verified with SHA-256)")
}

deno_target() {
  case $(uname -m) in
    x86_64) echo x86_64-unknown-linux-gnu ;;
    aarch64 | arm64) echo aarch64-unknown-linux-gnu ;;
    *) return 1 ;;
  esac
}

# unzip_file ZIP DIR: use unzip, or Python's zipfile module if unzip is missing
unzip_file() {
  if has unzip; then
    unzip -q -o -- "$1" -d "$2"
  elif has python3; then
    python3 -m zipfile -e "$1" "$2"
  else
    die "unzip is needed to install Deno. $(package_hint unzip)"
  fi
}

install_deno() {
  local target="$BIN_DIR/deno" found ver triple asset tag base expected
  if ((SKIP_DENO)); then
    unchanged_items+=("Deno: skipped (--skip-deno)")
    return
  fi

  if [[ -e $target ]] && ((!FORCE)); then
    ver=$(tool_version "$target")
    if in_manifest "$target"; then
      unchanged_items+=("Deno ${ver:-} already installed; update it with: deno upgrade")
    else
      unchanged_items+=("Deno: $target (${ver:-unknown version}) exists and was not installed by this script; leaving it alone")
    fi
    return
  fi

  found=$(command -v deno || true)
  if [[ -n $found && $found != "$target" ]] && ((!FORCE)); then
    ver=$(tool_version "$found")
    unchanged_items+=("Deno: using the one you already have at $found (${ver:-unknown version}); if yt-dlp says it is too old: deno upgrade")
    return
  fi

  triple=$(deno_target) || die "no Deno binary for this architecture ($(uname -m))"
  asset="deno-$triple.zip"
  if ! tag=$(latest_tag "$DENO_REPO"); then
    ((DRY_RUN)) || die "could not determine the latest Deno version (is there internet access?)"
    tag="(latest)"
  fi
  base="https://github.com/$DENO_REPO/releases/download/$tag"
  info "    Deno $tag ($asset)"

  if ((DRY_RUN)); then
    run fetch "$base/$asset" "$WORK_DIR/$asset"
    run fetch "$base/$asset.sha256sum" "$WORK_DIR/$asset.sha256sum"
    info "    [dry-run] verify the SHA-256 and unzip"
  else
    fetch "$base/$asset" "$WORK_DIR/$asset" || die "download of $asset failed"
    fetch "$base/$asset.sha256sum" "$WORK_DIR/$asset.sha256sum" || die "download of $asset.sha256sum failed"
    expected=$(grep -oiE '(^|[^0-9a-f])[0-9a-f]{64}([^0-9a-f]|$)' "$WORK_DIR/$asset.sha256sum" | grep -oiE '[0-9a-f]{64}' | head -n1 || true)
    [[ -n $expected ]] || die "checksum not found in $asset.sha256sum"
    verify_sha256 "$WORK_DIR/$asset" "$expected" ||
      die "SHA-256 of $asset does not match the published one: installing nothing"
    mkdir -p -- "$WORK_DIR/deno"
    unzip_file "$WORK_DIR/$asset" "$WORK_DIR/deno"
    [[ -f $WORK_DIR/deno/deno ]] || die "the Deno zip does not contain the expected executable"
  fi
  install_file "$WORK_DIR/deno/deno" deno
  done_items+=("Deno $tag → $target (verified with SHA-256)")
}

# --- PATH ---------------------------------------------------------------------

bin_dir_in_path() {
  case ":$PATH:" in *":$BIN_DIR:"*) return 0 ;; esac
  return 1
}

# How $BIN_DIR is written inside a shell file: $HOME/... when possible
bin_dir_expr() {
  if [[ $BIN_DIR == "$HOME"/* ]]; then
    # shellcheck disable=SC2016 # a literal $HOME is the point
    printf '$HOME/%s' "${BIN_DIR#"$HOME"/}"
  else
    printf '%s' "$BIN_DIR"
  fi
}

shell_name() {
  local sh=${SHELL:-}
  printf '%s' "${sh##*/}"
}

shell_rc() {
  case $(shell_name) in
    bash) printf '%s' "$HOME/.bashrc" ;;
    zsh) printf '%s' "${ZDOTDIR:-$HOME}/.zshrc" ;;
    fish) printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d/clip-installer.fish" ;;
    *) return 1 ;;
  esac
}

path_block() {
  local dir
  dir=$(bin_dir_expr)
  if [[ $(shell_name) == fish ]]; then
    printf '%s\n' "$MARK_BEGIN" \
      "# Added by clip's install.sh --modify-path. Undo with: ./install.sh --uninstall" \
      "if not contains -- \"$dir\" \$PATH" \
      "    set -gx PATH \"$dir\" \$PATH" \
      "end" \
      "$MARK_END"
  else
    printf '%s\n' "$MARK_BEGIN" \
      "# Added by clip's install.sh --modify-path. Undo with: ./install.sh --uninstall" \
      "case \":\$PATH:\" in *\":$dir:\"*) ;; *) export PATH=\"$dir:\$PATH\" ;; esac" \
      "$MARK_END"
  fi
}

modify_path() {
  local rc
  if bin_dir_in_path; then
    unchanged_items+=("PATH: $BIN_DIR is already in your PATH, no file needs editing")
    return
  fi
  if ! rc=$(shell_rc); then
    warnings+=("Do not know how to edit the config of '$(shell_name)': add $BIN_DIR to your PATH by hand")
    return
  fi
  [[ $BIN_DIR =~ ^[A-Za-z0-9._/@+-]+$ ]] ||
    die "--modify-path does not accept paths with spaces or unusual characters: $BIN_DIR"

  if [[ -f $rc ]] && grep -qxF -- "$MARK_BEGIN" "$rc"; then
    unchanged_items+=("PATH: the clip block is already in $rc")
    return
  fi

  step "Appending this block to the end of $rc:"
  path_block | sed 's/^/    /'
  if ((!DRY_RUN)); then
    mkdir -p -- "$(dirname -- "$rc")"
    # Keep the file ending in a newline before appending, without adding blank lines.
    if [[ -s $rc && $(tail -c 1 -- "$rc" | od -An -c | tr -d ' ') != '\n' ]]; then
      printf '\n' >>"$rc"
    fi
    path_block >>"$rc"
  fi
  manifest_add "rc $rc"
  done_items+=("PATH: block added to $rc")
  next_steps+=("Open a new terminal so the PATH change takes effect")
}

path_advice() {
  local dir rc
  dir=$(bin_dir_expr)
  next_steps+=("$BIN_DIR is not in your PATH, so you cannot type 'clip' yet. Pick one:")
  if [[ $BIN_DIR == "$HOME/.local/bin" && -f $HOME/.profile ]] && grep -q '\.local/bin' "$HOME/.profile"; then
    next_steps+=("  - Log out and back in: your ~/.profile already adds ~/.local/bin when the folder exists")
  fi
  if [[ $(shell_name) == fish ]]; then
    next_steps+=("  - In fish, run: fish_add_path $BIN_DIR")
  elif rc=$(shell_rc); then
    next_steps+=("  - Add this line to the end of $rc:  export PATH=\"$dir:\$PATH\"")
  fi
  next_steps+=("  - Or let the installer do it: ./install.sh --modify-path")
}

# --- Uninstall ----------------------------------------------------------------

# has_block FILE: true if FILE has the begin marker followed later by the end
# marker. Without both, removing could eat everything after the begin marker.
has_block() {
  [[ -f $1 ]] && awk -v b="$MARK_BEGIN" -v e="$MARK_END" '
    $0 == b { open = 1 }
    open && $0 == e { found = 1 }
    END { exit !found }
  ' "$1"
}

# remove_block FILE: delete the marked block, keeping symlinks and permissions
remove_block() {
  local real tmpf
  real=$(readlink -f -- "$1")
  if ((DRY_RUN)); then
    info "    [dry-run] remove the clip block from $1"
    return
  fi
  tmpf=$(mktemp -- "$real.clip-XXXXXX")
  if ! awk -v b="$MARK_BEGIN" -v e="$MARK_END" '
      $0 == b { skip = 1; next }
      skip && $0 == e { skip = 0; next }
      !skip
    ' "$real" >"$tmpf" ||
    ! chmod --reference="$real" -- "$tmpf" ||
    ! mv -f -- "$tmpf" "$real"; then
    rm -f -- "$tmpf"
    die "could not remove the clip block from $1 (file left unchanged)"
  fi
}

uninstall() {
  local line kind target
  if [[ ! -f $MANIFEST ]]; then
    info "Nothing to uninstall: $MANIFEST does not exist"
    return
  fi
  step "Uninstalling what $MANIFEST recorded"
  while IFS= read -r line || [[ -n $line ]]; do
    kind=${line%% *}
    target=${line#* }
    [[ $target == /* ]] || continue
    case $kind in
      file)
        # Only ever delete files with the names this script installs.
        [[ " $OWNED_NAMES " == *" ${target##*/} "* ]] || {
          warnings+=("Ignored an odd manifest entry: $line")
          continue
        }
        if [[ -e $target || -L $target ]]; then
          run rm -f -- "$target"
          done_items+=("removed $target")
          # Drop man1 and man too if the man page was all they held.
          if [[ ${target##*/} == clip.1 ]]; then
            run rmdir --ignore-fail-on-non-empty -- "${target%/*}" "${target%/*/*}"
          fi
        fi
        ;;
      rc)
        if has_block "$target"; then
          remove_block "$target"
          done_items+=("removed the PATH block from $target")
          # The fish file holds nothing but the block: delete it once empty.
          if [[ ${target##*/} == clip-installer.fish && ! -s $target ]]; then
            run rm -f -- "$target"
          fi
        elif [[ -f $target ]] && grep -qxF -- "$MARK_BEGIN" "$target"; then
          warnings+=("$target has the clip start marker but no end marker: left it alone, remove the block by hand")
        fi
        ;;
    esac
  done <"$MANIFEST"
  run rm -f -- "$MANIFEST"
  run rmdir --ignore-fail-on-non-empty -- "$DATA_DIR"
  next_steps+=("Optionally, also delete the yt-dlp cache: rm -rf ~/.cache/yt-dlp")
}

# --- Summary ------------------------------------------------------------------

print_list() {
  local title=$1
  shift
  (($#)) || return 0
  printf '\n%s%s%s\n' "$c_bold" "$title" "$c_reset"
  local item
  for item in "$@"; do
    case $item in
      "  "*) printf '  %s\n' "$item" ;;
      *) printf '  - %s\n' "$item" ;;
    esac
  done
}

summary() {
  local prefix=""
  ((DRY_RUN)) && prefix="(dry-run, nothing was done) "
  print_list "${prefix}Done:" "${done_items[@]}"
  print_list "Unchanged:" "${unchanged_items[@]}"
  if ((${#warnings[@]})); then
    printf '\n%sWarnings:%s\n' "$c_yellow" "$c_reset"
    printf '  - %s\n' "${warnings[@]}"
  fi
  print_list "Still to do:" "${next_steps[@]}"
  printf '\n'
}

# --- Main ---------------------------------------------------------------------

parse_args() {
  while (($#)); do
    case $1 in
      -n | --dry-run) DRY_RUN=1 ;;
      --install-deps) INSTALL_DEPS=1 ;;
      --modify-path) MODIFY_PATH=1 ;;
      --bin-dir)
        (($# >= 2)) || die "missing value for --bin-dir"
        BIN_DIR=${2%/}
        shift
        ;;
      --bin-dir=*) BIN_DIR=${1#*=} BIN_DIR=${BIN_DIR%/} ;;
      --skip-yt-dlp) SKIP_YTDLP=1 ;;
      --skip-deno) SKIP_DENO=1 ;;
      -f | --force) FORCE=1 ;;
      --uninstall) UNINSTALL=1 ;;
      -h | --help) usage; exit 0 ;;
      *) die "unknown option: $1 (see ./install.sh --help)" ;;
    esac
    shift
  done
}

main() {
  parse_args "$@"
  preflight
  ((DRY_RUN)) && info "Dry run (--dry-run): no files will be changed."

  if ((UNINSTALL)); then
    uninstall
    summary
    return
  fi

  [[ -f $SCRIPT_DIR/bin/clip && -f $SCRIPT_DIR/man/clip.1 ]] ||
    die "bin/clip or man/clip.1 not found next to install.sh. Clone the repo and run ./install.sh from that folder."
  step "Installing into $BIN_DIR"
  ensure_system_deps
  WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/clip-install.XXXXXXXX")
  trap 'rm -rf -- "$WORK_DIR"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  [[ -d $BIN_DIR ]] || run mkdir -p -- "$BIN_DIR"

  MAN_DIR=$(man_dir)
  install_clip
  install_man
  install_ytdlp
  install_deno

  if ((MODIFY_PATH)); then
    modify_path
  elif ! bin_dir_in_path; then
    path_advice
  fi
  summary
}

# Run main only when executed, not when sourced (lets tests replace fetch/latest_tag).
if [[ -z ${BASH_SOURCE[0]:-} || ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
