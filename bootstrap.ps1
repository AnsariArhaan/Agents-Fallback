# bootstrap.ps1 - one-line install for Agents-Fallback.
#   irm https://raw.githubusercontent.com/AnsariArhaan/Agents-Fallback/main/bootstrap.ps1 | iex
#
# Optional, set BEFORE running that line:
#   $env:AF_DIR = "D:/tools/Agents-Fallback"   # install folder (default: ~/Agents-Fallback)
#   $env:AF_ACCOUNTS = "2"                     # how many Codex logins (default: the installer asks)
#   $env:AF_YES = "1"                          # unattended: take the defaults, never prompt
#
# It needs git, and Node.js if you do not have the codex CLI yet. It clones (or
# updates) the repo and hands over to install.ps1, which asks the questions.
# No admin rights, nothing installed system-wide.
param(
  [string]$Dir = '',
  [int]$Accounts = -1,
  [switch]$Yes,
  [switch]$SkipAg,
  [switch]$SkipKeys,
  [switch]$AddToPath
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 does not always negotiate TLS 1.2, which GitHub requires.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

$homeDir = [Environment]::GetFolderPath('UserProfile')
if (-not $homeDir) { $homeDir = $env:USERPROFILE }
if (-not $Dir) { $Dir = $env:AF_DIR }
if (-not $Dir) { $Dir = Join-Path $homeDir 'Agents-Fallback' }
if ($env:AF_ACCOUNTS) { $Accounts = [int]$env:AF_ACCOUNTS }
if ($env:AF_YES) { $Yes = $true }

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  Write-Host "[xx] git not found. Install it from https://git-scm.com/download/win, open a new PowerShell window, and run this again." -ForegroundColor Red
  return
}
if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
  Write-Host "[!!] Node.js/npm not found. The Codex CLI needs it: https://nodejs.org (the installer checks this too)." -ForegroundColor Yellow
}

$gitDir = Join-Path $Dir '.git'
if (Test-Path $gitDir) {
  Write-Host "Updating the existing install in $Dir" -ForegroundColor Cyan
  git -C $Dir pull --ff-only
  if ($LASTEXITCODE -ne 0) {
    Write-Host "[!!] Could not update (git pull failed). Using the copy that is already there." -ForegroundColor Yellow
  }
} elseif (Test-Path $Dir) {
  Write-Host "[xx] $Dir already exists and is not a git clone of this repo." -ForegroundColor Red
  Write-Host "     Move or delete that folder, or set AF_DIR to another path, then run this again." -ForegroundColor Red
  return
} else {
  Write-Host "Cloning into $Dir" -ForegroundColor Cyan
  git clone --depth 1 https://github.com/AnsariArhaan/Agents-Fallback.git $Dir
  if ($LASTEXITCODE -ne 0) {
    Write-Host "[xx] git clone failed. Check your connection, then run this again." -ForegroundColor Red
    return
  }
}

$installer = Join-Path $Dir 'install.ps1'
if (-not (Test-Path $installer)) {
  Write-Host "[xx] install.ps1 is missing in $Dir. The clone looks incomplete; delete the folder and run this again." -ForegroundColor Red
  return
}

# Run the installer in a fresh process with a permissive execution policy: a
# Windows client defaults to Restricted, which blocks a .ps1 file even when this
# bootstrap itself arrived through iex.
$psExe = 'powershell'
if (-not (Get-Command powershell -ErrorAction SilentlyContinue)) { $psExe = 'pwsh' }
$installArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $installer)
if ($Accounts -gt 0) { $installArgs += @('-Accounts', "$Accounts") }
if ($Yes) { $installArgs += '-Yes' }
if ($SkipAg) { $installArgs += '-SkipAg' }
if ($SkipKeys) { $installArgs += '-SkipKeys' }
if ($AddToPath) { $installArgs += '-AddToPath' }
& $psExe @installArgs
