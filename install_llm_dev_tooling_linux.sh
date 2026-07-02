#!/usr/bin/env bash
# shellcheck disable=SC2016
#
# One-shot Linux installer for LLM-friendly local dev tooling.
#
# Idempotent installer aligned with LLM/llm_friendly_local_dev_tooling.md.
#
#   - Native package manager: Tier 1, Tier 2, and Tier 3 CLI tools (skips when binary already on PATH)
#   - go install: staticcheck, Delve (dlv), shfmt (when not in repos)
#   - npm install -g: markdownlint-cli, pnpm (when not in repos)
#   - curl install script: uv, ruff (when not on PATH)
#   - npm exec playwright install-deps/install: Playwright host deps and browsers
#
# Installs curl/gpg/wget/ca-certificates up front when missing.
#
# Supported package managers: apt (Debian/Ubuntu), dnf/yum (Fedora/RHEL), pacman (Arch),
# apk (Alpine), brew (Linux/macOS Homebrew on Linux).
#
# Run with sudo available for system package installs.
# Open a NEW terminal after completion so PATH updates apply.
#
# Example:
#   bash ./install_llm_dev_tooling_linux.sh
#   bash ./install_llm_dev_tooling_linux.sh --tiers "1, 2"
#   bash ./install_llm_dev_tooling_linux.sh -t "2 3"
#   LLM_DEV_TOOLING_TIERS=1 bash ./install_llm_dev_tooling_linux.sh

set -uo pipefail

readonly SCRIPT_NAME="${0##*/}"
readonly DOTNET_CHANNEL='10.0'
readonly GOLANGCI_LINT_VERSION='2.12.2'

# tier|binary|display_name|apt|dnf|pacman|apk|brew|install_fn
# Empty package fields fall through to install_fn when set.
readonly -a PACKAGE_ROWS=(
	'1|git|Git|git|git|git|git|git|'
	'1|gh|GitHub CLI (gh)|gh|gh|github-cli|github-cli|gh|install_gh'
	'1|rg|ripgrep (rg)|ripgrep|ripgrep|ripgrep|ripgrep|ripgrep|'
	'1|fd|fd|fd-find|fd-find|fd|fd|fd|install_fd'
	'1|jq|jq|jq|jq|jq|jq|jq|'
	'1|pwsh|PowerShell 7 (pwsh)|powershell|powershell|powershell||powershell|install_pwsh'
	'1|python3|Python|python3|python3|python|python3|python|'
	'1|node|Node.js|nodejs|nodejs|nodejs|nodejs|node|install_node'
	'1|docker|Docker|docker.io|docker-cli|docker|docker|docker|install_docker'

	'2|sg|ast-grep (sg)|ast-grep|ast-grep|ast-grep|ast-grep|ast-grep|install_ast_grep'
	'2|yq|yq|yq|yq|yq|yq|yq|install_yq'
	'2|bat|bat|bat|bat|bat|bat|bat|install_bat'
	'2|fzf|fzf|fzf|fzf|fzf|fzf|fzf|'
	'2|hyperfine|hyperfine|hyperfine|hyperfine|hyperfine|hyperfine|hyperfine|install_hyperfine'
	'2|just|just|just|just|just|just|just|'
	'2|make|make|build-essential|make|base-devel|build-base|make|'
	'2|pnpm|pnpm|||pnpm|pnpm|pnpm|install_pnpm'
	'2|uv|uv|||||uv|install_uv'
	'2|ruff|Ruff|||ruff|ruff|ruff|install_ruff'
	'2|shellcheck|shellcheck|shellcheck|ShellCheck|shellcheck|shellcheck|shellcheck|'
	'2|shfmt|shfmt|shfmt|shfmt|shfmt|shfmt|shfmt|install_shfmt'
	'2|actionlint|actionlint|actionlint|actionlint|actionlint|actionlint|actionlint|install_actionlint'
	'2|tree|tree|tree|tree|tree|tree|tree|install_tree'

	# Tier 3 - stack-specific
	'3|sqlite3|sqlite3|sqlite3|sqlite3|sqlite|sqlite|sqlite|'
	'3|go|Go|golang-go|golang|go|go|go|install_go'
	'3|dotnet|.NET SDK|dotnet-sdk-10.0|dotnet-sdk-10.0|dotnet-sdk|dotnet-sdk|dotnet-sdk|install_dotnet'
	'3|cargo|Rust (cargo)|cargo|cargo|rust|rust|rust|install_rust'
	'3|java|Java (OpenJDK)|openjdk-21-jdk|java-21-openjdk-devel|jdk21-openjdk|openjdk21|openjdk|'
	'3|golangci-lint|golangci-lint|golangci-lint|golangci-lint|golangci-lint|golangci-lint|golangci-lint|install_golangci_lint'
	'3|eza|eza|eza|eza|eza|eza|eza|install_eza'
)

readonly -a BUILTIN_ROWS=()

RESULT_TIERS=()
RESULT_STATUSES=()
RESULT_DETAILS=()

PKG_MGR=''
PKG_MGR_INSTALL=()
PKG_MGR_UPDATE=()
NEED_SUDO=0

OS_ID=''
OS_VERSION_ID=''
OS_VERSION_CODENAME=''

SELECTED_TIERS=()
TIERS_ARG=''

# --- Tier selection ---

print_tier_menu() {
	cat <<'EOF'

Tiers:
  1 - Essential (git, rg, python, node, docker, Playwright, ...)
  2 - High ROI (sg, yq, linters, just, uv, ...)
  3 - Stack-specific (go, dotnet, rust, java, sqlite3, ...)

EOF
}

parse_selected_tiers() {
	local raw=$1
	local normalized token
	local -a tiers=()
	local -A seen=()

	normalized=${raw//,/ }
	for token in $normalized; do
		case "$token" in
		1 | 2 | 3)
			if [[ -z "${seen[$token]:-}" ]]; then
				tiers+=("$token")
				seen[$token]=1
			fi
			;;
		'')
			;;
		*)
			printf 'Invalid tier: %s (use 1, 2, and/or 3)\n' "$token" >&2
			return 1
			;;
		esac
	done

	if ((${#tiers[@]} == 0)); then
		printf 'Select at least one tier.\n' >&2
		return 1
	fi

	mapfile -t SELECTED_TIERS < <(printf '%s\n' "${tiers[@]}" | sort -n)
	return 0
}

tier_selected() {
	local want=$1 t
	for t in "${SELECTED_TIERS[@]}"; do
		[[ "$t" == "$want" ]] && return 0
	done
	return 1
}

format_selected_tiers() {
	local IFS=', '
	printf '%s' "${SELECTED_TIERS[*]}"
}

print_verification_commands() {
	if tier_selected 1; then
		printf '  git --version; gh --version; rg --version; fd --version; jq --version\n'
		printf '  pwsh --version; python3 --version; node --version; npm --version\n'
		printf '  docker --version; docker compose version\n'
		printf '  npx playwright --version\n'
	fi
	if tier_selected 2; then
		printf '  sg --version; yq --version; curl --version; bat --version; fzf --version; hyperfine --version\n'
		printf '  just --version; make --version; pnpm --version; uv --version; ruff --version\n'
		printf '  shellcheck --version; shfmt --version; actionlint --version\n'
		printf '  markdownlint --version\n'
	fi
	if tier_selected 3; then
		printf '  sqlite3 --version\n'
		printf '  go version; dotnet --version; cargo --version; java -version\n'
		printf '  golangci-lint --version; staticcheck -version; dlv version; eza --version\n'
	fi
}

preamble_tool_on_path() {
	local tool=$1
	case "$tool" in
	fd) fd_on_path ;;
	python) python_on_path ;;
	playwright) playwright_browsers_installed ;;
	docker_compose) command_on_path docker && docker compose version >/dev/null 2>&1 ;;
	markdownlint) npm_global_binary_present markdownlint ;;
	curl) command_on_path curl ;;
	tree) command_on_path tree ;;
	*) command_on_path "$tool" ;;
	esac
}

collect_preamble_tools() {
	local -n _out=$1
	local tool

	_out=()
	if tier_selected 1; then
		for tool in git gh rg fd jq pwsh python node npm docker; do
			preamble_tool_on_path "$tool" && _out+=("$tool")
		done
		preamble_tool_on_path docker_compose && _out+=('docker compose')
		preamble_tool_on_path playwright && _out+=('Playwright')
	fi
	if tier_selected 2; then
		for tool in sg yq bat fzf hyperfine just make pnpm uv ruff shellcheck shfmt actionlint markdownlint curl tree; do
			preamble_tool_on_path "$tool" && _out+=("$tool")
		done
	fi
	if tier_selected 3; then
		for tool in sqlite3 go dotnet cargo java golangci-lint staticcheck dlv eza; do
			preamble_tool_on_path "$tool" && _out+=("$tool")
		done
	fi
}

print_agent_preamble() {
	local -a tools=()
	local tool first=1

	collect_preamble_tools tools

	printf '\nSample agent preamble (copy and paste):\n\n'
	if ((${#tools[@]} == 0)); then
		printf 'No installed CLIs from the selected tiers are on PATH yet. Open a new terminal and re-run verification.\n'
		return
	fi

	printf 'Standard dev CLIs are installed and on PATH ('
	for tool in "${tools[@]}"; do
		if ((first)); then
			printf '`%s`' "$tool"
			first=0
		else
			printf ', `%s`' "$tool"
		fi
	done
	printf '). Use them to search, inspect, test, and verify - do not guess or assume tools are unavailable.\n'
}

resolve_selected_tiers() {
	local raw="${TIERS_ARG:-${LLM_DEV_TOOLING_TIERS:-}}"
	local _attempt reply

	if [[ -z "$raw" && -t 0 ]]; then
		print_tier_menu
		for _attempt in 1 2 3; do
			read -r -p 'Tiers to install [1,2,3]: ' reply || true
			reply=${reply:-1,2,3}
			if parse_selected_tiers "$reply"; then
				return 0
			fi
		done
		exit 1
	fi

	raw=${raw:-1,2,3}
	parse_selected_tiers "$raw" || exit 1
}

print_usage() {
	cat <<EOF
Usage: $SCRIPT_NAME [OPTIONS]

Options:
  -t, --tiers LIST   Comma- or space-separated tiers to install (1, 2, 3)
  -h, --help         Show this help

Environment:
  LLM_DEV_TOOLING_TIERS   Same format as --tiers (used when flag is omitted)

When stdin is a terminal and no tiers are specified, an interactive prompt is shown.
Default tiers (non-interactive or empty reply): 1,2,3
EOF
}

parse_script_args() {
	while [[ $# -gt 0 ]]; do
		case "$1" in
		-t | --tiers)
			if [[ $# -lt 2 ]]; then
				printf 'ERROR: %s requires a value\n' "$1" >&2
				exit 1
			fi
			TIERS_ARG=$2
			shift 2
			;;
		-h | --help)
			print_usage
			exit 0
			;;
		*)
			printf 'ERROR: Unknown option: %s\n' "$1" >&2
			print_usage >&2
			exit 1
			;;
		esac
	done
}

# --- Helpers ---

write_step() {
	printf '\n==> %s\n' "$1"
}

command_on_path() {
	command -v "$1" >/dev/null 2>&1
}

ensure_user_local_bin_on_path() {
	mkdir -p "$HOME/.local/bin"
	case ":$PATH:" in
	*":$HOME/.local/bin:"*) ;;
	*) export PATH="$HOME/.local/bin:$PATH" ;;
	esac
}

fd_on_path() {
	command_on_path fd
}

python_on_path() {
	command_on_path python3 || command_on_path python
}

# Helpers and installers below are reached through PACKAGE_ROWS install_fn values.
# shellcheck disable=SC2329
{
	yq_is_mikefarah() {
		command_on_path yq && yq --version 2>/dev/null | grep -Fq 'mikefarah/yq'
	}

	load_os_release() {
		OS_ID=''
		OS_VERSION_ID=''
		OS_VERSION_CODENAME=''
		if [[ -f /etc/os-release ]]; then
			# shellcheck disable=SC1091
			. /etc/os-release
			OS_ID="${ID:-}"
			OS_VERSION_ID="${VERSION_ID:-}"
			OS_VERSION_CODENAME="${VERSION_CODENAME:-}"
		fi
	}

	microsoft_prod_deb_url() {
		local slug
		case "$OS_ID" in
		debian) slug="debian/${OS_VERSION_ID:-12}" ;;
		ubuntu) slug="ubuntu/${OS_VERSION_ID:-22.04}" ;;
		*) slug='ubuntu/22.04' ;;
		esac
		printf 'https://packages.microsoft.com/config/%s/packages-microsoft-prod.deb' "$slug"
	}

	docker_apt_repo_base() {
		case "$OS_ID" in
		debian) printf '%s' 'https://download.docker.com/linux/debian' ;;
		ubuntu) printf '%s' 'https://download.docker.com/linux/ubuntu' ;;
		*) printf '%s' 'https://download.docker.com/linux/ubuntu' ;;
		esac
	}

	docker_apt_codename() {
		if [[ -n "$OS_VERSION_CODENAME" ]]; then
			printf '%s' "$OS_VERSION_CODENAME"
			return
		fi
		case "$OS_ID" in
		debian) printf '%s' 'bookworm' ;;
		*) printf '%s' 'jammy' ;;
		esac
	}

	add_result() {
		RESULT_TIERS+=("$1")
		RESULT_STATUSES+=("$2")
		RESULT_DETAILS+=("$3")
	}

	linux_release_arch() {
		case "$(uname -m)" in
		x86_64 | amd64) printf '%s' 'amd64' ;;
		aarch64 | arm64) printf '%s' 'arm64' ;;
		*) return 1 ;;
		esac
	}

	host_is_linux() {
		[[ "$(uname -s)" == 'Linux' ]]
	}

	github_latest_release_json() {
		local repo=$1 out=$2
		curl -fsSL \
			-H 'Accept: application/vnd.github+json' \
			-H "User-Agent: $SCRIPT_NAME" \
			"https://api.github.com/repos/${repo}/releases/latest" \
			-o "$out"
	}

	github_release_tag_from_json() {
		local json=$1
		grep -oE '"tag_name"[[:space:]]*:[[:space:]]*"[^"]+"' "$json" |
			sed 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' |
			head -n 1
	}

	github_asset_url_exact() {
		local json=$1 asset=$2
		grep -oE '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]+"' "$json" |
			sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' |
			awk -v suffix="/$asset" 'index($0, suffix) && substr($0, length($0) - length(suffix) + 1) == suffix { print; exit }'
	}

	github_asset_url_matching() {
		local json=$1 pattern=$2
		grep -oE '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]+"' "$json" |
			sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' |
			grep -E "$pattern" |
			head -n 1
	}

	verify_sha256_checksum() {
		local file=$1 checksums=$2 asset=$3 expected actual
		expected=$(awk -v asset="$asset" '
    {
      name = $2
      sub(/^\*/, "", name)
      sub(/^\.\//, "", name)
      if (name == asset || index($0, asset) > 0) {
        print $1
        exit
      }
    }
  ' "$checksums")
		[[ -n "$expected" ]] || return 1
		actual=$(sha256sum "$file" | awk '{print $1}')
		expected=$(printf '%s' "$expected" | tr '[:upper:]' '[:lower:]')
		actual=$(printf '%s' "$actual" | tr '[:upper:]' '[:lower:]')
		[[ "$actual" == "$expected" ]]
	}

	apt_package_has_candidate() {
		local package=$1 candidate
		candidate=$(apt-cache policy "$package" 2>/dev/null | awk '/Candidate:/ {print $2; exit}')
		[[ -n "$candidate" && "$candidate" != '(none)' ]]
	}

	ensure_command_alias() {
		local alias=$1 target=$2 alias_path target_path

		command_on_path "$alias" && return 0
		command_on_path "$target" || return 1

		ensure_user_local_bin_on_path
		alias_path="$HOME/.local/bin/$alias"
		target_path=$(command -v "$target")

		if [[ -e "$alias_path" || -L "$alias_path" ]]; then
			[[ -L "$alias_path" ]] || return 1
			ln -sfn "$target_path" "$alias_path"
		else
			ln -s "$target_path" "$alias_path"
		fi

		hash -r 2>/dev/null || true
		command_on_path "$alias"
	}

	pwsh_version_ok() {
		command_on_path pwsh && pwsh --version >/dev/null 2>&1
	}

	actionlint_version_ok() {
		command_on_path actionlint && {
			actionlint -version >/dev/null 2>&1 || actionlint --version >/dev/null 2>&1
		}
	}

	golangci_lint_version_ok() {
		command_on_path golangci-lint && golangci-lint version >/dev/null 2>&1
	}

	tree_version_ok() {
		command_on_path tree && {
			tree --version >/dev/null 2>&1 || tree --help >/dev/null 2>&1
		}
	}

	npm_prefix_is_writable() {
		local prefix=$1
		[[ -n "$prefix" && "$prefix" != 'undefined' ]] || return 1
		[[ -d "$prefix" && -w "$prefix" ]] || return 1
		[[ ! -d "$prefix/bin" || -w "$prefix/bin" ]]
	}

	ensure_npm_user_prefix() {
		local prefix use_local=0

		command_on_path npm || return 1
		ensure_user_local_bin_on_path

		prefix=$(npm config get prefix 2>/dev/null || true)
		case "$prefix" in
		'' | 'undefined' | /usr | /usr/local | /usr/*) use_local=1 ;;
		*) npm_prefix_is_writable "$prefix" || use_local=1 ;;
		esac

		if ((use_local)); then
			npm config set prefix "$HOME/.local" >/dev/null || return 1
		elif [[ -d "$prefix/bin" ]]; then
			case ":$PATH:" in
			*":$prefix/bin:"*) ;;
			*) export PATH="$prefix/bin:$PATH" ;;
			esac
		fi

		ensure_user_local_bin_on_path
	}

	run_as_root() {
		if [[ "$EUID" -eq 0 ]]; then
			"$@"
		elif command_on_path sudo; then
			sudo "$@"
		else
			return 1
		fi
	}

	detect_pkg_mgr() {
		if command_on_path apt-get; then
			PKG_MGR='apt'
			PKG_MGR_UPDATE=(apt-get update -qq)
			PKG_MGR_INSTALL=(apt-get install -y -qq)
			NEED_SUDO=1
		elif command_on_path dnf; then
			PKG_MGR='dnf'
			PKG_MGR_INSTALL=(dnf install -y -q)
			NEED_SUDO=1
		elif command_on_path yum; then
			PKG_MGR='yum'
			PKG_MGR_INSTALL=(yum install -y -q)
			NEED_SUDO=1
		elif command_on_path pacman; then
			PKG_MGR='pacman'
			PKG_MGR_INSTALL=(pacman -S --noconfirm --needed)
			NEED_SUDO=1
		elif command_on_path apk; then
			PKG_MGR='apk'
			PKG_MGR_INSTALL=(apk add --no-cache)
			NEED_SUDO=1
		elif command_on_path brew; then
			PKG_MGR='brew'
			PKG_MGR_INSTALL=(brew install)
			NEED_SUDO=0
		else
			return 1
		fi
	}

	ensure_prerequisites() {
		local prereq_pkgs=() tool

		if command_on_path curl && command_on_path gpg; then
			return 0
		fi

		write_step 'Installing prerequisites (curl, gpg, ca-certificates, wget)'

		case "$PKG_MGR" in
		apt)
			prereq_pkgs=(curl ca-certificates gnupg wget)
			run_as_root "${PKG_MGR_UPDATE[@]}" 2>/dev/null || true
			;;
		dnf | yum) prereq_pkgs=(curl ca-certificates gnupg2 wget) ;;
		pacman) prereq_pkgs=(curl gnupg wget ca-certificates) ;;
		apk) prereq_pkgs=(curl gnupg wget ca-certificates) ;;
		brew) prereq_pkgs=(curl gnupg wget) ;;
		*)
			printf 'ERROR: Cannot install prerequisites without a supported package manager.\n' >&2
			exit 1
			;;
		esac

		if [[ "$NEED_SUDO" -eq 1 ]]; then
			run_as_root "${PKG_MGR_INSTALL[@]}" "${prereq_pkgs[@]}" || true
		else
			"${PKG_MGR_INSTALL[@]}" "${prereq_pkgs[@]}" || true
		fi

		for tool in curl gpg; do
			if ! command_on_path "$tool"; then
				printf 'ERROR: %s is required but could not be installed. Install it manually and retry.\n' "$tool" >&2
				exit 1
			fi
		done
	}

	refresh_session_path() {
		# shellcheck disable=SC1091
		[[ -f "$HOME/.profile" ]] && source "$HOME/.profile" 2>/dev/null || true
		# shellcheck disable=SC1091
		[[ -f "$HOME/.bashrc" ]] && source "$HOME/.bashrc" 2>/dev/null || true

		local extra_path="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/.dotnet"

		if command_on_path go; then
			extra_path="$extra_path:$(go env GOPATH 2>/dev/null)/bin"
		fi

		export PATH="$extra_path:$PATH"
	}

	pkg_field_for_mgr() {
		local apt_pkg=$3 dnf_pkg=$4 pacman_pkg=$5 apk_pkg=$6 brew_pkg=$7
		case "$PKG_MGR" in
		apt) printf '%s' "$apt_pkg" ;;
		dnf | yum) printf '%s' "$dnf_pkg" ;;
		pacman) printf '%s' "$pacman_pkg" ;;
		apk) printf '%s' "$apk_pkg" ;;
		brew) printf '%s' "$brew_pkg" ;;
		esac
	}

	# Attempt a package-manager install without recording a result. Returns 0 on success.
	attempt_pkg_install() {
		local name=$1 pkg_name=$2

		[[ -n "$pkg_name" ]] || return 1

		write_step "$PKG_MGR: $name ($pkg_name)"
		if [[ "$PKG_MGR" == 'apt' && "$NEED_SUDO" -eq 1 ]]; then
			run_as_root "${PKG_MGR_UPDATE[@]}" 2>/dev/null || true
		fi
		if [[ "$NEED_SUDO" -eq 1 ]]; then
			run_as_root "${PKG_MGR_INSTALL[@]}" "$pkg_name"
		else
			"${PKG_MGR_INSTALL[@]}" "$pkg_name"
		fi
	}

	install_microsoft_prod_repo() {
		local deb_url tmp_deb
		deb_url=$(microsoft_prod_deb_url)
		tmp_deb=$(mktemp)
		if curl -fsSL "$deb_url" -o "$tmp_deb" &&
			run_as_root dpkg -i "$tmp_deb" &&
			run_as_root "${PKG_MGR_UPDATE[@]}"; then
			rm -f "$tmp_deb"
			return 0
		fi
		rm -f "$tmp_deb"
		return 1
	}

	install_pkg_name() {
		local tier=$1 binary=$2 name=$3 pkg_name=$4 install_fn=$5

		case "$binary" in
		fd)
			if fd_on_path; then
				add_result "$tier" 'Skipped' "$name already on PATH"
				return 0
			fi
			;;
		python3)
			if python_on_path; then
				add_result "$tier" 'Skipped' "$name already on PATH"
				return 0
			fi
			;;
		bat | tree | pwsh | actionlint | golangci-lint)
			;;
		*)
			if command_on_path "$binary"; then
				add_result "$tier" 'Skipped' "$name already on PATH"
				return 0
			fi
			;;
		esac

		if [[ -n "$install_fn" ]] && declare -f "$install_fn" >/dev/null 2>&1; then
			"$install_fn" "$tier" "$binary" "$name"
			return 0
		fi

		if [[ -z "$pkg_name" ]]; then
			add_result "$tier" 'Failed' "$name - no package mapping for $PKG_MGR"
			return 0
		fi

		if attempt_pkg_install "$name" "$pkg_name"; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name ($PKG_MGR install failed)"
		fi
	}

	# --- Custom installers ---

	install_gh() {
		local tier=$1 name=$3
		write_step "Tier $tier | GitHub CLI repo + $PKG_MGR: $name"
		case "$PKG_MGR" in
		apt)
			if ! run_as_root mkdir -p /etc/apt/keyrings; then
				add_result "$tier" 'Failed' "$name (mkdir keyrings failed)"
				return
			fi
			curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg |
				run_as_root dd of=/etc/apt/keyrings/githubcli-archive-keyring.gpg status=none 2>/dev/null
			run_as_root chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
			echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" |
				run_as_root tee /etc/apt/sources.list.d/github-cli.list >/dev/null
			if run_as_root "${PKG_MGR_UPDATE[@]}" && run_as_root "${PKG_MGR_INSTALL[@]}" gh; then
				add_result "$tier" 'Installed' "$name"
			else
				add_result "$tier" 'Failed' "$name (apt install gh failed)"
			fi
			;;
		dnf | yum)
			run_as_root "${PKG_MGR_INSTALL[@]}" 'https://cli.github.com/packages/rpm/gh-cli-repo.rpm' 2>/dev/null ||
				run_as_root dnf config-manager --add-repo https://cli.github.com/packages/rpm/gh-cli.repo 2>/dev/null ||
				true
			if run_as_root "${PKG_MGR_INSTALL[@]}" gh; then
				add_result "$tier" 'Installed' "$name"
			else
				add_result "$tier" 'Failed' "$name ($PKG_MGR install gh failed)"
			fi
			;;
		*)
			if attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' gh gh github-cli gh gh)"; then
				add_result "$tier" 'Installed' "$name"
			else
				add_result "$tier" 'Failed' "$name ($PKG_MGR install failed)"
			fi
			;;
		esac
	}

	install_fd() {
		local tier=$1 name=$3 detail=''

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' fd-find fd-find fd fd fd)" || true

		if ! fd_on_path && command_on_path fdfind; then
			write_step "Tier $tier | linking fdfind -> fd in ~/.local/bin"
			ensure_command_alias fd fdfind || true
		fi

		if fd_on_path && fd --version >/dev/null 2>&1; then
			if command_on_path fdfind && [[ "$(command -v fd)" == "$HOME/.local/bin/fd" ]]; then
				detail="$name (fdfind symlinked to fd)"
			else
				detail="$name"
			fi
			add_result "$tier" 'Installed' "$detail"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_bat() {
		local tier=$1 name=$3 detail=''

		if command_on_path bat && bat --version >/dev/null 2>&1; then
			add_result "$tier" 'Skipped' "$name already on PATH"
			return
		fi

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' bat bat bat bat bat)" || true

		if ! command_on_path bat && command_on_path batcat; then
			write_step "Tier $tier | linking batcat -> bat in ~/.local/bin"
			ensure_command_alias bat batcat || true
		fi

		if command_on_path bat && bat --version >/dev/null 2>&1; then
			if command_on_path batcat && [[ "$(command -v bat)" == "$HOME/.local/bin/bat" ]]; then
				detail="$name (batcat symlinked to bat)"
			else
				detail="$name"
			fi
			add_result "$tier" 'Installed' "$detail"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_tree() {
		local tier=$1 name=$3

		if tree_version_ok; then
			add_result "$tier" 'Skipped' "$name already on PATH"
			return
		fi

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' tree tree tree tree tree)" || true

		if tree_version_ok; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_pwsh_github_deb() {
		local arch tmpdir release_json tag version asset_url deb_path

		arch=$(linux_release_arch) || return 1
		tmpdir=$(mktemp -d)
		release_json="$tmpdir/release.json"

		if ! github_latest_release_json 'PowerShell/PowerShell' "$release_json"; then
			rm -rf "$tmpdir"
			return 1
		fi

		tag=$(github_release_tag_from_json "$release_json")
		[[ -n "$tag" && "$tag" != *preview* ]] || {
			rm -rf "$tmpdir"
			return 1
		}
		version=${tag#v}
		asset_url=$(github_asset_url_matching "$release_json" "/powershell_${version}(-[0-9]+)?\\.deb_${arch}\\.deb$")
		[[ -n "$asset_url" ]] || {
			rm -rf "$tmpdir"
			return 1
		}

		deb_path="$tmpdir/${asset_url##*/}"
		# PowerShell .deb fallback relies on HTTPS/GitHub release delivery plus final pwsh --version verification.
		if curl -fsSL "$asset_url" -o "$deb_path"; then
			run_as_root dpkg -i "$deb_path" || true
			run_as_root apt-get install -f -y || true
		fi

		rm -rf "$tmpdir"
		pwsh_version_ok
	}

	install_pwsh() {
		local tier=$1 name=$3

		if pwsh_version_ok; then
			add_result "$tier" 'Skipped' "$name already on PATH"
			return
		fi

		case "$PKG_MGR" in
		apt)
			write_step "Tier $tier | Microsoft repo + apt: $name"
			if ! run_as_root apt-get install -y -qq wget apt-transport-https; then
				add_result "$tier" 'Failed' "$name (prerequisites failed)"
				return
			fi
			if install_microsoft_prod_repo && apt_package_has_candidate powershell; then
				write_step "Tier $tier | apt install: $name"
				run_as_root "${PKG_MGR_INSTALL[@]}" powershell || true
			else
				write_step "Tier $tier | GitHub .deb fallback: $name"
				install_pwsh_github_deb || true
			fi
			if pwsh_version_ok; then
				add_result "$tier" 'Installed' "$name"
			else
				add_result "$tier" 'Failed' "$name not found after install"
			fi
			;;
		dnf | yum | pacman | brew)
			attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' powershell powershell powershell '' powershell)" || true
			if pwsh_version_ok; then
				add_result "$tier" 'Installed' "$name"
			else
				add_result "$tier" 'Failed' "$name not found after install"
			fi
			;;
		*)
			add_result "$tier" 'Failed' "$name - PowerShell install not configured for $PKG_MGR"
			;;
		esac
	}

	install_node() {
		local tier=$1 name=$3

		case "$PKG_MGR" in
		apt)
			write_step "Tier $tier | NodeSource LTS + apt: $name"
			if curl -fsSL https://deb.nodesource.com/setup_lts.x | run_as_root bash - &&
				run_as_root "${PKG_MGR_INSTALL[@]}" nodejs; then
				add_result "$tier" 'Installed' "$name"
			else
				add_result "$tier" 'Failed' "$name (NodeSource install failed)"
			fi
			;;
		dnf | yum | pacman | apk | brew)
			if attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' nodejs nodejs nodejs nodejs node)"; then
				add_result "$tier" 'Installed' "$name"
			else
				add_result "$tier" 'Failed' "$name ($PKG_MGR install failed)"
			fi
			;;
		*)
			add_result "$tier" 'Failed' "$name - Node.js install not configured for $PKG_MGR"
			;;
		esac
	}

	install_docker() {
		local tier=$1 name=$3 repo_base codename

		case "$PKG_MGR" in
		apt)
			write_step "Tier $tier | Docker CE repo + apt: $name"
			repo_base=$(docker_apt_repo_base)
			codename=$(docker_apt_codename)
			run_as_root "${PKG_MGR_UPDATE[@]}"
			run_as_root "${PKG_MGR_INSTALL[@]}" ca-certificates curl
			run_as_root install -m 0755 -d /etc/apt/keyrings
			curl -fsSL "${repo_base}/gpg" |
				run_as_root gpg --batch --yes --dearmor -o /etc/apt/keyrings/docker.gpg
			run_as_root chmod a+r /etc/apt/keyrings/docker.gpg
			echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] ${repo_base} ${codename} stable" |
				run_as_root tee /etc/apt/sources.list.d/docker.list >/dev/null
			run_as_root "${PKG_MGR_UPDATE[@]}"
			if run_as_root "${PKG_MGR_INSTALL[@]}" docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin; then
				add_result "$tier" 'Installed' "$name"
			elif run_as_root "${PKG_MGR_INSTALL[@]}" docker.io docker-compose-plugin; then
				add_result "$tier" 'Installed' "$name (docker.io)"
			else
				add_result "$tier" 'Failed' "$name (docker install failed)"
			fi
			;;
		dnf | yum)
			if run_as_root "${PKG_MGR_INSTALL[@]}" docker docker-compose-plugin; then
				add_result "$tier" 'Installed' "$name"
			else
				add_result "$tier" 'Failed' "$name ($PKG_MGR install failed)"
			fi
			;;
		*)
			if attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' docker.io docker-cli docker docker docker)"; then
				add_result "$tier" 'Installed' "$name"
			else
				add_result "$tier" 'Failed' "$name ($PKG_MGR install failed)"
			fi
			;;
		esac
	}

	install_go() {
		local tier=$1 name=$3

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' golang-go golang go go go)" || true

		if ! command_on_path go; then
			write_step "Tier $tier | go.dev tarball: $name"
			local arch go_os_arch go_version go_tgz go_dir
			arch=$(uname -m)
			case "$arch" in
			x86_64) go_os_arch='linux-amd64' ;;
			aarch64 | arm64) go_os_arch='linux-arm64' ;;
			*)
				add_result "$tier" 'Failed' "$name (unsupported arch $arch)"
				return
				;;
			esac
			go_version=$(curl -fsSL 'https://go.dev/VERSION?m=text' | tr -d '[:space:]')
			go_tgz="${go_version}.${go_os_arch}.tar.gz"
			go_dir=$(mktemp -d)
			if curl -fsSL "https://go.dev/dl/${go_tgz}" -o "$go_dir/$go_tgz" &&
				run_as_root rm -rf /usr/local/go &&
				run_as_root tar -C /usr/local -xzf "$go_dir/$go_tgz"; then
				export PATH="/usr/local/go/bin:$PATH"
			fi
			rm -rf "$go_dir"
		fi

		if command_on_path go; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_dotnet() {
		local tier=$1 name=$3 pkg_name

		pkg_name=$(pkg_field_for_mgr '' '' dotnet-sdk-10.0 dotnet-sdk-10.0 dotnet-sdk dotnet-sdk dotnet-sdk)

		if [[ "$PKG_MGR" == 'apt' ]]; then
			write_step "Tier $tier | Microsoft repo + apt: $name (SDK $DOTNET_CHANNEL)"
			install_microsoft_prod_repo || true
			attempt_pkg_install "$name" "$pkg_name" || true
		else
			attempt_pkg_install "$name" "$pkg_name" || true
		fi

		if ! command_on_path dotnet; then
			write_step "Tier $tier | dotnet-install.sh: $name (channel $DOTNET_CHANNEL)"
			if curl -fsSL https://dot.net/v1/dotnet-install.sh | bash -s -- --channel "$DOTNET_CHANNEL"; then
				export PATH="$HOME/.dotnet:$PATH"
			fi
		fi

		if command_on_path dotnet; then
			add_result "$tier" 'Installed' "$name (SDK $DOTNET_CHANNEL)"
		else
			add_result "$tier" 'Failed' "$name (SDK $DOTNET_CHANNEL not found after install)"
		fi
	}

	install_rust() {
		local tier=$1 name=$3

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' cargo cargo rust rust rust)" || true

		if ! command_on_path cargo; then
			write_step "Tier $tier | rustup: $name"
			if curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y; then
				# shellcheck disable=SC1091
				source "$HOME/.cargo/env"
			fi
		fi

		if command_on_path cargo; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_ast_grep() {
		local tier=$1 name=$3

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' ast-grep ast-grep ast-grep ast-grep ast-grep)" || true

		if ! command_on_path sg && command_on_path cargo; then
			write_step "Tier $tier | cargo install: $name"
			cargo install ast-grep --locked || true
		fi

		if command_on_path sg; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_yq() {
		local tier=$1 name=$3

		if yq_is_mikefarah; then
			add_result "$tier" 'Skipped' "$name already on PATH"
			return
		fi

		if [[ "$PKG_MGR" != 'apt' ]]; then
			attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' yq yq yq yq yq)" || true
		fi

		if ! yq_is_mikefarah; then
			write_step "Tier $tier | Mike Farah yq binary: $name"
			local arch yq_bin
			arch=$(uname -m)
			case "$arch" in
			x86_64) yq_bin='yq_linux_amd64' ;;
			aarch64 | arm64) yq_bin='yq_linux_arm64' ;;
			*)
				add_result "$tier" 'Failed' "$name (unsupported arch $arch)"
				return
				;;
			esac
			mkdir -p "$HOME/.local/bin"
			curl -fsSL "https://github.com/mikefarah/yq/releases/latest/download/${yq_bin}" -o "$HOME/.local/bin/yq" &&
				chmod +x "$HOME/.local/bin/yq" || true
			export PATH="$HOME/.local/bin:$PATH"
		fi

		if yq_is_mikefarah; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_pnpm() {
		local tier=$1 name=$3

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' '' pnpm pnpm pnpm pnpm)" || true

		if ! command_on_path pnpm && command_on_path corepack; then
			write_step "Tier $tier | corepack enable: $name"
			run_as_root corepack enable 2>/dev/null || corepack enable || true
			corepack prepare pnpm@latest --activate 2>/dev/null || true
		fi

		if ! command_on_path pnpm && command_on_path npm; then
			write_step "Tier $tier | npm install -g: $name"
			ensure_npm_user_prefix && npm install -g pnpm || true
		fi

		if command_on_path pnpm; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name - Node.js/npm not available or install failed"
		fi
	}

	install_uv() {
		local tier=$1 name=$3

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' '' '' '' '' uv)" || true

		if ! command_on_path uv; then
			write_step "Tier $tier | astral install script: $name"
			curl -LsSf https://astral.sh/uv/install.sh | sh || true
			export PATH="$HOME/.local/bin:$PATH"
		fi

		if command_on_path uv; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_ruff() {
		local tier=$1 name=$3

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' '' ruff ruff ruff ruff)" || true

		if ! command_on_path ruff; then
			write_step "Tier $tier | astral install script: $name"
			curl -LsSf https://astral.sh/ruff/install.sh | sh || true
			export PATH="$HOME/.local/bin:$PATH"
		fi

		if command_on_path ruff; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_shfmt() {
		local tier=$1 name=$3

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' shfmt shfmt shfmt shfmt shfmt)" || true

		if ! command_on_path shfmt && command_on_path go; then
			write_step "Tier $tier | go install: $name"
			go install mvdan.cc/sh/v3/cmd/shfmt@latest || true
			local go_bin
			go_bin="$(go env GOPATH)/bin"
			export PATH="$go_bin:$PATH"
		fi

		if command_on_path shfmt; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_eza() {
		local tier=$1 name=$3

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' eza eza eza eza eza)" || true

		if ! command_on_path eza; then
			write_step "Tier $tier | GitHub release: $name"
			local arch asset tmpdir
			arch=$(uname -m)
			case "$arch" in
			x86_64) asset='eza_x86_64-unknown-linux-gnu.tar.gz' ;;
			aarch64 | arm64) asset='eza_aarch64-unknown-linux-gnu.tar.gz' ;;
			*)
				add_result "$tier" 'Failed' "$name (unsupported arch $arch)"
				return
				;;
			esac
			tmpdir=$(mktemp -d)
			mkdir -p "$HOME/.local/bin"
			if curl -fsSL "https://github.com/eza-community/eza/releases/latest/download/${asset}" -o "$tmpdir/eza.tgz" &&
				tar -xzf "$tmpdir/eza.tgz" -C "$tmpdir" &&
				cp "$tmpdir/eza" "$HOME/.local/bin/eza" &&
				chmod +x "$HOME/.local/bin/eza"; then
				export PATH="$HOME/.local/bin:$PATH"
			fi
			rm -rf "$tmpdir"
		fi

		if command_on_path eza; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_hyperfine() {
		local tier=$1 name=$3

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' hyperfine hyperfine hyperfine hyperfine hyperfine)" || true

		if ! command_on_path hyperfine; then
			write_step "Tier $tier | GitHub release: $name"
			local arch asset tag tmpdir bin_path
			arch=$(uname -m)
			tag=$(curl -fsSL https://api.github.com/repos/sharkdp/hyperfine/releases/latest | jq -r .tag_name)
			if [[ -z "$tag" || "$tag" == 'null' ]]; then
				add_result "$tier" 'Failed' "$name (could not resolve release tag)"
				return
			fi
			case "$arch" in
			x86_64) asset="hyperfine-${tag}-x86_64-unknown-linux-gnu.tar.gz" ;;
			aarch64 | arm64) asset="hyperfine-${tag}-aarch64-unknown-linux-gnu.tar.gz" ;;
			*)
				add_result "$tier" 'Failed' "$name (unsupported arch $arch)"
				return
				;;
			esac
			tmpdir=$(mktemp -d)
			mkdir -p "$HOME/.local/bin"
			if curl -fsSL "https://github.com/sharkdp/hyperfine/releases/download/${tag}/${asset}" -o "$tmpdir/hyperfine.tgz" &&
				tar -xzf "$tmpdir/hyperfine.tgz" -C "$tmpdir"; then
				bin_path=$(find "$tmpdir" -maxdepth 2 -name hyperfine -type f 2>/dev/null | head -n 1)
				if [[ -n "$bin_path" ]] &&
					cp "$bin_path" "$HOME/.local/bin/hyperfine" &&
					chmod +x "$HOME/.local/bin/hyperfine"; then
					export PATH="$HOME/.local/bin:$PATH"
				fi
			fi
			rm -rf "$tmpdir"
		fi

		if command_on_path hyperfine; then
			add_result "$tier" 'Installed' "$name"
		else
			add_result "$tier" 'Failed' "$name not found after install"
		fi
	}

	install_actionlint() {
		local tier=$1 name=$3
		local fallback_error=''

		if actionlint_version_ok; then
			add_result "$tier" 'Skipped' "$name already on PATH"
			return
		fi

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' actionlint actionlint actionlint actionlint actionlint)" || true

		if ! actionlint_version_ok; then
			write_step "Tier $tier | GitHub release: $name"
			local arch asset checksum_asset release_json tag version asset_url checksum_url tmpdir bin_path
			if ! host_is_linux; then
				add_result "$tier" 'Failed' "$name (Linux release fallback not supported on $(uname -s))"
				return
			fi
			arch=$(linux_release_arch) || {
				add_result "$tier" 'Failed' "$name (unsupported arch $(uname -m))"
				return
			}
			tmpdir=$(mktemp -d)
			release_json="$tmpdir/release.json"
			if github_latest_release_json 'rhysd/actionlint' "$release_json"; then
				tag=$(github_release_tag_from_json "$release_json")
				version=${tag#v}
				asset="actionlint_${version}_linux_${arch}.tar.gz"
				checksum_asset="actionlint_${version}_checksums.txt"
				asset_url=$(github_asset_url_exact "$release_json" "$asset")
				checksum_url=$(github_asset_url_exact "$release_json" "$checksum_asset")
				if [[ -z "$tag" ]]; then
					fallback_error='release tag not found'
				elif [[ -z "$asset_url" ]]; then
					fallback_error="asset URL not found for $asset"
				elif [[ -z "$checksum_url" ]]; then
					fallback_error="checksum URL not found for $checksum_asset"
				else
					ensure_user_local_bin_on_path
					if ! curl -fsSL "$asset_url" -o "$tmpdir/$asset"; then
						fallback_error="tarball download failed for $asset"
					elif ! curl -fsSL "$checksum_url" -o "$tmpdir/$checksum_asset"; then
						fallback_error="checksum download failed for $checksum_asset"
					elif ! verify_sha256_checksum "$tmpdir/$asset" "$tmpdir/$checksum_asset" "$asset"; then
						fallback_error='checksum verification failed'
					elif ! tar -xzf "$tmpdir/$asset" -C "$tmpdir"; then
						fallback_error='extraction failed'
					else
						bin_path=$(find "$tmpdir" -maxdepth 2 -name actionlint -type f 2>/dev/null | head -n 1)
						if [[ -n "$bin_path" ]] &&
							cp "$bin_path" "$HOME/.local/bin/actionlint" &&
							chmod +x "$HOME/.local/bin/actionlint"; then
							hash -r 2>/dev/null || true
						else
							fallback_error='copy failed'
						fi
					fi
				fi
			else
				fallback_error='release metadata fetch failed'
			fi
			rm -rf "$tmpdir"
		fi

		if actionlint_version_ok; then
			add_result "$tier" 'Installed' "$name"
		else
			[[ -n "$fallback_error" ]] || fallback_error='verification failed after install'
			add_result "$tier" 'Failed' "$name ($fallback_error)"
		fi
	}

	install_golangci_lint() {
		local tier=$1 name=$3
		local fallback_error=''

		if golangci_lint_version_ok; then
			add_result "$tier" 'Skipped' "$name already on PATH"
			return
		fi

		attempt_pkg_install "$name" "$(pkg_field_for_mgr '' '' golangci-lint golangci-lint golangci-lint golangci-lint golangci-lint)" || true

		if ! golangci_lint_version_ok; then
			write_step "Tier $tier | GitHub release: $name $GOLANGCI_LINT_VERSION"
			local arch asset checksum_asset base_url tmpdir bin_path
			if ! host_is_linux; then
				add_result "$tier" 'Failed' "$name (Linux release fallback not supported on $(uname -s))"
				return
			fi
			arch=$(linux_release_arch) || {
				add_result "$tier" 'Failed' "$name (unsupported arch $(uname -m))"
				return
			}
			asset="golangci-lint-${GOLANGCI_LINT_VERSION}-linux-${arch}.tar.gz"
			checksum_asset="golangci-lint-${GOLANGCI_LINT_VERSION}-checksums.txt"
			base_url="https://github.com/golangci/golangci-lint/releases/download/v${GOLANGCI_LINT_VERSION}"
			tmpdir=$(mktemp -d)
			ensure_user_local_bin_on_path
			if ! curl -fsSL "$base_url/$asset" -o "$tmpdir/$asset"; then
				fallback_error="tarball download failed for $asset"
			elif ! curl -fsSL "$base_url/$checksum_asset" -o "$tmpdir/$checksum_asset"; then
				fallback_error="checksum download failed for $checksum_asset"
			elif ! verify_sha256_checksum "$tmpdir/$asset" "$tmpdir/$checksum_asset" "$asset"; then
				fallback_error='checksum verification failed'
			elif ! tar -xzf "$tmpdir/$asset" -C "$tmpdir"; then
				fallback_error='extraction failed'
			else
				bin_path=$(find "$tmpdir" -maxdepth 3 -name golangci-lint -type f 2>/dev/null | head -n 1)
				if [[ -n "$bin_path" ]] &&
					cp "$bin_path" "$HOME/.local/bin/golangci-lint" &&
					chmod +x "$HOME/.local/bin/golangci-lint"; then
					hash -r 2>/dev/null || true
				else
					fallback_error='copy failed'
				fi
			fi
			rm -rf "$tmpdir"
		fi

		if golangci_lint_version_ok; then
			add_result "$tier" 'Installed' "$name"
		else
			[[ -n "$fallback_error" ]] || fallback_error='verification failed after install'
			add_result "$tier" 'Failed' "$name ($fallback_error)"
		fi
	}

}

test_builtin_tool() {
	local tier=$1 name=$2 binary=$3
	if command_on_path "$binary"; then
		add_result "$tier" 'Skipped' "$name present ($binary)"
	else
		add_result "$tier" 'Failed' "$name not found ($binary) - install via your distro ($PKG_MGR install $binary, etc.)"
	fi
}

test_docker_compose() {
	if ! command_on_path docker; then
		add_result 1 'Failed' 'Docker Compose - docker not on PATH'
		return
	fi
	if docker compose version >/dev/null 2>&1; then
		add_result 1 'Skipped' 'Docker Compose available'
	else
		add_result 1 'Failed' 'Docker Compose not available (docker compose version failed)'
	fi
}

test_npm_bundled() {
	if ! command_on_path node; then
		add_result 1 'Failed' 'npm - Node.js not on PATH'
		return
	fi
	if command_on_path npm; then
		add_result 1 'Skipped' 'npm present (bundled with Node.js)'
	else
		add_result 1 'Failed' 'npm not on PATH after Node.js install'
	fi
}

install_go_tool() {
	local tier=$1 binary=$2 module=$3 display_name=$4
	if command_on_path "$binary"; then
		add_result "$tier" 'Skipped' "$display_name already on PATH"
		return
	fi
	if ! command_on_path go; then
		add_result "$tier" 'Failed' "$display_name - go not found"
		return
	fi
	write_step "Tier $tier | go install: $display_name"
	if go install "$module"; then
		local go_bin
		go_bin="$(go env GOPATH)/bin"
		export PATH="$go_bin:$PATH"
		add_result "$tier" 'Installed' "$display_name"
	else
		add_result "$tier" 'Failed' "$display_name (go install failed)"
	fi
}

npm_global_binary_present() {
	local binary=$1
	command_on_path "$binary" && return 0
	[[ -x "$HOME/.npm-global/bin/$binary" ]] && return 0
	[[ -x "$HOME/.local/bin/$binary" ]] && return 0
	return 1
}

install_npm_global() {
	local tier=$1 package=$2 binary=$3 display_name=$4
	if npm_global_binary_present "$binary"; then
		ensure_user_local_bin_on_path
		if command_on_path "$binary" && "$binary" --version >/dev/null 2>&1; then
			add_result "$tier" 'Skipped' "$display_name already installed"
			return
		fi
	fi
	if ! command_on_path npm; then
		add_result "$tier" 'Failed' "$display_name - npm not found"
		return
	fi
	if ! ensure_npm_user_prefix; then
		add_result "$tier" 'Failed' "$display_name (npm user prefix setup failed)"
		return
	fi
	write_step "Tier $tier | npm install -g: $display_name"
	if npm install -g "$package" &&
		command_on_path "$binary" &&
		"$binary" --version >/dev/null 2>&1; then
		add_result "$tier" 'Installed' "$display_name"
	else
		add_result "$tier" 'Failed' "$display_name (npm install failed)"
	fi
}

playwright_browsers_installed() {
	local pw_dir="${PLAYWRIGHT_BROWSERS_PATH:-${XDG_CACHE_HOME:-$HOME/.cache}/ms-playwright}"
	[[ -d "$pw_dir" ]] || return 1
	compgen -G "$pw_dir/chromium-*" >/dev/null &&
		compgen -G "$pw_dir/firefox-*" >/dev/null &&
		compgen -G "$pw_dir/webkit-*" >/dev/null
}

install_playwright_browsers() {
	local had_browsers=0

	if ! command_on_path npm; then
		add_result 1 'Failed' 'Playwright - npm not found (install Node.js first)'
		return
	fi

	playwright_browsers_installed && had_browsers=1

	write_step 'Tier 1 | npm exec playwright install-deps (host dependencies)'
	if ! run_as_root env "PATH=$PATH" npm exec --yes --package=playwright@latest -- playwright install-deps; then
		add_result 1 'Failed' 'Playwright host dependencies (install-deps failed)'
		return
	fi

	write_step 'Tier 1 | npm exec playwright install (browsers)'
	if ! npm exec --yes --package=playwright@latest -- playwright install; then
		add_result 1 'Failed' 'Playwright browsers (install failed after host dependencies)'
		return
	fi

	if playwright_browsers_installed; then
		if ((had_browsers)); then
			add_result 1 'Skipped' 'Playwright browsers and host dependencies available'
		else
			add_result 1 'Installed' 'Playwright browsers and host dependencies'
		fi
	else
		add_result 1 'Failed' 'Playwright browsers missing after install'
	fi
}

ensure_path_dir() {
	local tier=$1 dir=$2 label=$3
	[[ -n "$dir" && -d "$dir" ]] || return 0
	case ":$PATH:" in
	*":$dir:"*) add_result "$tier" 'Skipped' "$label PATH entry already present" ;;
	*)
		write_step "Adding PATH: $label -> $dir"
		export PATH="$dir:$PATH"
		for rc in "$HOME/.profile" "$HOME/.bashrc"; do
			if [[ -f "$rc" ]] && ! grep -Fq "$dir" "$rc" 2>/dev/null; then
				printf '\n# Added by %s\nexport PATH="%s:$PATH"\n' "$SCRIPT_NAME" "$dir" >>"$rc"
			fi
		done
		add_result "$tier" 'Installed' "$label added to shell PATH"
		;;
	esac
}

ensure_post_install_path_fixes() {
	ensure_path_dir 0 "$HOME/.local/bin" 'user local bin'
	if tier_selected 2; then
		ensure_path_dir 2 "$HOME/.npm-global/bin" 'npm global bin'
		if command_on_path npm; then
			local npm_prefix
			npm_prefix=$(npm config get prefix 2>/dev/null || true)
			if [[ -n "$npm_prefix" && "$npm_prefix" != 'undefined' && -d "$npm_prefix/bin" ]]; then
				ensure_path_dir 2 "$npm_prefix/bin" 'npm prefix bin'
			fi
		fi
	fi
	if tier_selected 3 && command_on_path go; then
		ensure_path_dir 3 "$(go env GOPATH)/bin" 'Go bin'
	fi
	if tier_selected 3 && [[ -d "$HOME/.dotnet" ]]; then
		ensure_path_dir 3 "$HOME/.dotnet" '.NET user install'
	fi
	if tier_selected 3 && [[ -d "$HOME/.cargo/bin" ]]; then
		ensure_path_dir 3 "$HOME/.cargo/bin" 'Cargo bin'
	fi
}

print_summary() {
	local i tier_label
	declare -A counts=()

	printf '\n========== Summary ==========\n'
	for status in "${RESULT_STATUSES[@]}"; do
		counts["$status"]=$((${counts["$status"]:-0} + 1))
	done
	for status in Failed Installed Skipped AlreadyPresent; do
		[[ -n "${counts[$status]:-}" ]] || continue
		printf '%s: %s\n' "$status" "${counts[$status]}"
	done
	printf '\n'
	for i in "${!RESULT_STATUSES[@]}"; do
		if [[ "${RESULT_TIERS[$i]}" == '0' ]]; then
			tier_label='Setup'
		else
			tier_label="T${RESULT_TIERS[$i]}"
		fi
		printf '  [%s] [%s] %s\n' "$tier_label" "${RESULT_STATUSES[$i]}" "${RESULT_DETAILS[$i]}"
	done
}

# --- Main ---

main() {
	resolve_selected_tiers

	printf 'LLM-friendly dev tooling (Linux)\n'
	printf 'Installing tiers: %s\n' "$(format_selected_tiers)"
	printf 'Pattern: LLM/llm_friendly_local_dev_tooling.md\n'
	printf 'Started: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"

	if ! detect_pkg_mgr; then
		printf 'ERROR: No supported package manager found (apt, dnf, yum, pacman, apk, brew).\n' >&2
		exit 1
	fi
	printf 'Package manager: %s\n' "$PKG_MGR"

	load_os_release
	if [[ "$PKG_MGR" == 'apt' ]]; then
		printf 'OS: %s %s (%s)\n' "${OS_ID:-unknown}" "${OS_VERSION_ID:-}" "${OS_VERSION_CODENAME:-}"
	fi

	if [[ "$NEED_SUDO" -eq 1 ]] && [[ "$EUID" -ne 0 ]] && ! command_on_path sudo; then
		printf 'WARNING: sudo not found; system package installs may fail.\n' >&2
	fi

	ensure_prerequisites
	refresh_session_path

	write_step 'Pre-flight: already on PATH'
	local row tier binary name apt_pkg dnf_pkg pacman_pkg apk_pkg brew_pkg install_fn pkg_name
	for row in "${PACKAGE_ROWS[@]}"; do
		IFS='|' read -r tier binary name apt_pkg dnf_pkg pacman_pkg apk_pkg brew_pkg install_fn <<<"$row"
		tier_selected "$tier" || continue
		case "$binary" in
		fd) fd_on_path && printf '  [on PATH] fd\n' ;;
		python3) python_on_path && printf '  [on PATH] python3\n' ;;
		*) command_on_path "$binary" && printf '  [on PATH] %s\n' "$binary" ;;
		esac
	done
	tier_selected 1 && command_on_path npm && printf '  [on PATH] npm\n'
	tier_selected 2 && command_on_path markdownlint && printf '  [on PATH] markdownlint\n'
	tier_selected 2 && command_on_path ruff && printf '  [on PATH] ruff\n'
	tier_selected 2 && command_on_path curl && printf '  [on PATH] curl\n'
	tier_selected 3 && command_on_path staticcheck && printf '  [on PATH] staticcheck\n'
	tier_selected 3 && command_on_path dlv && printf '  [on PATH] dlv\n'

	for row in "${PACKAGE_ROWS[@]}"; do
		IFS='|' read -r tier binary name apt_pkg dnf_pkg pacman_pkg apk_pkg brew_pkg install_fn <<<"$row"
		tier_selected "$tier" || continue
		pkg_name=$(pkg_field_for_mgr "$tier" "$binary" "$apt_pkg" "$dnf_pkg" "$pacman_pkg" "$apk_pkg" "$brew_pkg")
		install_pkg_name "$tier" "$binary" "$name" "$pkg_name" "$install_fn"
	done

	local builtin_name builtin_binary
	for row in "${BUILTIN_ROWS[@]}"; do
		IFS='|' read -r tier builtin_name builtin_binary <<<"$row"
		tier_selected "$tier" || continue
		test_builtin_tool "$tier" "$builtin_name" "$builtin_binary"
	done

	if tier_selected 1; then
		test_npm_bundled
		test_docker_compose
		install_playwright_browsers
	fi

	if tier_selected 3; then
		install_go_tool 3 staticcheck 'honnef.co/go/tools/cmd/staticcheck@latest' 'staticcheck'
		install_go_tool 3 dlv 'github.com/go-delve/delve/cmd/dlv@latest' 'Delve (dlv)'
	fi

	ensure_post_install_path_fixes
	refresh_session_path

	tier_selected 2 && install_npm_global 2 markdownlint-cli markdownlint 'markdownlint-cli'

	print_summary

	printf '\nDone. Open a NEW terminal and verify with:\n'
	print_verification_commands
	print_agent_preamble

	local failed=0
	for status in "${RESULT_STATUSES[@]}"; do
		[[ "$status" == 'Failed' ]] && failed=$((failed + 1))
	done
	[[ "$failed" -gt 0 ]] && exit 1
	exit 0
}

parse_script_args "$@"
main
