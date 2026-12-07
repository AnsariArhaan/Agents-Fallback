# bootstrap.ps1 - one-line install for Agents-Fallback.
#   irm https://raw.githubusercontent.com/AnsariArhaan/Agents-Fallback/main/bootstrap.ps1 | iex
# Optional, set BEFORE running the line above:
#   $env:AF_DIR = "D:\tools\Agents-Fallback"   # install folder (default: ~\Agents-Fallback)
#   $env:AF_ACCOUNTS = "2"                      # how many Codex accounts (default: 4)
# It needs git and the codex CLI. It clones (or updates) the repo, then runs install.ps1.
# Read this file first if you like; it only runs git and install.ps1.
$ErrorActionPreference = 'Stop'
$homeDir = [Environment]::GetFolderPath('UserProfile')
$dir = $env:AF_DIR
if (-not $dir) { $dir = Join-Path $homeDir 'Agents-Fallback' }
$accounts = 0
if ($env:AF_ACCOUNTS) { $accounts = [int]$env:AF_ACCOUNTS }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  Write-Host "git not found. Install it from https://git-scm.com/download/win, open a new PowerShell, and run this again." -ForegroundColor Red
  return
}
if (Test-Path (Join-Path $dir '.git')) {
  Write-Host "Updating existing install in $dir" -ForegroundColor Cyan
  git -C $dir pull --ff-only
} else {
  Write-Host "Cloning into $dir" -ForegroundColor Cyan
  git clone https://github.com/AnsariArhaan/Agents-Fallback.git $dir
}
if (-not (Test-Path (Join-Path $dir 'install.ps1'))) {
  Write-Host "Clone failed or install.ps1 is missing in $dir." -ForegroundColor Red
  return
}
Set-Location $dir
if ($accounts -gt 0) { & (Join-Path $dir 'install.ps1') -Accounts $accounts }
else { & (Join-Path $dir 'install.ps1') }
