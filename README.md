# clip

`clip` cuts frame-exact short clips (MP4, H.264 + AAC) from online videos with [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [ffmpeg](https://ffmpeg.org). It is built for Linux beginners on Debian, Ubuntu, Linux Mint and other apt-based distros.

```
clip "VIDEO_URL" 1:30 8 goal.mp4     # 8 seconds starting at 1:30
```

Only download content you have the right to download. Check the terms of the site and the copyright of the video.

## Install

On a fresh Debian/Ubuntu/Mint, get `git` first (the installer cannot, since you need it to clone it):

```bash
sudo apt update
sudo apt install git
```

Then:

```bash
git clone https://github.com/leomenini/ClipIt.git
cd ClipIt
./install.sh
```

`install.sh` installs `clip`, `yt-dlp` and Deno into `~/.local/bin`. It needs no root: run it as your normal user. Preview first with `./install.sh --dry-run`.

If `~/.local/bin` is not in your `PATH` yet, the installer tells you your options: log out and back in (Debian/Ubuntu/Mint add `~/.local/bin` at login once the folder exists), add the printed `export` line to your shell config, or rerun with `--modify-path` and let it do that for you.

Only `git clone` + `./install.sh` is supported. Piping the script into bash (`curl | bash`) stops with a hint to clone the repo, because the installer needs `bin/clip` next to it.

### Dependencies

| Dependency | What for | Installed by |
| --- | --- | --- |
| `git` | cloning this repo | you (`sudo apt install git`) |
| `curl` | downloading yt-dlp and Deno | `apt` (see below) |
| `ca-certificates` | trusting HTTPS connections to GitHub | `apt` (see below) |
| `ffmpeg` (includes `ffprobe`) | cutting and encoding | `apt` (see below) |
| `unzip` | unpacking Deno; only needed if there is no `python3` (which falls back to `python3 -m zipfile`) | `apt` (see below) |
| `yt-dlp` | downloading the video section | `install.sh` (official release binary) |
| Deno | JavaScript runtime that YouTube downloads need | `install.sh` (official release binary) |
| `python3` >= 3.10 | optional: picks the lighter yt-dlp build | already on Debian/Ubuntu/Mint |

**System packages.** If `curl`, `ca-certificates`, `ffmpeg` or `unzip` are missing, the installer lists them and asks `Install them now with 'sudo apt install ...'? [y/N]`. Say `y` and it runs that command (it is the only time it uses `sudo`). To skip the question use `./install.sh --install-deps`. When it cannot ask (no terminal), it prints the exact `sudo apt install ...` line instead. You can always install them yourself first:

```bash
sudo apt update
sudo apt install curl ca-certificates ffmpeg unzip
```

`sudo` is not installed if you set a root password during the Debian install. In that case the installer stops and tells you to run the `apt install` line as root (`su -`), then run `./install.sh` again. Also run `sudo apt update` first on a very fresh system, since the installer does not refresh the package lists.

**yt-dlp and Deno** are downloaded from their official GitHub releases and checked against the SHA-256 sums published in the same release. If you already have a recent yt-dlp (>= 2025.11.12) or any Deno elsewhere in your `PATH`, the installer reuses it.

Why not `apt install yt-dlp`? Debian 13 ships 2025.04.30, too old for YouTube. Why Deno? Since yt-dlp 2025.11.12, YouTube needs an external JS runtime, and yt-dlp uses Deno by default. Official yt-dlp binaries already bundle the `yt-dlp-ejs` component.

### Installer options

| Option | Effect |
| --- | --- |
| `-n`, `--dry-run` | show everything it would do, change nothing |
| `--install-deps` | install missing system packages with `sudo apt install`, without asking |
| `--modify-path` | add `~/.local/bin` to `PATH` in `~/.bashrc`, `~/.zshrc` or fish `conf.d` (a marked block, added once) |
| `--bin-dir DIR` | install into `DIR` instead of `~/.local/bin` |
| `--skip-yt-dlp`, `--skip-deno` | do not install that component |
| `-f`, `--force` | reinstall and replace files even if this script did not install them |
| `--uninstall` | remove everything this script installed |

Things the installer never does without being asked: edit shell config files, use `sudo`, or overwrite a file it did not install. Everything it installs is recorded in `~/.local/share/clip/manifest`; `--uninstall` removes exactly those entries and the `PATH` block, and nothing else. Your shell file comes back as it was; the one difference is that a file that did not end in a newline keeps the newline the installer added before its block.

### Update and uninstall

```bash
yt-dlp -U          # update yt-dlp (do this first if downloads suddenly fail)
deno upgrade       # update Deno
git pull && ./install.sh   # update clip
./install.sh --uninstall
```

## Usage

```
clip [options] URL START [DURATION=5] [OUTPUT] [-- yt-dlp args]
```

| Argument | Meaning |
| --- | --- |
| `URL` | video link, in quotes (`http://` or `https://`) |
| `START` | `SS`, `MM:SS` or `HH:MM:SS`; decimals allowed (`1:30.5`); fields after the first must be < 60 |
| `DURATION` | seconds, default `5` |
| `OUTPUT` | output `.mp4` file (`.mp4` is added if there is no extension), or an existing folder to save the default name in; default `clip_YYYYmmdd_HHMMSS.mp4` |

Options: `-m, --margin SEC` (extra seconds downloaded around the clip, default 10), `-f, --force` (overwrite an existing output), `-h, --help`, `-V, --version`.

Anything after `--` goes straight to yt-dlp, for example for videos that need a login:

```bash
clip "VIDEO_URL" 1:30 8 -- --cookies-from-browser firefox
```

Exit codes: `0` ok, `1` runtime error, `2` usage error, `130` interrupted (Ctrl+C), `143` terminated (SIGTERM).

### How it works

1. yt-dlp downloads only `[start - margin, start + duration + margin]` (whole seconds), without re-encoding.
2. ffmpeg seeks to the exact offset and encodes `libx264 -crf 18 -preset veryfast -pix_fmt yuv420p`, `aac 192k`, `+faststart`, into a temp folder.
3. The result is moved to the destination, so a failed or interrupted run never leaves a broken file.

Why two steps? `--force-keyframes-at-cuts` broke the audio, and plain `--download-sections` cuts at keyframes, so the start is imprecise. Cutting locally with ffmpeg is frame-exact.

Checks before downloading: the URL is http(s), the output does not exist yet (unless `--force`), and its folder exists and is writable. After encoding: an empty clip (start past the end of the video) is an error; a clip shorter than requested is a warning. yt-dlp runs with `--ignore-config`, `--no-playlist`, `-t mp4`, so your own yt-dlp config cannot change the intermediate file.

## Repository layout

```
install.sh      installer / uninstaller
bin/clip        the tool (bash)
```

Planned: `tests/`, `.github/workflows/ci.yml`.

## License

[MIT](LICENSE)

## Development notes

### Conventions

- Bash 5, `set -euo pipefail`, shellcheck clean.
- All user-facing messages, code and comments are in English. Comments only where the reason is not obvious.
- Nothing touches user files silently. No `sudo` except for the opt-in system packages step.

### Installer design

- `--modify-path` appends a block marked `# >>> clip installer >>>` / `# <<< clip installer <<<` to `~/.bashrc`, `${ZDOTDIR:-$HOME}/.zshrc`, or writes `~/.config/fish/conf.d/clip-installer.fish`. Idempotent, writes `$HOME/...` rather than an absolute path, adds no blank lines, resolves symlinks (`readlink -f`) and swaps the file atomically so dotfile symlinks survive.
- `--uninstall` only deletes manifest entries whose file name is `clip`, `yt-dlp`, `deno` or `clip-installer.fish`.
- Refuses root, Linux only. curl is HTTPS-only (`--proto '=https' --proto-redir '=https' --tlsv1.2`).
- yt-dlp: the zipimport `yt-dlp` build if `python3 >= 3.10`, else `yt-dlp_linux` / `yt-dlp_linux_aarch64`. Tag comes from the redirect of `/releases/latest`; files from `/releases/download/<tag>/`, checked against `SHA2-256SUMS` of the same tag.
- Deno: `deno-<x86_64|aarch64>-unknown-linux-gnu.zip` + `.sha256sum` (GNU format, parser takes the first 64-hex token). No minimum version check: yt-dlp raises its runtime minimums over time and warns by itself.
- `main` runs only when the script is executed, not when sourced, so tests can source it and override `fetch` and `latest_tag`.
- `yt-dlp-ejs` needs deno >= 2.3 or node >= 22. Debian 13 ships nodejs 20.x, so Node is not a drop-in alternative.

### Testing (to be recreated in `tests/`)

Status: shellcheck 0.12 clean. An earlier sandbox run (Ubuntu 24.04, non-root, local fixtures) passed 32 installer and 14 clip scenarios, but those scripts were not kept. A real-network run in a `debian:13` container passed: install with `--install-deps`, the no-`sudo` errors, `--modify-path`, a real clip from archive.org, `--uninstall`. Frame accuracy was also checked over HLS (local `.m3u8`, 6 s segments): same ~43.8 dB as progressive MP4.

Installer harness: non-root user, clean `HOME`, `PATH` without `~/.local/bin`. Source `install.sh`, override `fetch` (copy the fixture named by the URL basename) and `latest_tag`, call `main "$@"`. Scenarios:

- `--dry-run` creates nothing, `.bashrc` unchanged.
- Install: 3 executables, 3 manifest entries, `.bashrc` unchanged, PATH advice printed.
- Rerun: mtimes unchanged, nothing reinstalled.
- `--modify-path` twice: one block; `bash -ic 'command -v clip'` finds it.
- `--uninstall`: binaries gone, `.bashrc` byte-identical (when it ended in a newline), manifest gone; a second uninstall is a no-op.
- fish: `--modify-path` with `SHELL=/usr/bin/fish` writes `clip-installer.fish`; `--uninstall` deletes the file.
- A `.bashrc` with the start marker but no end marker: uninstall leaves it untouched and warns.
- Tampered binary: non-zero exit, nothing installed.
- Foreign `~/.local/bin/clip`: kept through install and uninstall.
- Symlinked `.bashrc`: still a symlink after modify + uninstall.
- `.bashrc` without a trailing newline: last line intact (it gains a final newline).
- Recent yt-dlp elsewhere in `PATH`: reused, not installed.
- `bash < install.sh` from another directory: fails with the clone hint.
- Root: refused.
- Missing system packages: with stub `apt-get`/`sudo`, `--install-deps` runs `sudo apt-get install -y -- ...`; without a terminal and without the flag it prints the hint (and dies only if `curl` is missing).

`clip` harness: a local HTTP server serving a generated 60 s video (`testsrc2` + `sine`, `keyint=150`, a keyframe every 5 s). Frame accuracy: the first frame of a clip starting at 22.4 s against a reference PNG at 22.4 s, compared with ffmpeg `psnr` (about 44.6 dB, against about 16.8 dB versus the keyframe at 20 s). Build the reference by decoding (`-i src -ss 22.4`), not by input seeking, or the reference itself is off. Also: `LC_NUMERIC=es_AR.UTF-8`, odd-size source (641x359), output as an existing folder or with a `.webm` extension (refused), more than 4 positional arguments, duration 5.0 ± 0.1, streams `h264,yuv420p` + `aac`, default extension, existing output refused before download, `--force`, bad input -> exit 2, start past the end, clip past the end warns, hostile `~/.config/yt-dlp/config` ignored, source without audio, `--help` / `--version`.

Gotchas:

- Non-interactive bash ignores SIGINT in background jobs, and traps run only after the foreground child exits. Simulate Ctrl+C with `set -m` and `kill -INT -- -$pgid`.
- `--limit-rate` does not throttle the ffmpeg downloader used by `--download-sections`. Use a slow HTTP server to test interrupts.
- `python -m http.server` has no Range support. ffmpeg reads sequentially and it works, but only if the fixture is written with `-movflags +faststart`; with the index at the end, yt-dlp gets a 261-byte file.
- `pkill -f 'http.server PORT'` also matches the shell running it. Kill the server by PID.

### Pending

1. `tests/` (bats-core or plain bash) + GitHub Actions: shellcheck + tests on `ubuntu-latest`.
2. No copyrighted example URLs anywhere in the docs: the 2020 DMCA notice against youtube-dl cited test URLs of songs.
3. Optional GPG check of `SHA2-256SUMS.sig` for yt-dlp (key: `public.key` in the yt-dlp repo, to be confirmed).
4. Maybe: musl (`yt-dlp_musllinux`), real zsh/fish runs.

## Sources

- yt-dlp JS runtime announcement: https://github.com/yt-dlp/yt-dlp/issues/15012
- EJS runtime requirements: https://github.com/yt-dlp/ejs
- yt-dlp release files and Python support: https://github.com/yt-dlp/yt-dlp (README), https://pypi.org/project/yt-dlp/
- Debian yt-dlp versions: https://sources.debian.org/patches/yt-dlp, https://tracker.debian.org/pkg/yt-dlp
- Deno release assets: https://github.com/denoland/deno/releases
