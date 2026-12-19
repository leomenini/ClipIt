# clip

Project documentation (usage, installer design, testing, pending work) lives in `README.md`. Keep it the single source of truth; update it with any behavior change instead of duplicating it here.

## Working rules

- Layout: `install.sh` (installer), `bin/clip` (the tool). Target: Debian/Ubuntu/Mint, public GitHub repo under `leomenini`.
- Bash 5, `set -euo pipefail`, shellcheck clean.
- All user-facing messages, code and comments are in English. Comments only where the reason is not obvious.
- Nothing touches user files silently. `sudo` only for the opt-in system packages step (prompt or `--install-deps`).
- No copyrighted example URLs in docs or tests.
