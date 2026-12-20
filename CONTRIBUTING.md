# Contributing to clip

Thanks for helping. This file covers the layout, the design decisions behind the installer and the tool, and how to test. User documentation is in [README.md](README.md).

## Repository layout

```
install.sh      installer / uninstaller
bin/clip        the tool (bash)
man/clip.1      man page (plain man(7), no build step)
docs/           README demo (demo.gif, recorded from demo.tape with vhs)
tests/          offline test scripts (plain bash)
.github/        CI workflow
```

## Conventions

- Bash 5, `set -euo pipefail`, shellcheck clean. `man --warnings -l man/clip.1` clean.
- All user-facing messages, code and comments are in English. Comments only where the reason is not obvious.
- Nothing touches user files silently. No `sudo` except for the opt-in system packages step.

## Installer design

- `--modify-path` appends a block marked `# >>> clip installer >>>` / `# <<< clip installer <<<` to `~/.bashrc`, `${ZDOTDIR:-$HOME}/.zshrc`, or writes `~/.config/fish/conf.d/clip-installer.fish`. Idempotent, writes `$HOME/...` rather than an absolute path, adds no blank lines, resolves symlinks (`readlink -f`) and swaps the file atomically so dotfile symlinks survive.
- `--uninstall` only deletes manifest entries whose file name is `clip`, `yt-dlp`, `deno`, `clip-installer.fish` or `clip.1`.
- Man page: `~/.local/share/man/man1/clip.1` (or `<prefix>/share/man/man1` when `--bin-dir` is `<prefix>/bin`). man-db maps every `<prefix>/bin` in `PATH` to `<prefix>/share/man`, so `man clip` works without touching `MANPATH`. Uninstall also removes `man1` and `man` when they end up empty.
- Missing system packages (curl, ca-certificates, ffmpeg, unzip) are installed with `sudo apt-get install` only after a yes at the prompt or with `--install-deps`. The `ca-certificates` check looks for the Debian/Ubuntu path `/etc/ssl/certs/ca-certificates.crt`.
- Refuses root, Linux only. curl is HTTPS-only (`--proto '=https' --proto-redir '=https' --tlsv1.2`).
- yt-dlp: the zipimport `yt-dlp` build if `python3 >= 3.10`, else `yt-dlp_linux` / `yt-dlp_linux_aarch64`. Tag comes from the redirect of `/releases/latest`; files from `/releases/download/<tag>/`, checked against `SHA2-256SUMS` of the same tag.
- Deno: `deno-<x86_64|aarch64>-unknown-linux-gnu.zip` + `.sha256sum` (GNU format, parser takes the first 64-hex token). No minimum version check: yt-dlp raises its runtime minimums over time and warns by itself.
- `main` runs only when the script is executed, not when sourced, so tests can source it and override `fetch` and `latest_tag`.
- `yt-dlp-ejs` needs deno >= 2.3 or node >= 22. Debian 13 ships nodejs 20.x, so Node is not a drop-in alternative.

## Output location design

- Order: `OUTPUT` > `--dir` > `CLIP_DIR` > current folder > XDG Videos folder. `--dir` joins with a bare `OUTPUT` name; with an `OUTPUT` containing `/` it is a usage error, since one of the two would be ignored. `CLIP_DIR` is ignored when `OUTPUT` is given, so `OUTPUT` keeps meaning "relative to the current folder".
- A folder the user named (`--dir`, `CLIP_DIR`) that is missing or not writable is an error (exit 2 for the flag, 1 for the environment variable), never a fallback: the clip must not land somewhere the user did not expect.
- The Videos fallback comes from `xdg-user-dir VIDEOS`, never a hardcoded `~/Videos`: the name is localized (`~/Vídeos`, `~/Vidéos`, ...). `xdg-user-dir` prints `$HOME` when VIDEOS is unset, so `$HOME` is rejected; otherwise the clip would silently land in the home folder.
- Every check runs before the download, and `Done:` prints `realpath -m` of the output, so the user always sees where the file went.

## Testing

Run everything CI runs (needs `ffmpeg`, `python3`, `curl`, `shellcheck`, `man-db`):

```bash
bash -n bin/clip install.sh tests/*.sh
shellcheck -x bin/clip install.sh tests/*.sh
man --warnings -E UTF-8 -l man/clip.1 >/dev/null
./tests/test_install.sh
./tests/test_clip.sh
```

Both test scripts are offline, plain bash, and work only inside temporary directories. CI (`.github/workflows/ci.yml`) runs them on `ubuntu-latest` on every push to `main` and every pull request. The comma-decimal test needs the `es_AR.UTF-8` locale: locally it is skipped if missing; on CI (`CI` set) a missing locale is a failure, since the C fallback would make the test prove nothing.

**`tests/test_install.sh`** sources `install.sh` in a clean `HOME` (with `PATH` without `~/.local/bin`), overrides `fetch` (copies the local fixture named by the URL basename) and `latest_tag` (fixed tags), and calls `main "$@"`. Fixtures: a fake `yt-dlp` with `SHA2-256SUMS`, a fake Deno zip with `.sha256sum`. Covers: `--dry-run` creates nothing; install (3 executables + man page, 4 manifest entries, `.bashrc` untouched, PATH advice); `man -w clip` resolves; rerun keeps mtimes; `--modify-path` twice adds one block; uninstall removes everything (including empty `man1`) and restores `.bashrc`; second uninstall is a no-op; fish file deleted on uninstall; symlinked `.bashrc` survives; missing end marker is left alone with a warning; tampered checksum installs nothing; foreign `~/.local/bin/clip` kept; recent yt-dlp in `PATH` reused; unset `SHELL`; `bash < install.sh` fails with the clone hint.

**`tests/test_clip.sh`** generates fixtures with ffmpeg (30 s `testsrc2` + `sine`, keyframe every 5 s; a 321x241 yuv444p source; a source without audio), serves them with `python3 -m http.server`, and puts a stub `yt-dlp` first in `PATH` that logs its arguments and cuts the requested section with ffmpeg the way yt-dlp's ffmpeg downloader does. Covers: `--help`/`--version`; usage errors exit 2 (including too many arguments and a `.webm` output); existing output and missing folder rejected before any download; default output in the current folder and an absolute `Done:` path; `--dir` (alone and joined with a bare name), `CLIP_DIR`, `--dir` beating `CLIP_DIR`, `OUTPUT` beating `CLIP_DIR`; missing or read-only `--dir` (exit 2) and `CLIP_DIR` (exit 1) and `--dir` + `OUTPUT` with `/` (exit 2), all without calling yt-dlp; read-only current folder falling back to the Videos folder of a stub `xdg-user-dir` (put first in `PATH`, with a notice), and failing when the stub prints `$HOME` (run with a fake `HOME`, so a regression cannot write into the real one); read-only cases are skipped as root; frame accuracy (first frame vs. the 12.4 s reference, PSNR ≥ 30 dB and 10 dB better than the keyframe at 10 s); duration 5.0 ± 0.15; `h264,yuv420p` + `aac`; `--ignore-config`, `--no-playlist` and pass-through args reach yt-dlp; default extension; `--force`; folder output; odd size rounded to even; no-audio source; start past the end (exit 1, no file); clip past the end warns; `LC_NUMERIC=es_AR.UTF-8`.

Each of these bugs was reintroduced once to confirm the tests catch it: no `LC_NUMERIC=C`, an offset 1 s off, a keyframe cut, no `--ignore-config`, the fish file left behind, no checksum check, the old marker removal. Not caught: dropping the even-size scale filter, because ffmpeg 7 rounds odd sizes by itself (older ffmpeg fails instead).

Checked by hand only, not in the scripts:

- Real network: a `debian:13` container ran install with `--install-deps`, the no-`sudo` errors, `--modify-path`, a real clip from archive.org (Big Buck Bunny, CC-BY), and `--uninstall`.
- HLS: frame accuracy over a local `.m3u8` (6 s segments) matches progressive MP4 (~43.8 dB).
- Interrupts: SIGTERM / SIGINT to the installer's process group mid-download exit 143 / 130 and leave no `clip-install.*` in `TMPDIR`.
- Missing system packages with stub `apt-get`/`sudo`: `--install-deps` runs `sudo apt-get install -y -- ...`; without a terminal and without the flag it prints the hint, and dies only if `curl` is missing.
- `.bashrc` without a trailing newline keeps its last line (it gains a final newline); `bash -ic 'command -v clip'` finds clip after `--modify-path`; root is refused.
- The CI job itself, mirrored in an `ubuntu:24.04` container as a non-root user. Docker's Ubuntu image is minimized and `/usr/bin/man` is a stub there: restore it with `rm /usr/bin/man && dpkg-divert --remove --rename /usr/bin/man`, or the man checks pass or fail for the wrong reason.

Gotchas:

- Non-interactive bash ignores SIGINT in background jobs, and traps run only after the foreground child exits. Simulate Ctrl+C with `set -m` and `kill -INT -- -$pgid`.
- `--limit-rate` does not throttle the ffmpeg downloader used by `--download-sections`. Use a slow HTTP server to test interrupts.
- `python -m http.server` has no Range support. ffmpeg reads sequentially and it works, but only if the fixture is written with `-movflags +faststart`; with the index at the end, yt-dlp gets a 261-byte file.
- `pkill -f 'http.server PORT'` also matches the shell running it. Kill the server by PID.

## Open items

1. No copyrighted example URLs anywhere in the docs: the 2020 DMCA notice against youtube-dl cited test URLs of songs.
2. Optional GPG check of `SHA2-256SUMS.sig` for yt-dlp (key: `public.key` in the yt-dlp repo, to be confirmed).
3. Maybe: musl (`yt-dlp_musllinux`), real zsh/fish runs.

## Sources

- yt-dlp JS runtime announcement: https://github.com/yt-dlp/yt-dlp/issues/15012
- EJS runtime requirements: https://github.com/yt-dlp/ejs
- yt-dlp release files and Python support: https://github.com/yt-dlp/yt-dlp (README), https://pypi.org/project/yt-dlp/
- Debian yt-dlp versions: https://sources.debian.org/patches/yt-dlp, https://tracker.debian.org/pkg/yt-dlp
- Deno release assets: https://github.com/denoland/deno/releases
