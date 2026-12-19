#!/usr/bin/env bash
# Offline tests for bin/clip using local ffmpeg-generated fixtures, a local
# HTTP server, and a lightweight yt-dlp stub (no internet required).

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
CLIP="$ROOT/bin/clip"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/clip-test-clip.XXXXXXXX")
SERVER_PID=""

cleanup() {
  if [[ -n $SERVER_PID ]]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf -- "$TMP"
}
trap cleanup EXIT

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

assert_exit() {
  local expected=$1 msg=$2
  shift 2
  local rc=0
  "$@" >/dev/null 2>&1 || rc=$?
  if ((rc != expected)); then
    fail "$msg (expected exit $expected, got $rc)"
    return 1
  fi
}

# --- Stub yt-dlp + local fixtures + HTTP server -----------------------------

STUB_BIN="$TMP/stub-bin"
SRV_DIR="$TMP/srv"
mkdir -p -- "$STUB_BIN" "$SRV_DIR"

cat >"$STUB_BIN/yt-dlp" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [[ -n ${YTDLP_LOG:-} ]]; then
  printf '%s\n' "$@" >"$YTDLP_LOG"
fi

section=""
out_tpl=""
url=""
while (($#)); do
  case $1 in
    --download-sections) section=$2; shift ;;
    -o) out_tpl=$2; shift ;;
    --) shift; url=${1:-}; break ;;
  esac
  shift
done

range=${section#\*}
start=${range%-*}
end=${range#*-}
out=${out_tpl//'%(ext)s'/mp4}

ffmpeg -hide_banner -loglevel error -nostdin -y \
  -ss "$start" -to "$end" -i "$url" -c copy "$out"
EOF
chmod +x "$STUB_BIN/yt-dlp"

export PATH="$STUB_BIN:$PATH"

# 30s video with keyframes every 5s (150 frames @ 30fps)
ffmpeg -hide_banner -loglevel error -nostdin -y \
  -f lavfi -i testsrc2=duration=30:size=320x240:rate=30 \
  -f lavfi -i sine=frequency=440:duration=30 \
  -c:v libx264 -preset ultrafast -g 150 -keyint_min 150 -sc_threshold 0 -pix_fmt yuv420p \
  -c:a aac -movflags +faststart "$SRV_DIR/video.mp4"

# 6s odd-dimension video (321x241, yuv444p allows odd dimensions in source)
ffmpeg -hide_banner -loglevel error -nostdin -y \
  -f lavfi -i testsrc2=duration=6:size=321x241:rate=15 \
  -f lavfi -i sine=frequency=440:duration=6 \
  -c:v libx264 -preset ultrafast -pix_fmt yuv444p \
  -c:a aac -movflags +faststart "$SRV_DIR/odd.mp4"

# 6s video without audio
ffmpeg -hide_banner -loglevel error -nostdin -y \
  -f lavfi -i testsrc2=duration=6:size=320x240:rate=15 \
  -c:v libx264 -preset ultrafast -pix_fmt yuv420p \
  -movflags +faststart "$SRV_DIR/noaudio.mp4"

# Pick a free localhost port and start python3 http.server
PORT=$(python3 - <<'PY'
import socket
with socket.socket() as s:
    s.bind(("127.0.0.1", 0))
    print(s.getsockname()[1])
PY
)
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$SRV_DIR" >/dev/null 2>&1 &
SERVER_PID=$!

ready=0
for _ in $(seq 1 30); do
  if python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:$PORT/video.mp4').close()" 2>/dev/null; then
    ready=1
    break
  fi
  sleep 0.1
done
((ready)) || { printf 'FAIL: local HTTP server did not start\n' >&2; exit 1; }

BASE_URL="http://127.0.0.1:$PORT"

# --- Test cases -------------------------------------------------------------

test_help_and_version() {
  local out
  out=$("$CLIP" --help)
  [[ $out == *"Usage:"* ]] || { fail "--help output"; return 1; }
  out=$("$CLIP" --version)
  [[ $out == "clip "* ]] || { fail "--version output"; return 1; }
  pass "--help and --version"
}

test_usage_errors() {
  assert_exit 2 "no args" "$CLIP"
  assert_exit 2 "only url" "$CLIP" "$BASE_URL/video.mp4"
  assert_exit 2 "too many args" "$CLIP" "$BASE_URL/video.mp4" 1 5 a.mp4 extra
  assert_exit 2 "unknown option" "$CLIP" --nope "$BASE_URL/video.mp4" 1
  assert_exit 2 "non-http url" "$CLIP" "ftp://example.com/v.mp4" 1
  assert_exit 2 "invalid start (60s)" "$CLIP" "$BASE_URL/video.mp4" 1:60
  assert_exit 2 "invalid start (text)" "$CLIP" "$BASE_URL/video.mp4" nope
  assert_exit 2 "zero duration" "$CLIP" "$BASE_URL/video.mp4" 1 0
  assert_exit 2 "decimal margin" "$CLIP" -m 1.5 "$BASE_URL/video.mp4" 1
  assert_exit 2 "non-mp4 extension" "$CLIP" "$BASE_URL/video.mp4" 1 3 "$TMP/bad.webm"
  pass "argument validation returns exit 2"
}

test_preflight_output_checks() {
  local existing="$TMP/existing.mp4" log="$TMP/preflight.log"
  : >"$existing"
  assert_exit 1 "refuse existing file" env YTDLP_LOG="$log" "$CLIP" "$BASE_URL/video.mp4" 1 2 "$existing"
  [[ ! -e $log ]] || { fail "yt-dlp ran despite existing output"; return 1; }

  assert_exit 1 "missing output dir" env YTDLP_LOG="$log" "$CLIP" "$BASE_URL/video.mp4" 1 2 "$TMP/no-such-dir/out.mp4"
  [[ ! -e $log ]] || { fail "yt-dlp ran despite missing dir"; return 1; }
  pass "existing output and missing dir rejected before download"
}

test_frame_accurate_cut() {
  local out="$TMP/exact.mp4" log="$TMP/exact.log"
  YTDLP_LOG="$log" "$CLIP" -m 5 "$BASE_URL/video.mp4" 12.4 5 "$out" -- --retries 2 >/dev/null

  # Verify flags passed to yt-dlp
  grep -qxF -- "--ignore-config" "$log" || { fail "missing --ignore-config"; return 1; }
  grep -qxF -- "--no-playlist" "$log" || { fail "missing --no-playlist"; return 1; }
  grep -qxF -- "--retries" "$log" || { fail "missing pass-through arg"; return 1; }

  # Verify duration (5.0 +- 0.15s) and codecs (h264/yuv420p + aac)
  local dur vinfo ainfo
  dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out")
  awk -v d="$dur" 'BEGIN { exit !(d >= 4.85 && d <= 5.15) }' || { fail "bad duration: $dur"; return 1; }
  vinfo=$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,pix_fmt -of csv=p=0 "$out")
  [[ $vinfo == "h264,yuv420p" ]] || { fail "unexpected video stream: $vinfo"; return 1; }
  ainfo=$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 "$out")
  [[ $ainfo == "aac" ]] || { fail "unexpected audio stream: $ainfo"; return 1; }

  # Frame accuracy: first frame matches 12.4s much better than keyframe at 10.0s
  ffmpeg -hide_banner -loglevel error -nostdin -y -i "$out" -frames:v 1 "$TMP/first.png"
  ffmpeg -hide_banner -loglevel error -nostdin -y -ss 12.4 -i "$SRV_DIR/video.mp4" -frames:v 1 "$TMP/ref124.png"
  ffmpeg -hide_banner -loglevel error -nostdin -y -ss 10.0 -i "$SRV_DIR/video.mp4" -frames:v 1 "$TMP/ref100.png"

  local psnr_exact psnr_kf
  psnr_exact=$(ffmpeg -hide_banner -i "$TMP/first.png" -i "$TMP/ref124.png" -lavfi psnr -f null - 2>&1 |
    sed -n 's/.*average:\([0-9.inf]*\).*/\1/p' | tail -n1)
  psnr_kf=$(ffmpeg -hide_banner -i "$TMP/first.png" -i "$TMP/ref100.png" -lavfi psnr -f null - 2>&1 |
    sed -n 's/.*average:\([0-9.inf]*\).*/\1/p' | tail -n1)

  if [[ $psnr_exact != inf ]]; then
    awk -v a="$psnr_exact" -v b="$psnr_kf" 'BEGIN { exit !(a >= 30 && a > b + 10) }' || {
      fail "frame not accurate (psnr@12.4=$psnr_exact, psnr@10.0=$psnr_kf)"
      return 1
    }
  fi
  pass "frame-exact cut, codecs, duration, and yt-dlp arg forwarding"
}

test_output_naming_and_force() {
  local dir="$TMP/out-folder"
  mkdir -p -- "$dir"

  # Auto .mp4 extension
  "$CLIP" -m 2 "$BASE_URL/video.mp4" 2 2 "$TMP/noext" >/dev/null
  [[ -s $TMP/noext.mp4 ]] || { fail "missing auto .mp4 file"; return 1; }

  # --force overwrites
  "$CLIP" --force -m 2 "$BASE_URL/video.mp4" 4 2 "$TMP/noext.mp4" >/dev/null

  # Folder output saves default clip_*.mp4 inside folder
  "$CLIP" -m 2 "$BASE_URL/video.mp4" 2 2 "$dir" >/dev/null
  shopt -s nullglob
  local files=("$dir"/clip_*.mp4)
  shopt -u nullglob
  ((${#files[@]} == 1)) || { fail "expected 1 clip_*.mp4 in folder, got ${#files[@]}"; return 1; }
  pass "default extension, --force overwrite, and folder output"
}

test_odd_dimensions_and_no_audio() {
  local odd_out="$TMP/odd_out.mp4" noaudio_out="$TMP/noaudio_out.mp4"
  "$CLIP" -m 2 "$BASE_URL/odd.mp4" 1 2 "$odd_out" >/dev/null
  local dims
  dims=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$odd_out")
  [[ $dims == "320,240" ]] || { fail "odd dimensions not rounded to even (got $dims)"; return 1; }

  "$CLIP" -m 2 "$BASE_URL/noaudio.mp4" 1 2 "$noaudio_out" >/dev/null
  [[ -s $noaudio_out ]] || { fail "no-audio clip failed"; return 1; }
  pass "odd dimensions rounded to even and video-only source handled"
}

test_bounds_and_locale() {
  local empty_out="$TMP/empty.mp4" short_out="$TMP/short.mp4" loc_out="$TMP/loc.mp4" err

  # Start past end of video fails and leaves no output file
  assert_exit 1 "start past end" "$CLIP" -m 2 "$BASE_URL/noaudio.mp4" 20 2 "$empty_out"
  [[ ! -e $empty_out ]] || { fail "empty clip left output file behind"; return 1; }

  # Clip running past end succeeds with warning
  err=$("$CLIP" -m 2 "$BASE_URL/noaudio.mp4" 4 5 "$short_out" 2>&1 >/dev/null)
  [[ $err == *"ends early"* ]] || { fail "expected early-end warning, got '$err'"; return 1; }

  pass "past-end error and early-end warning"

  # Comma-decimal locale (es_AR) must not break printf/awk. Without the locale
  # installed it silently falls back to C and proves nothing, so CI must have it.
  if ! grep -qix 'es_AR\.utf-\?8' < <(locale -a 2>/dev/null); then
    if [[ -n ${CI:-} ]]; then
      fail "es_AR.UTF-8 locale missing on CI (run: sudo locale-gen es_AR.UTF-8)"
      return 1
    fi
    printf '  skip: comma-decimal locale (es_AR.UTF-8 not installed)\n'
    return 0
  fi
  LC_NUMERIC=es_AR.UTF-8 "$CLIP" -m 2 "$BASE_URL/noaudio.mp4" 1.5 2 "$loc_out" >/dev/null
  [[ -s $loc_out ]] || { fail "LC_NUMERIC=es_AR.UTF-8 run failed"; return 1; }
  pass "comma-decimal locale"
}

printf 'Running bin/clip tests...\n'
test_help_and_version
test_usage_errors
test_preflight_output_checks
test_frame_accurate_cut
test_output_naming_and_force
test_odd_dimensions_and_no_audio
test_bounds_and_locale

printf '\nbin/clip tests: %d passed, %d failed\n' "$PASS" "$FAIL"
((FAIL == 0))
