<h1 align="center">ClipIt</h1>

<p align="center">Frame-exact short clips from online videos, in one command.</p>

<p align="center">
  <a href="https://github.com/leomenini/ClipIt/actions/workflows/ci.yml"><img src="https://github.com/leomenini/ClipIt/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/leomenini/ClipIt" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/platform-Linux-informational" alt="Platform: Linux">
  <img src="https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white" alt="Bash">
</p>

<p align="center"><img src="docs/demo.gif" alt="clip cutting an 8-second clip at 0:22" width="900"></p>

ClipIt installs the `clip` command. `clip` downloads only the part of an online video it needs with [yt-dlp](https://github.com/yt-dlp/yt-dlp), cuts it at the exact frame with [ffmpeg](https://ffmpeg.org), and saves an MP4 (H.264 + AAC). It targets Debian, Ubuntu, Linux Mint and other apt-based distros.

Only download videos you have the right to download.

## Quick start

```bash
sudo apt update && sudo apt install git
git clone https://github.com/leomenini/ClipIt.git
cd ClipIt
./install.sh
```

```bash
clip "VIDEO_URL" 1:30 8 goal.mp4     # 8 seconds from 1:30, saved as goal.mp4
```

Run the installer as your normal user, not root. `./install.sh --dry-run` shows what it would do. If `~/.local/bin` is not in your `PATH`, the installer says how to fix it (usually: log out and back in).

## Usage

```
clip [options] URL START [DURATION] [OUTPUT] [-- yt-dlp args]
```

| Argument | Meaning |
| --- | --- |
| `URL` | video link in quotes, `http://` or `https://` |
| `START` | `SS`, `MM:SS` or `HH:MM:SS`, decimals allowed (`1:30.5`) |
| `DURATION` | seconds, default `5` |
| `OUTPUT` | `.mp4` file (`.mp4` added if missing) or existing folder; default name `clip_YYYYmmdd_HHMMSS.mp4` |

| Option | Effect |
| --- | --- |
| `-d`, `--dir DIR` | save in `DIR`; with a bare `OUTPUT` name, save as `DIR/OUTPUT` |
| `-m`, `--margin SEC` | extra seconds downloaded around the clip, default `10` |
| `-f`, `--force` | overwrite an existing output |
| `-h`, `--help` / `-V`, `--version` | help / version |

Full reference: `man clip`.

**Where the clip goes**, first match wins:

1. `OUTPUT`, relative to the current folder
2. `--dir DIR`
3. `CLIP_DIR` environment variable
4. current folder
5. your Videos folder (from `xdg-user-dir VIDEOS`), only if the current folder is not writable; `clip` prints a notice

A `--dir` or `CLIP_DIR` that does not exist or is not writable is an error. `clip` never picks another folder instead. `Done:` prints the full path of the file.

```bash
export CLIP_DIR=~/clips    # put in ~/.bashrc to always save there
```

Anything after `--` goes to yt-dlp unchanged, e.g. for videos that need a login:

```bash
clip "VIDEO_URL" 1:30 8 -- --cookies-from-browser firefox
```

Exit codes: `0` ok, `1` runtime error, `2` usage error, `130` Ctrl+C, `143` SIGTERM.

## Update and uninstall

```bash
yt-dlp -U                  # update yt-dlp (first thing to try if downloads fail)
deno upgrade               # update Deno
git pull && ./install.sh   # update clip
./install.sh --uninstall   # remove everything the installer added
```

## Details

<details>
<summary><b>What the installer does (and never does)</b></summary>

`install.sh` puts `clip`, `yt-dlp` and Deno in `~/.local/bin`, and the man page in `~/.local/share/man/man1`.

Without being asked, it never edits shell config files, uses `sudo`, or overwrites a file it did not install. It records every file in `~/.local/share/clip/manifest`. `--uninstall` removes those files and the `PATH` block, nothing else. Your shell file comes back as it was, except that a file without a final newline keeps the newline added before the block.

If `~/.local/bin` is not in your `PATH`: log out and back in (Debian/Ubuntu/Mint add it at login once the folder exists), add the printed `export` line to your shell config, or rerun with `--modify-path`.

Only `git clone` + `./install.sh` is supported. `curl | bash` stops with a hint to clone, because the installer needs `bin/clip` next to it.

</details>

<details>
<summary><b>Installer options</b></summary>

| Option | Effect |
| --- | --- |
| `-n`, `--dry-run` | show what it would do, change nothing |
| `--install-deps` | install missing system packages with `sudo apt install`, without asking |
| `--modify-path` | add `~/.local/bin` to `PATH` in `~/.bashrc`, `~/.zshrc` or fish `conf.d` (one marked block) |
| `--bin-dir DIR` | install into `DIR` instead of `~/.local/bin` (if `DIR` ends in `/bin`, the man page goes to `DIR/../share/man/man1`) |
| `--skip-yt-dlp`, `--skip-deno` | skip that component |
| `-f`, `--force` | replace files even if this script did not install them |
| `--uninstall` | remove everything this script installed |

</details>

<details>
<summary><b>Dependencies</b></summary>

| Dependency | What for | Installed by |
| --- | --- | --- |
| `git` | cloning this repo | you (`sudo apt install git`) |
| `curl` | downloading yt-dlp and Deno | `apt` (see below) |
| `ca-certificates` | HTTPS to GitHub | `apt` (see below) |
| `ffmpeg` (includes `ffprobe`) | cutting and encoding | `apt` (see below) |
| `unzip` | unpacking Deno, only without `python3` | `apt` (see below) |
| `yt-dlp` | downloading the video section | `install.sh` (official release binary) |
| Deno | JavaScript runtime YouTube downloads need | `install.sh` (official release binary) |
| `python3` >= 3.10 | optional: picks the lighter yt-dlp build | already on Debian/Ubuntu/Mint |

**System packages.** If `curl`, `ca-certificates`, `ffmpeg` or `unzip` are missing, the installer asks `Install them now with 'sudo apt install ...'? [y/N]`. `y` runs that command, the only `sudo` it ever uses. `--install-deps` skips the question. With no terminal, it prints the `sudo apt install ...` line instead. To install them yourself:

```bash
sudo apt update
sudo apt install curl ca-certificates ffmpeg unzip
```

No `sudo` (Debian installed with a root password): the installer stops and tells you to run the `apt install` line as root (`su -`), then rerun `./install.sh`. On a fresh system run `sudo apt update` first; the installer does not refresh package lists.

**yt-dlp and Deno** come from their official GitHub releases, checked against the SHA-256 sums in the same release. A yt-dlp >= 2025.11.12 or any Deno already in your `PATH` is reused.

Not `apt install yt-dlp`: Debian 13 ships 2025.04.30, too old for YouTube. Deno: since yt-dlp 2025.11.12, YouTube needs an external JS runtime and yt-dlp uses Deno by default. Official yt-dlp binaries bundle `yt-dlp-ejs`.

</details>

<details>
<summary><b>How it works</b></summary>

1. yt-dlp downloads `[start - margin, start + duration + margin]` (whole seconds), no re-encode.
2. ffmpeg seeks to the exact frame and encodes `libx264 -crf 18 -preset veryfast -pix_fmt yuv420p`, `aac 192k`, `+faststart` into a temp folder.
3. The file is moved to the destination only when complete, so a failed run leaves no broken file.

Two steps because `--force-keyframes-at-cuts` broke the audio and plain `--download-sections` cuts at keyframes. Cutting locally with ffmpeg is frame-exact.

Before downloading, `clip` checks: the URL is http(s), the output folder resolves (see Usage), exists and is writable, and the output does not exist (unless `--force`). After encoding: an empty clip (start past the end) is an error, a short one is a warning. yt-dlp runs with `--ignore-config`, `--no-playlist`, `-t mp4`, so your yt-dlp config cannot change the intermediate file.

</details>

## Contributing

Bug reports and pull requests welcome. Layout, design decisions and tests: [CONTRIBUTING.md](CONTRIBUTING.md). Re-record the demo with [`docs/demo.tape`](docs/demo.tape).

## License

[MIT](LICENSE)
