#!/usr/bin/env bash
# install.sh: install clip, yt-dlp and Deno into ~/.local/bin.
#
# Without asking, this script never:
#   - edits a shell config file (.bashrc, .zshrc, ...); that takes --modify-path
#   - uses sudo or installs system packages; it only tells you what is missing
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
readonly OWNED_NAMES="clip yt-dlp deno clip-installer.fish" # the only files --uninstall may delete

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-.}")" && pwd)
BIN_DIR="$HOME/.local/bin"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/clip"
MANIFEST="$DATA_DIR/manifest"
WORK_DIR=""

DRY_RUN=0
MODIFY_PATH=0
FORCE=0
UNINSTALL=0
SKIP_YTDLP=0
SKIP_DENO=0

done_items=()
unchanged_items=()
warnings=()
next_steps=()

usage() {
  cat <<EOF
Uso: ./install.sh [opciones]

Instala clip, yt-dlp y Deno en $BIN_DIR sin tocar tu configuración.

Opciones:
  -n, --dry-run       mostrar todo lo que haría, sin cambiar nada
      --modify-path   agregar $BIN_DIR al PATH en el archivo de tu shell
                      (un bloque marcado que --uninstall saca)
      --bin-dir DIR   instalar en DIR en vez de $BIN_DIR
      --skip-yt-dlp   no instalar yt-dlp
      --skip-deno     no instalar Deno
  -f, --force         reinstalar y reemplazar archivos aunque ya existan,
                      incluso si no los instaló este script
      --uninstall     sacar todo lo que instaló este script
  -h, --help          mostrar esta ayuda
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
  [[ $(uname -s) == Linux ]] || die "este instalador es solo para Linux"
  ((EUID != 0)) || die "no lo corras como root ni con sudo: instala todo en tu usuario"
  [[ $BIN_DIR == /* ]] || die "--bin-dir tiene que ser una ruta absoluta"
  local missing=()
  has curl || missing+=(curl)
  has sha256sum || missing+=(coreutils)
  ((${#missing[@]} == 0)) || die "faltan programas para poder instalar: ${missing[*]}. $(package_hint "${missing[@]}")"
}

package_hint() {
  if has apt-get; then
    printf 'Instalalos con: sudo apt install %s' "$*"
  else
    printf 'Instalalos con el gestor de paquetes de tu distro: %s' "$*"
  fi
}

check_runtime_deps() {
  local missing=()
  has ffmpeg && has ffprobe || missing+=(ffmpeg)
  if ((!SKIP_DENO)) && ! has deno && ! has unzip && ! has python3; then
    missing+=(unzip)
  fi
  if ((${#missing[@]})); then
    next_steps+=("Faltan programas del sistema: ${missing[*]}. $(package_hint "${missing[@]}")")
  fi
}

# --- Components ---------------------------------------------------------------

install_clip() {
  local src="$SCRIPT_DIR/bin/clip" target="$BIN_DIR/clip"
  [[ -f $src ]] || die "no encuentro bin/clip al lado de install.sh. Cloná el repo y corré ./install.sh desde esa carpeta."

  if [[ -e $target ]] && ! in_manifest "$target" && ((!FORCE)); then
    warnings+=("Ya existe $target y no lo instaló este script: no lo toco (usá --force para reemplazarlo)")
    return
  fi
  if [[ -e $target ]] && cmp -s -- "$src" "$target" && ((!FORCE)); then
    unchanged_items+=("clip ya está al día en $target")
    return
  fi
  install_file "$src" clip
  done_items+=("clip → $target")

  local found
  found=$(command -v clip || true)
  if [[ -n $found && $found != "$target" ]]; then
    warnings+=("Hay otro clip en $found que se usa antes que el nuevo: revisá el orden de tu PATH")
  fi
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
    unchanged_items+=("yt-dlp: salteado (--skip-yt-dlp)")
    return
  fi

  if [[ -e $target ]] && ((!FORCE)); then
    ver=$(tool_version "$target")
    if ! in_manifest "$target"; then
      unchanged_items+=("yt-dlp: ya hay uno en $target (${ver:-versión desconocida}) que no instaló este script; no lo toco")
    else
      unchanged_items+=("yt-dlp ${ver:-} ya instalado; se actualiza con: yt-dlp -U")
    fi
    if ! version_ge "$ver" "$YTDLP_MIN_VERSION"; then
      warnings+=("El yt-dlp de $target es anterior a $YTDLP_MIN_VERSION y puede fallar con YouTube: actualizalo con '$target -U'")
    fi
    return
  fi

  found=$(command -v yt-dlp || true)
  if [[ -n $found && $found != "$target" ]] && ((!FORCE)); then
    ver=$(tool_version "$found")
    if version_ge "$ver" "$YTDLP_MIN_VERSION"; then
      unchanged_items+=("yt-dlp: uso el que ya tenés en $found ($ver)")
      return
    fi
    warnings+=("El yt-dlp de $found (${ver:-versión desconocida}) es viejo; instalo uno nuevo en $target. Para que se use ese, $BIN_DIR tiene que ir antes en el PATH")
  fi

  asset=$(ytdlp_asset) || die "no hay binario de yt-dlp para esta arquitectura ($(uname -m)) y no hay Python 3.10 o más nuevo"
  if ! tag=$(latest_tag "$YTDLP_REPO"); then
    ((DRY_RUN)) || die "no pude averiguar la última versión de yt-dlp (¿hay internet?)"
    tag="(última)"
  fi
  base="https://github.com/$YTDLP_REPO/releases/download/$tag"
  info "    yt-dlp $tag ($asset)"

  if ((DRY_RUN)); then
    run fetch "$base/$asset" "$WORK_DIR/$asset"
    run fetch "$base/SHA2-256SUMS" "$WORK_DIR/yt-dlp.SHA2-256SUMS"
    info "    [dry-run] verificar el SHA-256 de $asset contra SHA2-256SUMS"
  else
    fetch "$base/$asset" "$WORK_DIR/$asset" || die "falló la descarga de $asset"
    fetch "$base/SHA2-256SUMS" "$WORK_DIR/yt-dlp.SHA2-256SUMS" || die "falló la descarga de SHA2-256SUMS"
    expected=$(awk -v f="$asset" '{ n = $2; sub(/^\*/, "", n) } n == f { print $1; exit }' "$WORK_DIR/yt-dlp.SHA2-256SUMS")
    [[ $expected =~ ^[0-9A-Fa-f]{64}$ ]] || die "no encontré el checksum de $asset en SHA2-256SUMS"
    verify_sha256 "$WORK_DIR/$asset" "$expected" ||
      die "el SHA-256 de $asset no coincide con el publicado: no instalo nada"
  fi
  install_file "$WORK_DIR/$asset" yt-dlp
  done_items+=("yt-dlp $tag → $target (verificado con SHA-256)")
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
    die "hace falta unzip para instalar Deno. $(package_hint unzip)"
  fi
}

install_deno() {
  local target="$BIN_DIR/deno" found ver triple asset tag base expected
  if ((SKIP_DENO)); then
    unchanged_items+=("Deno: salteado (--skip-deno)")
    return
  fi

  if [[ -e $target ]] && ((!FORCE)); then
    ver=$(tool_version "$target")
    if in_manifest "$target"; then
      unchanged_items+=("Deno ${ver:-} ya instalado; se actualiza con: deno upgrade")
    else
      unchanged_items+=("Deno: ya hay uno en $target (${ver:-versión desconocida}) que no instaló este script; no lo toco")
    fi
    return
  fi

  found=$(command -v deno || true)
  if [[ -n $found && $found != "$target" ]] && ((!FORCE)); then
    ver=$(tool_version "$found")
    unchanged_items+=("Deno: uso el que ya tenés en $found (${ver:-versión desconocida}); si yt-dlp avisa que es viejo: deno upgrade")
    return
  fi

  triple=$(deno_target) || die "no hay binario de Deno para esta arquitectura ($(uname -m))"
  asset="deno-$triple.zip"
  if ! tag=$(latest_tag "$DENO_REPO"); then
    ((DRY_RUN)) || die "no pude averiguar la última versión de Deno (¿hay internet?)"
    tag="(última)"
  fi
  base="https://github.com/$DENO_REPO/releases/download/$tag"
  info "    Deno $tag ($asset)"

  if ((DRY_RUN)); then
    run fetch "$base/$asset" "$WORK_DIR/$asset"
    run fetch "$base/$asset.sha256sum" "$WORK_DIR/$asset.sha256sum"
    info "    [dry-run] verificar el SHA-256 y descomprimir"
  else
    fetch "$base/$asset" "$WORK_DIR/$asset" || die "falló la descarga de $asset"
    fetch "$base/$asset.sha256sum" "$WORK_DIR/$asset.sha256sum" || die "falló la descarga de $asset.sha256sum"
    expected=$(grep -oiE '(^|[^0-9a-f])[0-9a-f]{64}([^0-9a-f]|$)' "$WORK_DIR/$asset.sha256sum" | grep -oiE '[0-9a-f]{64}' | head -n1 || true)
    [[ -n $expected ]] || die "no encontré el checksum en $asset.sha256sum"
    verify_sha256 "$WORK_DIR/$asset" "$expected" ||
      die "el SHA-256 de $asset no coincide con el publicado: no instalo nada"
    mkdir -p -- "$WORK_DIR/deno"
    unzip_file "$WORK_DIR/$asset" "$WORK_DIR/deno"
    [[ -f $WORK_DIR/deno/deno ]] || die "el zip de Deno no trae el ejecutable esperado"
  fi
  install_file "$WORK_DIR/deno/deno" deno
  done_items+=("Deno $tag → $target (verificado con SHA-256)")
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

shell_name() { printf '%s' "${SHELL##*/}"; }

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
    unchanged_items+=("PATH: $BIN_DIR ya está en tu PATH, no hace falta tocar ningún archivo")
    return
  fi
  if ! rc=$(shell_rc); then
    warnings+=("No sé editar la configuración de '$(shell_name)': agregá $BIN_DIR al PATH a mano")
    return
  fi
  [[ $BIN_DIR =~ ^[A-Za-z0-9._/@+-]+$ ]] ||
    die "--modify-path no acepta rutas con espacios o símbolos raros: $BIN_DIR"

  if [[ -f $rc ]] && grep -qxF -- "$MARK_BEGIN" "$rc"; then
    unchanged_items+=("PATH: el bloque de clip ya estaba en $rc")
    return
  fi

  step "Agregando este bloque al final de $rc:"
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
  done_items+=("PATH: bloque agregado a $rc")
  next_steps+=("Abrí una terminal nueva para que tome el PATH")
}

path_advice() {
  local dir rc
  dir=$(bin_dir_expr)
  next_steps+=("$BIN_DIR no está en tu PATH, así que todavía no vas a poder escribir 'clip'. Elegí una:")
  if [[ $BIN_DIR == "$HOME/.local/bin" && -f $HOME/.profile ]] && grep -q '\.local/bin' "$HOME/.profile"; then
    next_steps+=("  - Cerrá sesión y volvé a entrar: tu ~/.profile ya agrega ~/.local/bin cuando la carpeta existe")
  fi
  if [[ $(shell_name) == fish ]]; then
    next_steps+=("  - En fish, corré: fish_add_path $BIN_DIR")
  elif rc=$(shell_rc); then
    next_steps+=("  - Agregá esta línea al final de $rc:  export PATH=\"$dir:\$PATH\"")
  fi
  next_steps+=("  - O dejá que lo haga el instalador: ./install.sh --modify-path")
}

# --- Uninstall ----------------------------------------------------------------

# remove_block FILE: delete the marked block, keeping symlinks and permissions
remove_block() {
  local real tmpf
  real=$(readlink -f -- "$1")
  if ((DRY_RUN)); then
    info "    [dry-run] sacar el bloque de clip de $1"
    return
  fi
  tmpf=$(mktemp -- "$real.clip-XXXXXX")
  awk -v b="$MARK_BEGIN" -v e="$MARK_END" '
    $0 == b { skip = 1; next }
    skip && $0 == e { skip = 0; next }
    !skip
  ' "$real" >"$tmpf"
  chmod --reference="$real" -- "$tmpf"
  mv -f -- "$tmpf" "$real"
}

uninstall() {
  local line kind target
  if [[ ! -f $MANIFEST ]]; then
    info "No hay nada que desinstalar: no existe $MANIFEST"
    return
  fi
  step "Desinstalando lo que registró $MANIFEST"
  while IFS= read -r line || [[ -n $line ]]; do
    kind=${line%% *}
    target=${line#* }
    [[ $target == /* ]] || continue
    case $kind in
      file)
        # Only ever delete files with the names this script installs.
        [[ " $OWNED_NAMES " == *" ${target##*/} "* ]] || {
          warnings+=("Ignoré una entrada rara del manifest: $line")
          continue
        }
        if [[ -e $target || -L $target ]]; then
          run rm -f -- "$target"
          done_items+=("borrado $target")
        fi
        ;;
      rc)
        if [[ -f $target ]] && grep -qxF -- "$MARK_BEGIN" "$target"; then
          remove_block "$target"
          done_items+=("sacado el bloque del PATH de $target")
        fi
        ;;
    esac
  done <"$MANIFEST"
  run rm -f -- "$MANIFEST"
  run rmdir --ignore-fail-on-non-empty -- "$DATA_DIR"
  next_steps+=("Si querés, borrá también la caché de yt-dlp: rm -rf ~/.cache/yt-dlp")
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
  ((DRY_RUN)) && prefix="(dry-run, no se hizo) "
  print_list "${prefix}Hecho:" "${done_items[@]}"
  print_list "Sin cambios:" "${unchanged_items[@]}"
  if ((${#warnings[@]})); then
    printf '\n%sAvisos:%s\n' "$c_yellow" "$c_reset"
    printf '  - %s\n' "${warnings[@]}"
  fi
  print_list "Te falta:" "${next_steps[@]}"
  printf '\n'
}

# --- Main ---------------------------------------------------------------------

parse_args() {
  while (($#)); do
    case $1 in
      -n | --dry-run) DRY_RUN=1 ;;
      --modify-path) MODIFY_PATH=1 ;;
      --bin-dir)
        (($# >= 2)) || die "falta el valor de --bin-dir"
        BIN_DIR=${2%/}
        shift
        ;;
      --bin-dir=*) BIN_DIR=${1#*=} BIN_DIR=${BIN_DIR%/} ;;
      --skip-yt-dlp) SKIP_YTDLP=1 ;;
      --skip-deno) SKIP_DENO=1 ;;
      -f | --force) FORCE=1 ;;
      --uninstall) UNINSTALL=1 ;;
      -h | --help) usage; exit 0 ;;
      *) die "opción desconocida: $1 (mirá ./install.sh --help)" ;;
    esac
    shift
  done
}

main() {
  parse_args "$@"
  preflight
  ((DRY_RUN)) && info "Modo prueba (--dry-run): no se cambia ningún archivo."

  if ((UNINSTALL)); then
    uninstall
    summary
    return
  fi

  [[ -f $SCRIPT_DIR/bin/clip ]] ||
    die "no encuentro bin/clip al lado de install.sh. Cloná el repo y corré ./install.sh desde esa carpeta."
  step "Instalando en $BIN_DIR"
  check_runtime_deps
  WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/clip-install.XXXXXXXX")
  trap 'rm -rf -- "$WORK_DIR"' EXIT
  [[ -d $BIN_DIR ]] || run mkdir -p -- "$BIN_DIR"

  install_clip
  install_ytdlp
  install_deno

  if bin_dir_in_path; then
    :
  elif ((MODIFY_PATH)); then
    modify_path
  else
    path_advice
  fi
  summary
}

# Run main only when executed, not when sourced (lets tests replace fetch/latest_tag).
if [[ -z ${BASH_SOURCE[0]:-} || ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
