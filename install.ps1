# install.ps1 - one-command setup for Agents-Fallback (Windows PowerShell 5.1+ / pwsh 7+).
# What it does:
#   1. Checks PowerShell version and that the codex CLI is installed.
#   2. Creates the 4 Codex account folders (default ~\.codex_accounts\acct1..4).
#   3. Walks you through `codex login` once per account (REQUIRED).
#   4. Creates empty key files for Gemini / Nvidia / OpenRouter (OPTIONAL).
# Re-run any time; it skips work that is already done.
param(
  [switch]$SkipCodexLogin
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$cfgPath = Join-Path $root 'fallback.config.json'
Write-Host "== Agents-Fallback install ==" -ForegroundColor Cyan

# 1. Prerequisites
if ($PSVersionTable.PSVersion.Major -lt 5) { throw "PowerShell 5+ required. You have $($PSVersionTable.PSVersion)." }
$codex = Get-Command codex -ErrorAction SilentlyContinue
if ($codex) { Write-Host "[ok] codex CLI found: $($codex.Source)" -ForegroundColor Green }
else {
  Write-Host "[!!] codex CLI not found. Install it first (npm i -g @openai/codex), then re-run install.ps1." -ForegroundColor Red
}
$cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
$homeDir = [Environment]::GetFolderPath('UserProfile')
$acctsRoot = $cfg.codex.accountsRoot -replace '^~', $homeDir

# 2. Account folders
foreach ($a in $cfg.codex.accounts) {
  $dir = Join-Path $acctsRoot $a
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null; Write-Host "[ok] created $dir" -ForegroundColor Green }
  else { Write-Host "[..] exists:  $dir" -ForegroundColor DarkGray }
}

# 3. Codex login per account (required)
if ($SkipCodexLogin) {
  Write-Host "[..] -SkipCodexLogin given; remember: Codex login is REQUIRED before first use." -ForegroundColor Yellow
} elseif ($codex) {
  foreach ($a in $cfg.codex.accounts) {
    $dir = Join-Path $acctsRoot $a
    Write-Host ""
    Write-Host "== Codex login: $a ==" -ForegroundColor Cyan
    Write-Host "A browser window will open. Log in with the account for $a, then come back."
    $env:CODEX_HOME = $dir
    & codex login
    $env:CODEX_HOME = $null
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
Write-Host "Done. Test it:  pwsh ./agent-fallback.ps1 `"say hello in one line`"" -ForegroundColor Cyan
