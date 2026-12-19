# Contributing to clip

Thanks for helping. This file covers the layout, the design decisions behind the installer and the tool, and how to test. User documentation is in [README.md](README.md).

## Repository layout

```
install.sh      installer / uninstaller
bin/clip        the tool (bash)
man/clip.1      man page (plain man(7), no build step)
```

Planned: `tests/`, `.github/workflows/ci.yml`.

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

## Testing (to be recreated in `tests/`)

Status: shellcheck 0.12 clean. An earlier sandbox run (Ubuntu 24.04, non-root, local fixtures) passed 32 installer and 14 clip scenarios, but those scripts were not kept. A real-network run in a `debian:13` container passed: install with `--install-deps`, the no-`sudo` errors, `--modify-path`, a real clip from archive.org, `--uninstall`. Frame accuracy was also checked over HLS (local `.m3u8`, 6 s segments): same ~43.8 dB as progressive MP4.

Installer harness: non-root user, clean `HOME`, `PATH` without `~/.local/bin`. Source `install.sh`, override `fetch` (copy the fixture named by the URL basename) and `latest_tag`, call `main "$@"`. Scenarios:

- `--dry-run` creates nothing, `.bashrc` unchanged.
- Install: 3 executables + man page, 4 manifest entries, `.bashrc` unchanged, PATH advice printed.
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
- Man page: `man -w clip` finds it once `~/.local/bin` is in `PATH`; a foreign `clip.1` is kept; uninstall removes it and empty `man1`/`man`, but keeps other man pages.
- Interrupt mid-download (SIGTERM / SIGINT to the process group): exit 143 / 130, no `clip-install.*` left in `TMPDIR`.
- Missing system packages: with stub `apt-get`/`sudo`, `--install-deps` runs `sudo apt-get install -y -- ...`; without a terminal and without the flag it prints the hint (and dies only if `curl` is missing).

`clip` harness: a local HTTP server serving a generated 60 s video (`testsrc2` + `sine`, `keyint=150`, a keyframe every 5 s). Frame accuracy: the first frame of a clip starting at 22.4 s against a reference PNG at 22.4 s, compared with ffmpeg `psnr` (about 44.6 dB, against about 16.8 dB versus the keyframe at 20 s). Build the reference by decoding (`-i src -ss 22.4`), not by input seeking, or the reference itself is off. Also: `LC_NUMERIC=es_AR.UTF-8`, odd-size source (641x359), output as an existing folder or with a `.webm` extension (refused), more than 4 positional arguments, duration 5.0 ± 0.1, streams `h264,yuv420p` + `aac`, default extension, existing output refused before download, `--force`, bad input -> exit 2, start past the end, clip past the end warns, hostile `~/.config/yt-dlp/config` ignored, source without audio, `--help` / `--version`.

Gotchas:

- Non-interactive bash ignores SIGINT in background jobs, and traps run only after the foreground child exits. Simulate Ctrl+C with `set -m` and `kill -INT -- -$pgid`.
- `--limit-rate` does not throttle the ffmpeg downloader used by `--download-sections`. Use a slow HTTP server to test interrupts.
- `python -m http.server` has no Range support. ffmpeg reads sequentially and it works, but only if the fixture is written with `-movflags +faststart`; with the index at the end, yt-dlp gets a 261-byte file.
- `pkill -f 'http.server PORT'` also matches the shell running it. Kill the server by PID.

## Open items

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
