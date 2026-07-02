# Changelog

## 1.2

Linux installer reliability improvements (especially Debian/Ubuntu):

- **Playwright** — install host OS dependencies via `npm exec playwright install-deps` before browser download; replaces `npx playwright install` alone.
- **tree** — promoted from verify-only to a Tier 2 package install (`install_tree`).
- **bat** — added `install_bat` with a `batcat` → `bat` symlink when Debian/Ubuntu ship only `batcat`.
- **PowerShell (`pwsh`)** — GitHub `.deb` fallback when the Microsoft apt repo has no install candidate; verify with `pwsh --version`.
- **actionlint** — versioned GitHub release fallback with SHA256 checksum verification.
- **golangci-lint** — pinned v2.12.2 GitHub release fallback with checksum verification (replaces the upstream install script).
- **npm global tools** — set a user-writable npm prefix (`~/.local`) when the system prefix is not writable.
- **Install verification** — custom installers for `bat`, `tree`, `pwsh`, `actionlint`, and `golangci-lint` run even when a same-name binary is already on PATH but fails `--version`.

Docs:

- **README** — `tree` is no longer documented as Linux verify-only.

## 1.1

- Added **hyperfine** to Tier 2 (command benchmarking) on Windows (`winget`) and Linux (package manager with GitHub release fallback).
- Added **eza** to Tier 3 (modern `ls` with git-aware directory listing) on Windows (`winget`) and Linux (package manager with GitHub release fallback).

## 1.0

- Initial release: one-shot Windows (`winget`) and Linux installers for LLM-friendly local dev CLI tooling with tier selection (1, 2, 3), tier-aware verification commands, and a dynamic agent preamble printed at the end of each run.
