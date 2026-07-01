# LLMigo v1.0

# What is this?

LLmigo is one-shot install scripts for Windows (`install_llm_dev_tooling_winget.ps1`, via `winget`) and Linux (`install_llm_dev_tooling_linux.sh`, via apt/dnf/pacman/apk/brew), plus a short prompt snippet that tells agents which local CLI tools are available.

# Why do I need it?

coding agents work more efficiently when they can search, test, and verify with real commands instead of guessing. This repo installs those tools on your machine and gives you a line to paste at the start of any agent prompt so it knows to use them.

Both installers support tier selection (`--tiers "1, 2"` / `-Tiers '1 2 3'`). Default is all tiers.


# Sample prompt preamble (custom preamable will be printed at the end of each run)

```markdown
Standard dev CLIs are installed and on PATH. Tier 1 - `git`, `gh`, `rg`, `fd`, `jq`, `pwsh`, `python`, `node`, `npm`, `docker`, `docker compose`, Playwright (`npx playwright`). Tier 2 - `sg`, `yq`, `bat`, `fzf`, `just`, `make`, `pnpm`, `uv`, `ruff`, `shellcheck`, `shfmt`, `actionlint`, `markdownlint`, `curl`, `tree`. Tier 3 (stack-specific, when installed) - `sqlite3`, `go`, `dotnet`, `cargo`, `java`, `golangci-lint`, `staticcheck`, `dlv`. Use whatever is installed for your tier selection to search, inspect, test, and verify - do not guess or assume tools are unavailable.
```


# Tool tiers

## Tier 1 - Essential

Install on most dev machines.

- Git (`git`)
- GitHub CLI (`gh`)
- ripgrep (`rg`)
- fd
- jq
- PowerShell 7 (`pwsh`)
- Python
- Node.js + npm
- Docker + Docker Compose
- Playwright browsers (`npx playwright install`)

## Tier 2 - High ROI

High value; depends on repo type or workflow.

- ast-grep (`sg`)
- yq
- bat
- fzf
- just
- make
- pnpm
- uv
- ruff
- shellcheck
- shfmt
- actionlint
- markdownlint (`markdownlint-cli`)
- curl (Windows: verify only)
- tree (Linux: verify only)

## Tier 3 - Stack-specific

Language runtimes and stack-only tools. Install when the project needs them.

- sqlite3
- Go (`go`)
- .NET SDK (`dotnet`)
- Rust (`cargo`)
- Java / OpenJDK (`java`)
- golangci-lint
- staticcheck (requires Go)
- Delve (`dlv`, requires Go)

# License

MIT License. See [LICENSE](LICENSE).