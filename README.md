<h1 align="center">ClipIt</h1>

<p align="center">Frame-exact short clips from online videos, in one command.</p>

<p align="center">
  <a href="https://github.com/leomenini/ClipIt/actions/workflows/ci.yml"><img src="https://github.com/leomenini/ClipIt/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/leomenini/ClipIt" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/platform-Linux-informational" alt="Platform: Linux">
  <img src="https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white" alt="Bash">
</p>

<p align="center"><img src="docs/demo.gif" alt="clip cutting an 8-second clip at 0:22" width="900"></p>

ClipIt installs the `clip` command. It cuts an exact clip (MP4, H.264 + AAC) out of an online video with [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [ffmpeg](https://ffmpeg.org), downloading only the part it needs. It is built for Linux beginners on Debian, Ubuntu, Linux Mint and other apt-based distros.

Only download content you have the right to download. Check the terms of the site and the copyright of the video.

## Quick start

```bash
sudo apt update && sudo apt install git
git clone https://github.com/leomenini/ClipIt.git
cd ClipIt
./install.sh
```

```bash
clip "VIDEO_URL" 1:30 8 goal.mp4     # 8 seconds starting at 1:30
```

The installer needs no root: run it as your normal user. Preview it first with `./install.sh --dry-run`. If `~/.local/bin` is not in your `PATH` yet, the installer tells you what to do (usually: log out and back in).

## Usage

```
clip [options] URL START [DURATION=5] [OUTPUT] [-- yt-dlp args]
```

| Argument | Meaning |
| --- | --- |
| `URL` | video link, in quotes (`http://` or `https://`) |
| `START` | `SS`, `MM:SS` or `HH:MM:SS`; decimals allowed (`1:30.5`); fields after the first must be < 60 |
| `DURATION` | seconds, default `5` |
| `OUTPUT` | output `.mp4` file (`.mp4` is added if there is no extension), or an existing folder to save the default name in; default `clip_YYYYmmdd_HHMMSS.mp4` (see below for the folder) |

Options: `-d, --dir DIR` (save in `DIR`; with a bare `OUTPUT` name, saves `DIR/OUTPUT`), `-m, --margin SEC` (extra seconds downloaded around the clip, default 10), `-f, --force` (overwrite an existing output), `-h, --help`, `-V, --version`. Full reference: `man clip`.

Where the clip goes, first match wins: `OUTPUT`, `--dir`, the `CLIP_DIR` environment variable, the current folder, and, if the current folder is not writable, your Videos folder (from `xdg-user-dir VIDEOS`, with a notice). A `--dir` or `CLIP_DIR` that does not exist or is not writable is an error, never silently replaced. `Done:` always prints the full path of the saved file.

```bash
export CLIP_DIR=~/clips    # e.g. in ~/.bashrc: always save there by default
```

Anything after `--` goes straight to yt-dlp, for example for videos that need a login:

```bash
clip "VIDEO_URL" 1:30 8 -- --cookies-from-browser firefox
```

Exit codes: `0` ok, `1` runtime error, `2` usage error, `130` interrupted (Ctrl+C), `143` terminated (SIGTERM).

## Update and uninstall

```bash
yt-dlp -U                  # update yt-dlp (do this first if downloads suddenly fail)
deno upgrade               # update Deno
git pull && ./install.sh   # update clip
./install.sh --uninstall   # remove everything the installer added
```

## Details

<details>
<summary><b>What the installer does (and never does)</b></summary>

`install.sh` installs `clip`, `yt-dlp` and Deno into `~/.local/bin`, and the `clip` man page into `~/.local/share/man/man1`.

Things it never does without being asked: edit shell config files, use `sudo`, or overwrite a file it did not install. Everything it installs is recorded in `~/.local/share/clip/manifest`; `--uninstall` removes exactly those entries and the `PATH` block, and nothing else. Your shell file comes back as it was; the one difference is that a file that did not end in a newline keeps the newline the installer added before its block.

If `~/.local/bin` is not in your `PATH`, you can log out and back in (Debian/Ubuntu/Mint add `~/.local/bin` at login once the folder exists), add the printed `export` line to your shell config, or rerun with `--modify-path` and let the installer do it.

Only `git clone` + `./install.sh` is supported. Piping the script into bash (`curl | bash`) stops with a hint to clone the repo, because the installer needs `bin/clip` next to it.

</details>

<details>
<summary><b>Installer options</b></summary>

| Option | Effect |
| --- | --- |
| `-n`, `--dry-run` | show everything it would do, change nothing |
| `--install-deps` | install missing system packages with `sudo apt install`, without asking |
| `--modify-path` | add `~/.local/bin` to `PATH` in `~/.bashrc`, `~/.zshrc` or fish `conf.d` (a marked block, added once) |
| `--bin-dir DIR` | install into `DIR` instead of `~/.local/bin` (if `DIR` ends in `/bin`, the man page goes to `DIR/../share/man/man1`) |
| `--skip-yt-dlp`, `--skip-deno` | do not install that component |
| `-f`, `--force` | reinstall and replace files even if this script did not install them |
| `--uninstall` | remove everything this script installed |

</details>

<details>
<summary><b>Dependencies</b></summary>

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

**System packages.** If `curl`, `ca-certificates`, `ffmpeg` or `unzip` are missing, the installer lists them and asks `Install them now with 'sudo apt install ...'? [y/N]`. Say `y` and it runs that command (the only time it uses `sudo`). To skip the question use `./install.sh --install-deps`. When it cannot ask (no terminal), it prints the exact `sudo apt install ...` line instead. You can also install them yourself first:

```bash
sudo apt update
sudo apt install curl ca-certificates ffmpeg unzip
```

`sudo` is not installed if you set a root password during the Debian install. In that case the installer stops and tells you to run the `apt install` line as root (`su -`), then run `./install.sh` again. Run `sudo apt update` first on a very fresh system, since the installer does not refresh the package lists.

**yt-dlp and Deno** are downloaded from their official GitHub releases and checked against the SHA-256 sums published in the same release. If you already have a recent yt-dlp (>= 2025.11.12) or any Deno elsewhere in your `PATH`, the installer reuses it.

Why not `apt install yt-dlp`? Debian 13 ships 2025.04.30, too old for YouTube. Why Deno? Since yt-dlp 2025.11.12, YouTube needs an external JS runtime, and yt-dlp uses Deno by default. Official yt-dlp binaries already bundle the `yt-dlp-ejs` component.

</details>

<details>
<summary><b>How it works</b></summary>

1. yt-dlp downloads only `[start - margin, start + duration + margin]` (whole seconds), without re-encoding.
2. ffmpeg seeks to the exact offset and encodes `libx264 -crf 18 -preset veryfast -pix_fmt yuv420p`, `aac 192k`, `+faststart`, into a temp folder.
3. The result is moved to the destination, so a failed or interrupted run never leaves a broken file.

Why two steps? `--force-keyframes-at-cuts` broke the audio, and plain `--download-sections` cuts at keyframes, so the start is imprecise. Cutting locally with ffmpeg is frame-exact.

Checks before downloading: the URL is http(s), the output folder is resolved (see Usage) and exists and is writable, and the output does not exist yet (unless `--force`). After encoding: an empty clip (start past the end of the video) is an error; a clip shorter than requested is a warning. yt-dlp runs with `--ignore-config`, `--no-playlist`, `-t mp4`, so your own yt-dlp config cannot change the intermediate file.

</details>

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for the layout, design decisions and how to test. To re-record the demo, see [`docs/demo.tape`](docs/demo.tape).

## License

[MIT](LICENSE)
