#Requires -Version 5.1
<#
.SYNOPSIS
  One-shot Windows installer for LLM-friendly local dev tooling.

.DESCRIPTION
  Idempotent installer aligned with LLM/llm_friendly_local_dev_tooling.md.

  - winget: Tier 1, Tier 2, and Tier 3 CLI tools (skips when binary already on PATH)
  - go install: staticcheck, Delve (dlv)
  - npm install -g: markdownlint-cli
  - npx playwright install: Playwright browsers (after Node.js is available)

  Built-in Windows tools (curl.exe, tree) are verified only - not installed via winget.

  Run from an elevated PowerShell if winget prompts for admin.
  Open a NEW terminal after completion so PATH updates apply.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\install_llm_dev_tooling_winget.ps1

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\install_llm_dev_tooling_winget.ps1 -Tiers '1, 2'
#>

[CmdletBinding()]
param(
    [string]$Tiers,
    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

$WingetArgs = @(
    'install'
    '--exact'
    '--disable-interactivity'
    '--accept-package-agreements'
    '--accept-source-agreements'
)

# Tier, winget Id, display name, command used for skip-if-present
$WingetPackages = @(
    # Tier 1 - Essential
    @{ Tier = 1; Id = 'Git.Git';                         Name = 'Git';                    Binary = 'git' }
    @{ Tier = 1; Id = 'GitHub.cli';                      Name = 'GitHub CLI (gh)';       Binary = 'gh' }
    @{ Tier = 1; Id = 'BurntSushi.ripgrep.MSVC';         Name = 'ripgrep (rg)';          Binary = 'rg' }
    @{ Tier = 1; Id = 'sharkdp.fd';                      Name = 'fd';                    Binary = 'fd' }
    @{ Tier = 1; Id = 'jqlang.jq';                       Name = 'jq';                    Binary = 'jq' }
    @{ Tier = 1; Id = 'Microsoft.PowerShell';            Name = 'PowerShell 7 (pwsh)';   Binary = 'pwsh' }
    @{ Tier = 1; Id = 'Python.Python.3.14';              Name = 'Python';                Binary = 'python' }
    @{ Tier = 1; Id = 'OpenJS.NodeJS.LTS';               Name = 'Node.js';               Binary = 'node' }
    @{ Tier = 1; Id = 'Docker.DockerDesktop';            Name = 'Docker Desktop';        Binary = 'docker' }

    # Tier 2 - High ROI
    @{ Tier = 2; Id = 'ast-grep.ast-grep';               Name = 'ast-grep (sg)';         Binary = 'sg' }
    @{ Tier = 2; Id = 'MikeFarah.yq';                    Name = 'yq';                    Binary = 'yq' }
    @{ Tier = 2; Id = 'sharkdp.bat';                     Name = 'bat';                   Binary = 'bat' }
    @{ Tier = 2; Id = 'junegunn.fzf';                    Name = 'fzf';                   Binary = 'fzf' }
    @{ Tier = 2; Id = 'sharkdp.hyperfine';               Name = 'hyperfine';             Binary = 'hyperfine' }
    @{ Tier = 2; Id = 'Casey.Just';                      Name = 'just';                  Binary = 'just' }
    @{ Tier = 2; Id = 'ezwinports.make';                 Name = 'make (ezwinports)';     Binary = 'make' }
    @{ Tier = 2; Id = 'pnpm.pnpm';                       Name = 'pnpm';                  Binary = 'pnpm' }
    @{ Tier = 2; Id = 'astral-sh.uv';                    Name = 'uv';                    Binary = 'uv' }
    @{ Tier = 2; Id = 'astral-sh.ruff';                  Name = 'Ruff';                  Binary = 'ruff' }
    @{ Tier = 2; Id = 'koalaman.shellcheck';             Name = 'shellcheck';            Binary = 'shellcheck' }
    @{ Tier = 2; Id = 'mvdan.shfmt';                     Name = 'shfmt';                 Binary = 'shfmt' }
    @{ Tier = 2; Id = 'rhysd.actionlint';                Name = 'actionlint';            Binary = 'actionlint' }

    # Tier 3 - Stack-specific
    @{ Tier = 3; Id = 'SQLite.SQLite';                   Name = 'sqlite3';               Binary = 'sqlite3' }
    @{ Tier = 3; Id = 'GoLang.Go';                       Name = 'Go';                    Binary = 'go' }
    @{ Tier = 3; Id = 'Microsoft.DotNet.SDK.10';         Name = '.NET SDK';              Binary = 'dotnet' }
    @{ Tier = 3; Id = 'Rustlang.Rust.MSVC';             Name = 'Rust (cargo)';          Binary = 'cargo' }
    @{ Tier = 3; Id = 'Microsoft.OpenJDK.21';            Name = 'Java (OpenJDK)';        Binary = 'java' }
    @{ Tier = 3; Id = 'GolangCI.golangci-lint';          Name = 'golangci-lint';        Binary = 'golangci-lint' }
    @{ Tier = 3; Id = 'eza-community.eza';               Name = 'eza';                   Binary = 'eza' }
)

# Windows built-ins - verify only (Tier 2 in the guide)
$BuiltinTools = @(
    @{ Tier = 2; Name = 'curl';           Binary = 'curl.exe' }
    @{ Tier = 2; Name = 'tree';           Binary = 'tree' }
)

function Write-TierMenu {
    Write-Host ''
    Write-Host 'Tiers:'
    Write-Host '  1 - Essential (git, rg, python, node, docker, Playwright, ...)'
    Write-Host '  2 - High ROI (sg, yq, linters, just, uv, ...)'
    Write-Host '  3 - Stack-specific (go, dotnet, rust, java, sqlite3, ...)'
    Write-Host ''
}

function Resolve-SelectedTiers {
    param([string]$Raw)

    $normalized = $Raw -replace ',', ' '
    $tokens = $normalized -split '\s+' | Where-Object { $_ }
    if (-not $tokens -or $tokens.Count -eq 0) {
        throw 'Select at least one tier.'
    }

    $selected = [System.Collections.Generic.List[int]]::new()
    foreach ($token in $tokens) {
        if ($token -notin @('1', '2', '3')) {
            throw "Invalid tier: $token (use 1, 2, and/or 3)"
        }
        $value = [int]$token
        if (-not $selected.Contains($value)) {
            $null = $selected.Add($value)
        }
    }

    return ,@($selected.ToArray() | Sort-Object)
}

function Test-TierSelected {
    param(
        [int[]]$Selected,
        [int]$Tier
    )
    return $Selected -contains $Tier
}

function Write-VerificationCommands {
    param([int[]]$SelectedTiers)

    if (Test-TierSelected -Selected $SelectedTiers -Tier 1) {
        Write-Host '  git --version; gh --version; rg --version; fd --version; jq --version'
        Write-Host '  pwsh --version; python --version; node --version; npm --version'
        Write-Host '  docker --version; docker compose version'
        Write-Host '  npx playwright --version'
    }
    if (Test-TierSelected -Selected $SelectedTiers -Tier 2) {
        Write-Host '  sg --version; yq --version; curl.exe --version; bat --version; fzf --version; hyperfine --version'
        Write-Host '  just --version; make --version; pnpm --version; uv --version; ruff --version'
        Write-Host '  shellcheck --version; shfmt --version; actionlint --version'
        Write-Host '  markdownlint --version'
    }
    if (Test-TierSelected -Selected $SelectedTiers -Tier 3) {
        Write-Host '  sqlite3 --version'
        Write-Host '  go version; dotnet --version; cargo --version; java -version'
        Write-Host '  golangci-lint --version; staticcheck -version; dlv version; eza --version'
    }
}

function Test-PreambleToolOnPath {
    param([string]$Tool)

    switch ($Tool) {
        'playwright'       { return (Test-PlaywrightBrowsersInstalled) }
        'docker compose'   {
            if (-not (Test-CommandOnPath 'docker')) { return $false }
            docker compose version 2>$null | Out-Null
            return ($LASTEXITCODE -eq 0)
        }
        'markdownlint'     { return (Test-NpmGlobalBinary -Binary 'markdownlint') }
        'curl'             { return (Test-CommandOnPath 'curl.exe') }
        default            { return (Test-CommandOnPath $Tool) }
    }
}

function Get-PreambleTools {
    param([int[]]$SelectedTiers)

    $tools = [System.Collections.Generic.List[string]]::new()

    if (Test-TierSelected -Selected $SelectedTiers -Tier 1) {
        foreach ($tool in @('git', 'gh', 'rg', 'fd', 'jq', 'pwsh', 'python', 'node', 'npm', 'docker')) {
            if (Test-PreambleToolOnPath -Tool $tool) { $null = $tools.Add($tool) }
        }
        if (Test-PreambleToolOnPath -Tool 'docker compose') { $null = $tools.Add('docker compose') }
        if (Test-PreambleToolOnPath -Tool 'playwright') { $null = $tools.Add('Playwright') }
    }
    if (Test-TierSelected -Selected $SelectedTiers -Tier 2) {
        foreach ($tool in @('sg', 'yq', 'bat', 'fzf', 'hyperfine', 'just', 'make', 'pnpm', 'uv', 'ruff', 'shellcheck', 'shfmt', 'actionlint', 'markdownlint')) {
            if (Test-PreambleToolOnPath -Tool $tool) { $null = $tools.Add($tool) }
        }
        if (Test-PreambleToolOnPath -Tool 'curl') { $null = $tools.Add('curl.exe') }
        if (Test-PreambleToolOnPath -Tool 'tree') { $null = $tools.Add('tree') }
    }
    if (Test-TierSelected -Selected $SelectedTiers -Tier 3) {
        foreach ($tool in @('sqlite3', 'go', 'dotnet', 'cargo', 'java', 'golangci-lint', 'staticcheck', 'dlv', 'eza')) {
            if (Test-PreambleToolOnPath -Tool $tool) { $null = $tools.Add($tool) }
        }
    }

    return ,@($tools.ToArray())
}

function Write-AgentPreamble {
    param([int[]]$SelectedTiers)

    $tools = Get-PreambleTools -SelectedTiers $SelectedTiers

    Write-Host ''
    Write-Host 'Sample agent preamble (copy and paste):' -ForegroundColor Yellow
    Write-Host ''

    if ($tools.Count -eq 0) {
        Write-Host 'No installed CLIs from the selected tiers are on PATH yet. Open a new terminal and re-run verification.'
        return
    }

    $listed = ($tools | ForEach-Object { "``$_``" }) -join ', '
    Write-Host ('Standard dev CLIs are installed and on PATH (' + $listed + '). Use them to search, inspect, test, and verify - do not guess or assume tools are unavailable.')
}

function Test-InteractivePrompt {
    if ($env:CI) { return $false }
    try {
        return (-not [Console]::IsInputRedirected) -and (-not [Console]::IsOutputRedirected)
    }
    catch {
        return $Host.Name -eq 'ConsoleHost'
    }
}

function Get-TierSelection {
    param([string]$FromFlag)

    $raw = $FromFlag
    if (-not $raw) {
        $raw = $env:LLM_DEV_TOOLING_TIERS
    }

    if (-not $raw -and (Test-InteractivePrompt)) {
        Write-TierMenu
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            $reply = Read-Host 'Tiers to install [1,2,3]'
            if (-not $reply) { $reply = '1,2,3' }
            try {
                return (Resolve-SelectedTiers -Raw $reply)
            }
            catch {
                Write-Warning $_.Exception.Message
            }
        }
        throw 'Too many invalid tier selections.'
    }

    if (-not $raw) { $raw = '1,2,3' }
    return (Resolve-SelectedTiers -Raw $raw)
}

function Initialize-SessionPath {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
                [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Test-CommandOnPath {
    param([string]$Name)
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

function Test-NpmGlobalBinary {
    param([string]$Binary)

    if (Test-CommandOnPath $Binary) { return $true }

    $npmDir = Join-Path $env:APPDATA 'npm'
    foreach ($name in @("$Binary.cmd", "$Binary.ps1", $Binary)) {
        if (Test-Path (Join-Path $npmDir $name)) { return $true }
    }
    return $false
}

function Test-PlaywrightBrowsersInstalled {
    $pwDir = Join-Path $env:LOCALAPPDATA 'ms-playwright'
    if (-not (Test-Path $pwDir)) { return $false }

    $hasChromium = @(Get-ChildItem -Path $pwDir -Directory -Filter 'chromium-*' -ErrorAction SilentlyContinue).Count -gt 0
    $hasFirefox  = @(Get-ChildItem -Path $pwDir -Directory -Filter 'firefox-*' -ErrorAction SilentlyContinue).Count -gt 0
    $hasWebkit   = @(Get-ChildItem -Path $pwDir -Directory -Filter 'webkit-*' -ErrorAction SilentlyContinue).Count -gt 0
    return ($hasChromium -and $hasFirefox -and $hasWebkit)
}

function Write-Step {
    param([string]$Message)
    Write-Host ''
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function New-InstallResult {
    param(
        [int]$Tier,
        [string]$Status,
        [string]$Detail
    )
    [PSCustomObject]@{
        Tier   = $Tier
        Status = $Status
        Detail = $Detail
    }
}

function Add-InstallResult {
    param(
        [System.Collections.Generic.List[object]]$List,
        [int]$Tier,
        [string]$Status,
        [string]$Detail
    )
    $null = $List.Add((New-InstallResult -Tier $Tier -Status $Status -Detail $Detail))
}

function Test-WingetNoiseLine {
    param([string]$Line)

    if ([string]::IsNullOrWhiteSpace($Line)) { return $true }

    $trimmed = $Line.Trim()
    if ($trimmed -match '^[\-\\/|]$') { return $true }

    # Download / percent progress lines.
    if ($trimmed -match '\d+\s*(KB|MB)\s*/\s*\d+\.?\d*\s*(KB|MB)\s*$') { return $true }
    if ($trimmed -match '\d+\s*%\s*$' -and $trimmed -notmatch '[A-Za-z]{4,}') { return $true }

    # Lines with no ASCII letters or digits (spinner/progress glyph only).
    if ($trimmed -notmatch '[A-Za-z0-9]') { return $true }

    return $false
}

function Invoke-WingetInstall {
    param([string[]]$ArgumentList)

    $output = & winget @($ArgumentList + @('--no-progress')) 2>&1
    $code = $LASTEXITCODE
    $text = ($output | ForEach-Object { [string]$_ }) -join "`n"

    if ($code -eq -1978335230 -and $text -match '--no-progress') {
        $output = & winget @ArgumentList 2>&1
        $code = $LASTEXITCODE
        $text = ($output | ForEach-Object { [string]$_ }) -join "`n"
    }

    foreach ($line in ($text -split "`n")) {
        if (Test-WingetNoiseLine -Line $line) { continue }
        Write-Host "  $line"
    }

    return $code
}

function Install-WingetPackage {
    param(
        [int]$Tier,
        [string]$Id,
        [string]$Name,
        [string]$Binary
    )

    if ($Binary -and (Test-CommandOnPath $Binary)) {
        return (New-InstallResult -Tier $Tier -Status 'Skipped' -Detail "$Name already on PATH")
    }

    Write-Step "Tier $Tier | winget: $Name ($Id)"
    Write-Host '  Using plain winget output (progress bars hidden for legacy consoles).' -ForegroundColor DarkGray
    $code = Invoke-WingetInstall -ArgumentList (@($WingetArgs + @('--id', $Id)))
    switch ($code) {
        0           { return (New-InstallResult -Tier $Tier -Status 'Installed' -Detail $Name) }
        -1978335189 { return (New-InstallResult -Tier $Tier -Status 'AlreadyPresent' -Detail $Name) }
        -1978335188 { return (New-InstallResult -Tier $Tier -Status 'AlreadyPresent' -Detail $Name) }
        default     { return (New-InstallResult -Tier $Tier -Status 'Failed' -Detail "$Name (exit $code)") }
    }
}

function Test-BuiltinTool {
    param(
        [int]$Tier,
        [string]$Name,
        [string]$Binary
    )

    if (Test-CommandOnPath $Binary) {
        return (New-InstallResult -Tier $Tier -Status 'Skipped' -Detail "$Name present ($Binary)")
    }
    return (New-InstallResult -Tier $Tier -Status 'Failed' -Detail "$Name not found ($Binary)")
}

function Test-DockerCompose {
    if (-not (Test-CommandOnPath 'docker')) {
        return (New-InstallResult -Tier 1 -Status 'Failed' -Detail 'Docker Compose - docker not on PATH')
    }

    & docker compose version 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) {
        return (New-InstallResult -Tier 1 -Status 'Skipped' -Detail 'Docker Compose available')
    }
    return (New-InstallResult -Tier 1 -Status 'Failed' -Detail 'Docker Compose not available (docker compose version failed)')
}

function Test-NpmBundled {
    if (-not (Test-CommandOnPath 'node')) {
        return (New-InstallResult -Tier 1 -Status 'Failed' -Detail 'npm - Node.js not on PATH')
    }
    if (Test-CommandOnPath 'npm') {
        return (New-InstallResult -Tier 1 -Status 'Skipped' -Detail 'npm present (bundled with Node.js)')
    }
    return (New-InstallResult -Tier 1 -Status 'Failed' -Detail 'npm not on PATH after Node.js install')
}

function Install-GoTool {
    param(
        [int]$Tier = 3,
        [string]$Module,
        [string]$Binary,
        [string]$DisplayName
    )

    if (Test-CommandOnPath $Binary) {
        return (New-InstallResult -Tier $Tier -Status 'Skipped' -Detail "$DisplayName already on PATH")
    }

    if (-not (Test-CommandOnPath 'go')) {
        return (New-InstallResult -Tier $Tier -Status 'Failed' -Detail "$DisplayName - go not found")
    }

    Write-Step "Tier $Tier | go install: $DisplayName"
    & go install $Module 2>&1 | Out-Host
    if ($LASTEXITCODE -eq 0) {
        return (New-InstallResult -Tier $Tier -Status 'Installed' -Detail $DisplayName)
    }
    return (New-InstallResult -Tier $Tier -Status 'Failed' -Detail "$DisplayName (go install exit $LASTEXITCODE)")
}

function Install-NpmGlobal {
    param(
        [string]$Package,
        [string]$Binary,
        [string]$DisplayName
    )

    if (Test-NpmGlobalBinary -Binary $Binary) {
        return (New-InstallResult -Tier 2 -Status 'Skipped' -Detail "$DisplayName already installed")
    }

    if (-not (Test-CommandOnPath 'npm')) {
        return (New-InstallResult -Tier 2 -Status 'Failed' -Detail "$DisplayName - npm not found")
    }

    Write-Step "Tier 2 | npm install -g: $DisplayName"
    & npm install -g $Package 2>&1 | Out-Host
    if ($LASTEXITCODE -eq 0) {
        return (New-InstallResult -Tier 2 -Status 'Installed' -Detail $DisplayName)
    }
    return (New-InstallResult -Tier 2 -Status 'Failed' -Detail "$DisplayName (npm exit $LASTEXITCODE)")
}

function Install-PlaywrightBrowsers {
    if (-not (Test-CommandOnPath 'npx')) {
        return (New-InstallResult -Tier 1 -Status 'Failed' -Detail 'Playwright - npx not found (install Node.js first)')
    }

    if (Test-PlaywrightBrowsersInstalled) {
        return (New-InstallResult -Tier 1 -Status 'Skipped' -Detail 'Playwright browsers already installed')
    }

    Write-Step 'Tier 1 | npx playwright install --no-progress (browsers)'
    Write-Host '  Using --no-progress avoids garbled Unicode bars in Windows PowerShell 5.x.' -ForegroundColor DarkGray

    # Do not pipe: Playwright uses Unicode block progress bars that mangle via 2>&1 | Out-Host.
    & npx --yes playwright install --no-progress
    if ($LASTEXITCODE -eq 0) {
        return (New-InstallResult -Tier 1 -Status 'Installed' -Detail 'Playwright browsers')
    }
    return (New-InstallResult -Tier 1 -Status 'Failed' -Detail "Playwright browsers (exit $LASTEXITCODE)")
}

function Ensure-UserPathDirectory {
    param(
        [System.Collections.Generic.List[object]]$List,
        [int]$Tier,
        [string]$Dir,
        [string]$Label
    )

    if (-not $Dir -or -not (Test-Path $Dir)) {
        return
    }

    $Dir = $Dir.TrimEnd('\')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($userPath -split ';' | Where-Object { $_ -ne '' } | ForEach-Object { $_.TrimEnd('\') })
    if ($parts -contains $Dir) {
        $null = $List.Add((New-InstallResult -Tier $Tier -Status 'Skipped' -Detail "$Label PATH entry already present"))
        return
    }

    Write-Step "Adding user PATH: $Label -> $Dir"
    $newPath = if ($userPath) { "$userPath;$Dir" } else { $Dir }
    [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
    $env:Path = "$env:Path;$Dir"
    $null = $List.Add((New-InstallResult -Tier $Tier -Status 'Installed' -Detail "$Label added to user PATH"))
}

function Ensure-PostInstallPathFixes {
    param(
        [System.Collections.Generic.List[object]]$List,
        [int[]]$SelectedTiers
    )

    if (Test-TierSelected -Selected $SelectedTiers -Tier 2) {
        $npmDir = Join-Path $env:APPDATA 'npm'
        Ensure-UserPathDirectory -List $List -Tier 2 -Dir $npmDir -Label 'npm global bin (markdownlint)'
    }

    if (Test-TierSelected -Selected $SelectedTiers -Tier 1) {
        $wingetPackages = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
        if (Test-Path $wingetPackages) {
            foreach ($pair in @(
                    @{ Binary = 'fd.exe';  Label = 'fd (winget package dir)' }
                    @{ Binary = 'jq.exe';  Label = 'jq (winget package dir)' }
                )) {
                if (Test-CommandOnPath ($pair.Binary -replace '\.exe$', '')) { continue }
                $hit = Get-ChildItem -Path $wingetPackages -Filter $pair.Binary -Recurse -ErrorAction SilentlyContinue |
                    Select-Object -First 1
                if ($hit) {
                    Ensure-UserPathDirectory -List $List -Tier 1 -Dir (Split-Path $hit.FullName -Parent) -Label $pair.Label
                }
            }
        }
    }
}

function Ensure-GoBinOnUserPath {
    if (-not (Test-CommandOnPath 'go')) { return }

    $goBin = Join-Path ((& go env GOPATH 2>$null | Select-Object -Last 1).Trim()) 'bin'
    if (-not $goBin -or -not (Test-Path $goBin)) { return }

    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = $userPath -split ';' | Where-Object { $_ -ne '' }
    if ($parts -contains $goBin) { return }

    Write-Step "Adding Go bin to user PATH: $goBin"
    $newPath = if ($userPath) { "$userPath;$goBin" } else { $goBin }
    [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
    $env:Path = "$env:Path;$goBin"
}

# --- Main ---

if ($Help) {
    Write-Host @"
Usage: .\install_llm_dev_tooling_winget.ps1 [-Tiers LIST] [-Help]

  -Tiers LIST   Comma- or space-separated tiers to install (1, 2, 3)

Environment:
  LLM_DEV_TOOLING_TIERS   Same format as -Tiers (used when flag is omitted)

When the console is interactive and no tiers are specified, a prompt is shown.
Default tiers (non-interactive or empty reply): 1,2,3
"@
    exit 0
}

try {
    $selectedTiers = Get-TierSelection -FromFlag $Tiers
}
catch {
    Write-Error $_.Exception.Message
    exit 1
}

$tierLabel = ($selectedTiers -join ', ')
Write-Host 'LLM-friendly dev tooling (winget)' -ForegroundColor Yellow
Write-Host "Installing tiers: $tierLabel"
Write-Host "Pattern: LLM/llm_friendly_local_dev_tooling.md"
Write-Host "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"

if (-not (Test-CommandOnPath 'winget')) {
    Write-Error 'winget is not on PATH. Install App Installer from the Microsoft Store, then retry.'
    exit 1
}

Initialize-SessionPath

Write-Step 'Pre-flight: already on PATH'
$allBins = @(
    $WingetPackages | Where-Object { Test-TierSelected -Selected $selectedTiers -Tier $_.Tier } | ForEach-Object { $_.Binary }
) + @(
    $BuiltinTools | Where-Object { Test-TierSelected -Selected $selectedTiers -Tier $_.Tier } | ForEach-Object { $_.Binary }
)
if (Test-TierSelected -Selected $selectedTiers -Tier 1) { $allBins += 'npm' }
if (Test-TierSelected -Selected $selectedTiers -Tier 2) { $allBins += @('markdownlint', 'ruff') }
if (Test-TierSelected -Selected $selectedTiers -Tier 3) { $allBins += @('staticcheck', 'dlv') }
foreach ($bin in ($allBins | Sort-Object -Unique)) {
    if (Test-CommandOnPath $bin) {
        Write-Host "  [on PATH] $bin" -ForegroundColor DarkGray
    }
}

$results = [System.Collections.Generic.List[object]]::new()

foreach ($pkg in ($WingetPackages | Where-Object { Test-TierSelected -Selected $selectedTiers -Tier $_.Tier })) {
    $null = $results.Add((Install-WingetPackage -Tier $pkg.Tier -Id $pkg.Id -Name $pkg.Name -Binary $pkg.Binary))
}

foreach ($tool in ($BuiltinTools | Where-Object { Test-TierSelected -Selected $selectedTiers -Tier $_.Tier })) {
    $null = $results.Add((Test-BuiltinTool -Tier $tool.Tier -Name $tool.Name -Binary $tool.Binary))
}

if (Test-TierSelected -Selected $selectedTiers -Tier 1) {
    $null = $results.Add((Test-NpmBundled))
    $null = $results.Add((Test-DockerCompose))
    $null = $results.Add((Install-PlaywrightBrowsers))
}

if (Test-TierSelected -Selected $selectedTiers -Tier 3) {
    $null = $results.Add((Install-GoTool -Module 'honnef.co/go/tools/cmd/staticcheck@latest' -Binary 'staticcheck' -DisplayName 'staticcheck'))
    $null = $results.Add((Install-GoTool -Module 'github.com/go-delve/delve/cmd/dlv@latest' -Binary 'dlv' -DisplayName 'Delve (dlv)'))
    Ensure-GoBinOnUserPath
}

Ensure-PostInstallPathFixes -List $results -SelectedTiers $selectedTiers
Initialize-SessionPath

if (Test-TierSelected -Selected $selectedTiers -Tier 2) {
    $null = $results.Add((Install-NpmGlobal -Package 'markdownlint-cli' -Binary 'markdownlint' -DisplayName 'markdownlint-cli'))
}

Write-Host ''
Write-Host '========== Summary ==========' -ForegroundColor Yellow
foreach ($group in ($results | Group-Object -Property Status | Sort-Object Name)) {
    $color = if ($group.Name -eq 'Failed') { 'Red' } elseif ($group.Name -eq 'Skipped' -or $group.Name -eq 'AlreadyPresent') { 'DarkYellow' } else { 'Green' }
    Write-Host "$($group.Name): $($group.Count)" -ForegroundColor $color
}
Write-Host ''
foreach ($r in $results) {
    if ($null -eq $r -or -not ($r.PSObject.Properties.Name -contains 'Status')) {
        Write-Host '  [Warning] Unexpected result entry (ignored)' -ForegroundColor DarkYellow
        continue
    }
    $color = switch ($r.Status) {
        'Failed'          { 'Red' }
        'Skipped'         { 'DarkGray' }
        'AlreadyPresent'  { 'DarkYellow' }
        default           { 'Green' }
    }
    Write-Host "  [T$($r.Tier)] [$($r.Status)] $($r.Detail)" -ForegroundColor $color
}

Write-Host ''
Write-Host 'Done. Open a NEW terminal and verify with:' -ForegroundColor Yellow
Write-VerificationCommands -SelectedTiers $selectedTiers
Write-AgentPreamble -SelectedTiers $selectedTiers

$failed = @($results | Where-Object { $_ -and $_.Status -eq 'Failed' })
if ($failed.Count -gt 0) { exit 1 }
exit 0
