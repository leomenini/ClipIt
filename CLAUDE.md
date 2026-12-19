# clip

User documentation lives in `README.md`; layout, design decisions, testing and open items live in `CONTRIBUTING.md`. Keep those two the single source of truth and update them with any behavior change instead of duplicating it here.

## Working rules

- Layout: `install.sh` (installer), `bin/clip` (the tool), `man/clip.1` (man page), `tests/` (offline tests, run by `.github/workflows/ci.yml`). Target: Debian/Ubuntu/Mint, public repo `leomenini/ClipIt`.
- Bash 5, `set -euo pipefail`, shellcheck clean; `man --warnings -l man/clip.1` clean.
- All user-facing messages, code and comments are in English. Comments only where the reason is not obvious.
- Nothing touches user files silently. `sudo` only for the opt-in system packages step (prompt or `--install-deps`).
- `clip` stays a general clip tool: no references to specific apps or use cases (e.g. sticker making) in code or docs.
- No copyrighted example URLs in docs or tests.
