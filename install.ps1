# install.ps1 - one-command setup for Agents-Fallback (Windows PowerShell 5.1+ / pwsh 7+).
# What it does:
#   1. Checks PowerShell version and that the codex CLI is installed.
#   2. Creates the Codex account folders (default ~\.codex_accounts\acct1..4).
#   3. Walks you through `codex login` once per account (REQUIRED, at least one).
#   4. Creates empty key files for Gemini / Nvidia / OpenRouter (OPTIONAL).
#   5. Tells you to run doctor.ps1, which tests every provider one by one.
# Re-run any time; it skips accounts that are already logged in.
# Usage:
#   powershell -ExecutionPolicy Bypass -File .\install.ps1
#   powershell -ExecutionPolicy Bypass -File .\install.ps1 -Accounts 2      # only 2 Codex accounts
param(
  [switch]$SkipCodexLogin,
  [int]$Accounts = 0
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$cfgPath = Join-Path $root 'fallback.config.json'
Import-Module (Join-Path $root 'lib/FallbackCommon.psm1') -Force
Initialize-FallbackEncoding
Write-Host "== Agents-Fallback install ==" -ForegroundColor Cyan

# 1. Prerequisites
if ($PSVersionTable.PSVersion.Major -lt 5) { throw "PowerShell 5+ required. You have $($PSVersionTable.PSVersion)." }
$codex = Get-Command codex -ErrorAction SilentlyContinue
if ($codex) { Write-Host "[ok] codex CLI found: $($codex.Source)" -ForegroundColor Green }
else {
  Write-Host "[!!] codex CLI not found. Install it first:  npm i -g @openai/codex   (needs Node.js from nodejs.org)" -ForegroundColor Red
  Write-Host "     Then open a NEW PowerShell window and run install.ps1 again." -ForegroundColor Red
}
$cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json

# Optional: change how many Codex accounts you use (writes acct1..N into the config).
if ($Accounts -gt 0 -and $Accounts -ne @($cfg.codex.accounts).Count) {
  $cfg.codex.accounts = @(1..$Accounts | ForEach-Object { "acct$_" })
  Set-Content -Path $cfgPath -Value ($cfg | ConvertTo-Json -Depth 8)
  Write-Host "[ok] config now uses $Accounts Codex account(s)" -ForegroundColor Green
}
$homeDir = [Environment]::GetFolderPath('UserProfile')
$acctsRoot = $cfg.codex.accountsRoot -replace '^~', $homeDir

# 2. Account folders
foreach ($a in $cfg.codex.accounts) {
  $dir = Join-Path $acctsRoot $a
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null; Write-Host "[ok] created $dir" -ForegroundColor Green }
  else { Write-Host "[..] exists:  $dir" -ForegroundColor DarkGray }
}

# 3. Codex login per account (required)
function Test-CodexLoggedIn([string]$Dir) {
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $env:CODEX_HOME = $Dir
    & codex login status *> $null
    return ($LASTEXITCODE -eq 0)
  } catch { return $false }
  finally { $env:CODEX_HOME = $null; $ErrorActionPreference = $prev }
}
if ($SkipCodexLogin) {
  Write-Host "[..] -SkipCodexLogin given; remember: Codex login is REQUIRED before first use." -ForegroundColor Yellow
} elseif ($codex) {
  Write-Host ""
  Write-Host "Use a DIFFERENT ChatGPT account for each login. The same account twice gives no extra quota." -ForegroundColor Yellow
  foreach ($a in $cfg.codex.accounts) {
    $dir = Join-Path $acctsRoot $a
    Write-Host ""
    Write-Host "== Codex login: $a ==" -ForegroundColor Cyan
    if (Test-CodexLoggedIn $dir) { Write-Host "[ok] $a is already logged in, skipping." -ForegroundColor Green; continue }
    Write-Host "A browser window will open. Pick the ChatGPT account meant for $a (not one you already used), then come back here."
    $ans = ''
    try { $ans = Read-Host "Press Enter to open the browser (or type s then Enter to skip $a)" } catch { $ans = '' }
    if ($ans -match '^\s*s') { Write-Host "[..] skipped $a" -ForegroundColor Yellow; continue }
    $env:CODEX_HOME = $dir
    try { & codex login } finally { $env:CODEX_HOME = $null }
  }
  Write-Host "[ok] Codex logins done." -ForegroundColor Green
}

# 4. Optional key files
foreach ($p in 'gemini','nvidia','openrouter') {
  $f = Join-Path $root $cfg.$p.keysFile
  if (-not (Test-Path $f)) {
    Set-Content $f "# One API key per line. Optional - only used if '$p' is enabled in fallback.config.json."
    Write-Host "[ok] created $f (empty, optional)" -ForegroundColor Green
  } else { Write-Host "[..] exists:  $f" -ForegroundColor DarkGray }
}
Write-Host ""
Write-Host "Next:" -ForegroundColor Cyan
Write-Host "  1. (optional) paste API keys into gemini_keys.txt / nvidia_keys.txt / openrouter_keys.txt and set `"enabled`": true in fallback.config.json"
Write-Host "  2. Test every provider one by one:   powershell -ExecutionPolicy Bypass -File .\doctor.ps1"
Write-Host "  3. Use it:                           powershell -ExecutionPolicy Bypass -File .\agent-fallback.ps1 `"say hello`""
