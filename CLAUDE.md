# clip

`clip` cuts frame-exact short clips (MP4, H.264 + AAC) from online videos with yt-dlp + ffmpeg. `install.sh` installs `clip`, yt-dlp and Deno into `~/.local/bin`. Target: public GitHub repo under `leomenini`, users are Linux beginners on Debian/Ubuntu/Mint.

## Layout

```
install.sh      installer / uninstaller
bin/clip        the tool (bash)
```

Planned: `tests/`, `.github/workflows/ci.yml`, `README.md`, `LICENSE`.

## Status

- `clip` 0.1.0 and `install.sh` written, shellcheck 0.12 clean.
- Tested in a sandbox (Ubuntu 24.04, non-root user, local fixtures): 32 installer scenarios, 14 clip scenarios, all pass. Test scripts were not kept; recreate them in `tests/` (see Testing).
- Not tested: real downloads from GitHub releases (sandbox had no GitHub access). First real run: `./install.sh --dry-run`, then `./install.sh`, on Debian 13.

## Settled decisions

### install.sh
- No shell rc edits by default. If `~/.local/bin` is not in PATH, print options: relogin (Debian/Ubuntu `~/.profile` adds `~/.local/bin` at login if it exists), the exact `export` line, or `--modify-path`.
- `--modify-path`: appends a marked block (`# >>> clip installer >>>` / `# <<< clip installer <<<`) to `~/.bashrc`, `${ZDOTDIR:-$HOME}/.zshrc`, or writes `~/.config/fish/conf.d/clip-installer.fish`. Idempotent. Writes `$HOME/...`, not an absolute path. Adds no blank lines, so uninstall restores the file byte-identical.
- No sudo, no package installs. Missing system deps (ffmpeg, unzip) -> print `sudo apt install ...`.
- Never overwrites a file it did not install, unless `--force`.
- Manifest `${XDG_DATA_HOME:-~/.local/share}/clip/manifest`, lines `file <path>` / `rc <path>`. `--uninstall` removes only manifest entries, and only files named `clip`, `yt-dlp`, `deno`, `clip-installer.fish`. Block removal resolves symlinks (`readlink -f`) and swaps the file atomically, so dotfile symlinks survive.
- Refuses root. Linux only. curl is https-only (`--proto '=https' --proto-redir '=https' --tlsv1.2`).
- Only `git clone` + `./install.sh` is supported. `curl | bash` dies with a clone hint (no `bin/clip` next to the script).
- `main` runs only when executed, not when sourced. Tests source the script and override `fetch` and `latest_tag`.
- Options: `-n/--dry-run`, `--modify-path`, `--bin-dir DIR`, `--skip-yt-dlp`, `--skip-deno`, `-f/--force`, `--uninstall`.
- yt-dlp: zipimport `yt-dlp` if `python3 >= 3.10`, else `yt-dlp_linux` / `yt-dlp_linux_aarch64`. Tag from the redirect of `/releases/latest`, files from `/releases/download/<tag>/`, checked against `SHA2-256SUMS` of the same tag. Reuses an existing yt-dlp elsewhere in PATH if `>= 2025.11.12`. Self-updates with `yt-dlp -U`.
- Deno: `deno-<x86_64|aarch64>-unknown-linux-gnu.zip` + `.sha256sum` (GNU format; parser takes the first 64-hex token). Extracts with `unzip`, falls back to `python3 -m zipfile`. Reuses an existing deno. No minimum version check: yt-dlp 2026.07.04 raised its runtime minimums, so a hardcoded number goes stale; yt-dlp warns by itself. Updates with `deno upgrade`.

### Why these tools
- Since yt-dlp 2025.11.12, YouTube needs an external JS runtime plus `yt-dlp-ejs`. Official yt-dlp binaries bundle `yt-dlp-ejs`.
- yt-dlp enables only Deno by default; other runtimes need `--js-runtimes`.
- `yt-dlp-ejs` needs deno >= 2.3 or node >= 22. Debian 13 ships nodejs 20.x (check with `apt policy nodejs`).
- Debian 13 `apt` yt-dlp is 2025.04.30: too old for YouTube. Hence the release binary.

### bin/clip
- Usage: `clip [opts] URL START [DURATION=5] [OUTPUT] [-- yt-dlp args]`. START: `SS`, `MM:SS`, `HH:MM:SS`, decimals allowed, fields after the first < 60.
- Flow: yt-dlp downloads `[start-margin, start+duration+margin]` (whole seconds, margin 10, `-m` to change) without re-encoding. ffmpeg then seeks to the exact offset and encodes `libx264 -crf 18 -preset veryfast -pix_fmt yuv420p`, `aac 192k`, `+faststart`, into the temp dir, then `mv` to the destination.
- Reason: `--force-keyframes-at-cuts` broke the audio for the user. Plain `--download-sections` cuts at keyframes, so the start is imprecise.
- yt-dlp flags: `--ignore-config` (the user's config must not change the intermediate file), `--no-playlist`, `-t mp4`. Extra options go after `--`, e.g. `-- --cookies-from-browser firefox`.
- Checks before downloading: URL is http(s), output already exists (needs `--force`), output dir exists and is writable. Adds `.mp4` when OUTPUT has no extension, prefixes `./` when it starts with `-`. Default name `clip_YYYYmmdd_HHMMSS.mp4`.
- After encoding: ffprobe duration `N/A` or ~0 -> error "clip quedó vacío" (start past the end; this was a bug). Shorter than requested -> warning.
- Traps: EXIT removes the temp dir. INT -> exit 130, TERM -> 143.
- Exit codes: 2 usage error, 1 runtime error, 130 interrupted.

## Conventions

- Bash 5, `set -euo pipefail`, shellcheck clean.
- User-facing messages in Spanish (rioplatense, voseo). Identifiers, code, comments in English. Comments only where the reason is not obvious.
- Nothing touches user files silently. No sudo.

## Testing (recreate in tests/)

Installer harness: run as a non-root user with a clean HOME and a PATH without `~/.local/bin`. Source `install.sh`, override `fetch` (copy the fixture named by the URL basename) and `latest_tag` (fixed tags), call `main "$@"`. Fixtures: fake `yt-dlp` that prints a version, `SHA2-256SUMS`, fake deno zip + `.sha256sum`.

Installer scenarios:
- `--dry-run` creates nothing, `.bashrc` unchanged.
- Install: 3 executables, 3 manifest entries, `.bashrc` unchanged, PATH advice printed.
- Rerun: mtimes unchanged, "Sin cambios".
- `--modify-path` twice: one block; `bash -ic 'command -v clip'` finds it.
- `--uninstall`: binaries gone, `.bashrc` byte-identical, manifest gone; second uninstall is a no-op.
- Tampered binary: non-zero exit, nothing installed.
- Foreign `~/.local/bin/clip`: kept through install and uninstall.
- Symlinked `.bashrc`: still a symlink after modify + uninstall, content restored.
- `.bashrc` without trailing newline: last line intact.
- Recent yt-dlp elsewhere in PATH: reused, not installed.
- `bash < install.sh` from another dir: fails with the clone hint.
- Root: refused.

clip harness: local HTTP server serving a generated video (`testsrc2` + `sine`, 60 s, `keyint=150` so a keyframe every 5 s).
- Frame accuracy: first frame of a clip starting at 22.4 s vs a reference PNG at 22.4 s, compared with ffmpeg `psnr`. Got ~44.6 dB, against ~16.8 dB vs the keyframe at 20 s.
- Also: duration 5.0 ± 0.1, streams `h264,yuv420p` + `aac`, default extension, existing output refused before download, `--force`, bad input -> exit 2, start past end, clip past end warns, hostile `~/.config/yt-dlp/config` (`-x`, `-o`) ignored, source without audio, `--help` / `--version`.

Gotchas found while testing:
- Non-interactive bash ignores SIGINT in background jobs, and bash runs traps only after the foreground child exits. Simulate Ctrl+C with `set -m` and `kill -INT -- -$pgid`.
- `--limit-rate` does not throttle the ffmpeg downloader that `--download-sections` uses. Use a slow HTTP server to test interrupts.
- `python -m http.server` has no Range support; ffmpeg reads sequentially and it still works.

## Pending

1. Repo name (undecided).
2. `tests/` (bats-core or plain bash) + GitHub Actions: shellcheck + tests on `ubuntu-latest`.
3. README; language undecided. Base it on the beginner guide (Claude Doc "Bajar videos y clips de YouTube en Linux"), which still describes the old flow (function pasted into `.bashrc`) and needs updating to `./install.sh`. No copyrighted example URLs: the 2020 DMCA notice against youtube-dl cited test URLs of songs.
4. LICENSE (yt-dlp is Unlicense).
5. Optional GPG check: yt-dlp publishes `SHA2-256SUMS.sig`; verify with `gpg --verify SHA2-256SUMS.sig SHA2-256SUMS`. Key source: `public.key` in the yt-dlp repo (confirm).
6. Real-network run on Debian 13.
7. Maybe: musl (`yt-dlp_musllinux`), real zsh/fish runs.

## Sources

- yt-dlp JS runtime announcement: https://github.com/yt-dlp/yt-dlp/issues/15012
- EJS runtime requirements: https://github.com/yt-dlp/ejs
- yt-dlp release files and Python support: https://github.com/yt-dlp/yt-dlp (README), https://pypi.org/project/yt-dlp/
- Debian yt-dlp versions: https://sources.debian.org/patches/yt-dlp, https://tracker.debian.org/pkg/yt-dlp
- Deno release assets: https://github.com/denoland/deno/releases
