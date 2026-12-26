# install.ps1 - interactive setup for Agents-Fallback (Windows PowerShell 5.1+ / pwsh 7+).
<#
  In order, it:
    1. Checks what it needs (PowerShell 5+, git, Node.js/npm, the codex CLI).
    2. Asks how many Codex CLI logins you want, then opens a browser once per login.
    3. Offers the Antigravity CLI (agy) as an extra provider.
    4. Takes API keys for Gemini / Nvidia / OpenRouter, any number each. Keys go
       into local files that git ignores; they are never printed or logged.
    5. Saves your choices to fallback.config.local.json (git-ignored) and leaves
       the repo's fallback.config.json alone.
    6. Runs doctor.ps1, one tiny request per provider.

  KeysFile: one key per line as provider<TAB>key (gemini, nvidia, openrouter).
  For unattended runs and AI agents, so nobody has to type a key into a prompt.

  Usage:
    powershell -ExecutionPolicy Bypass -File .\install.ps1
    powershell -ExecutionPolicy Bypass -File .\install.ps1 -Accounts 2
    powershell -ExecutionPolicy Bypass -File .\install.ps1 -Yes -Accounts 1 -SkipAg -SkipKeys

  Re-run it any time: it skips accounts that are already logged in, never adds the
  same key twice, and never touches settings you did not answer for.
#>
param(
  [int]$Accounts = -1,
  [switch]$SkipAg,
  [switch]$SkipKeys,
  [switch]$SkipDoctor,
  [switch]$SkipCodexLogin,
  [switch]$NoVerifyKeys,
  [switch]$AddToPath,
  [switch]$Yes,
  [string]$KeysFile = ''
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
Import-Module (Join-Path $root 'lib/FallbackCommon.psm1') -Force
Import-Module (Join-Path $root 'lib/FallbackProviders.psm1') -Force
Import-Module (Join-Path $root 'lib/FallbackAg.psm1') -Force
Initialize-FallbackEncoding

function Write-Head([string]$Text) { Write-Host ""; Write-Host "== $Text ==" -ForegroundColor Cyan }
function Write-Ok([string]$Text) { Write-Host "[ok] $Text" -ForegroundColor Green }
function Write-Note([string]$Text) { Write-Host "[..] $Text" -ForegroundColor DarkGray }
function Write-Warn([string]$Text) { Write-Host "[!!] $Text" -ForegroundColor Yellow }
function Write-Bad([string]$Text) { Write-Host "[xx] $Text" -ForegroundColor Red }

function Read-Line([string]$Question) {
  # Read-Host throws when stdin is closed (piped run, Ctrl+C); treat that as an
  # empty answer so the installer finishes instead of dying mid-way.
  try { return (Read-Host $Question) } catch { return '' }
}

function Ask-YesNo([string]$Question, [bool]$Default) {
  if ($Yes) { return $Default }
  $hint = 'y/N'
  if ($Default) { $hint = 'Y/n' }
  $ans = Read-Line "$Question ($hint)"
  if (-not $ans) { return $Default }
  return [bool]($ans -match '^(y|yes)$')
}

function Ask-Number([string]$Question, [int]$Default, [int]$Min, [int]$Max) {
  if ($Yes) { return $Default }
  while ($true) {
    $ans = Read-Line "$Question (Enter for $Default)"
    if (-not $ans) { return $Default }
    $n = 0
    if ([int]::TryParse($ans, [ref]$n) -and $n -ge $Min -and $n -le $Max) { return $n }
    Write-Warn "Enter a number from $Min to $Max."
  }
}

function Read-Secret([string]$Question) {
  # Masked input: a key never sits on screen while it is typed or pasted.
  $sec = $null
  $maskedFailed = $false
  try { $sec = Read-Host $Question -AsSecureString } catch { $maskedFailed = $true }
  if ($maskedFailed) {
    Write-Note 'Masked input is not available here, so the key will be visible while you type it.'
    return (Read-Line $Question)
  }
  if (-not $sec) { return '' }
  $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
  try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
  finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}

function Get-CodexAccount([string]$Dir) {
  # Email of the account signed in to this folder, or '' when not signed in.
  # 'signed-in' means it is logged in but the CLI did not print an address.
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $env:CODEX_HOME = $Dir
    $out = (& codex login status 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) { return '' }
    $m = [regex]::Match($out, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}')
    if ($m.Success) { return $m.Value }
    return 'signed-in'
  } catch { return '' }
  finally { $env:CODEX_HOME = $null; $ErrorActionPreference = $prev }
}

function Test-OneKey([string]$Provider, [string]$Key) {
  $cfg = Get-FallbackConfig
  $p = $cfg.$Provider
  try {
    if ($Provider -eq 'gemini') {
      $text = Invoke-GeminiApi -ApiKey $Key -Model $p.model -Prompt 'Reply with the single word: pong' -BaseUrl $p.baseUrl -MaxOutputTokens 32
    } else {
      $text = Invoke-ChatCompletionsApi -ApiKey $Key -BaseUrl $p.baseUrl -Model $p.model -Prompt 'Reply with the single word: pong' -MaxTokens 32 -TimeoutSec 60
    }
    return [bool]($text -and $text.Trim())
  } catch {
    Write-Note (Hide-Secrets $_.Exception.Message @($Key))
    return $false
  }
}

Write-Host ""
Write-Host "Agents-Fallback setup" -ForegroundColor Cyan
Write-Host "One prompt in, an answer out: Codex CLI -> Antigravity CLI -> Gemini -> Nvidia -> OpenRouter."
Write-Host ""
Write-Warn "Use only your own accounts: the ChatGPT accounts you already use on Codex or pay for."
Write-Warn "Do not create throwaway accounts for extra quota. They get banned, and a public repo that encourages it gets reported."

Write-Head 'Checking what you already have'
if ($PSVersionTable.PSVersion.Major -lt 5) { throw "PowerShell 5 or newer is required. You have $($PSVersionTable.PSVersion)." }
Write-Ok "PowerShell $($PSVersionTable.PSVersion)"
if (Get-Command git -ErrorAction SilentlyContinue) { Write-Ok 'git found' }
else { Write-Warn 'git not found. You only need it to update later: https://git-scm.com/download/win' }
$hasNpm = [bool](Get-Command npm -ErrorAction SilentlyContinue)
if ($hasNpm) { Write-Ok 'Node.js and npm found' }
else { Write-Warn 'Node.js/npm not found. The Codex CLI needs it: https://nodejs.org (install the LTS build, then open a new window).' }
$codex = Get-Command codex -ErrorAction SilentlyContinue
if (-not $codex) {
  Write-Warn 'codex CLI not found.'
  if ($hasNpm -and (Ask-YesNo 'Install the Codex CLI now with npm?' $true)) {
    & npm i -g '@openai/codex'
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machinePath;$userPath"
    $codex = Get-Command codex -ErrorAction SilentlyContinue
  }
}
if ($codex) { Write-Ok "codex CLI: $($codex.Source)" }
else { Write-Bad 'codex CLI still missing. Install Node.js, run: npm i -g @openai/codex, open a NEW PowerShell window, then run this installer again.' }

$localPath = Get-FallbackUserConfigPath
Write-Note "Your answers are saved to $localPath (git ignores that file)."

if ($codex -and -not $SkipCodexLogin) {
  Write-Head 'Codex CLI logins'
  $cfg = Get-FallbackConfig
  $current = @($cfg.codex.accounts).Count
  if ($current -lt 1) { $current = 1 }
  $wanted = $Accounts
  if ($wanted -lt 1) { if ($Yes) { $wanted = 1 } else { $wanted = Ask-Number 'How many Codex CLI logins do you want?' $current 1 20 } }
  Set-FallbackUserSetting -Path 'codex.accounts' -Value @(1..$wanted | ForEach-Object { "acct$_" }) | Out-Null
  $cfg = Get-FallbackConfig
  $acctsRoot = Resolve-FallbackPath $cfg.codex.accountsRoot
  Write-Note "Account folders: $acctsRoot"
  Write-Host 'Use a DIFFERENT ChatGPT account for each login. The same account twice adds no quota.'
  $seen = @{}
  foreach ($a in @($cfg.codex.accounts)) {
    $dir = Join-Path $acctsRoot $a
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Write-Host ""
    Write-Host "-- $a --" -ForegroundColor Cyan
    $email = Get-CodexAccount $dir
    if ($email -eq 'signed-in') { Write-Ok "$a is already logged in, skipping."; continue }
    if ($email) {
      if ($seen.ContainsKey($email)) { Write-Warn "$a is logged in as $email, the same account as $($seen[$email]). That adds no extra quota." }
      else { Write-Ok "$a is already logged in as $email, skipping."; $seen[$email] = $a }
      continue
    }
    Write-Host "A browser will open. Sign in with the ChatGPT account meant for $a."
    $ans = ''
    if (-not $Yes) { $ans = Read-Line "Press Enter to open the browser, or type s then Enter to skip $a" }
    if ($ans -match '^\s*s') { Write-Warn "skipped $a"; continue }
    $env:CODEX_HOME = $dir
    try { & codex login } finally { $env:CODEX_HOME = $null }
    $email = Get-CodexAccount $dir
    if ($email -eq 'signed-in') { Write-Ok "$a is logged in." }
    elseif ($email) {
      if ($seen.ContainsKey($email)) { Write-Warn "$a logged in as $email, the same account as $($seen[$email]). Re-run this installer and use another account for $a." }
      else { Write-Ok "$a logged in as $email"; $seen[$email] = $a }
    } else { Write-Warn "$a is still not logged in." }
  }
}

if (-not $SkipAg) {
  Write-Head 'Antigravity CLI (optional, one account per machine)'
  $agCmd = 'agy'
  if (-not (Test-AgAvailable $agCmd)) {
    Write-Note 'agy is not installed. Antigravity CLI is Google''s terminal agent and can serve as a provider.'
    if (Ask-YesNo 'Install Antigravity CLI now?' $false) {
      try {
        irm https://antigravity.google/cli/install.ps1 | iex
        $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        $env:Path = "$machinePath;$userPath"
      } catch { Write-Warn "The Antigravity installer did not finish: $($_.Exception.Message)" }
    }
  }
  if (Test-AgAvailable $agCmd) {
    if (Test-AgLoggedIn $agCmd) { Write-Ok 'agy is already signed in.' }
    elseif (-not $Yes -and (Ask-YesNo 'Sign in to Antigravity CLI now (a browser will open)?' $true)) {
      $r = Invoke-AgExec -Prompt 'Reply with the single word: pong' -Command $agCmd -PrintTimeout '120s'
      if ($r.ExitCode -eq 0 -and $r.StdOut.Trim()) { Write-Ok 'agy answered, so the sign-in worked.' }
      else { Write-Warn ('agy did not answer yet. Run: agy login, then check with: agy -p "say hi"') }
    }
    Set-FallbackUserSetting -Path 'ag.enabled' -Value $true | Out-Null
  } else {
    Write-Note 'Skipping Antigravity: agy is not installed. The chain runs fine without it.'
    Set-FallbackUserSetting -Path 'ag.enabled' -Value $false | Out-Null
  }
}

if ($KeysFile) {
  Write-Head "API keys from $KeysFile"
  if (-not (Test-Path $KeysFile)) { Write-Bad "KeysFile not found: $KeysFile" }
  else {
    foreach ($line in (Get-Content $KeysFile)) {
      $t = "$line".Trim()
      if (-not $t -or $t.StartsWith('#')) { continue }
      $parts = $t.Split([char]9, 2)
      if ($parts.Count -ne 2) { Write-Warn "Skipping a line without a tab: $($parts[0])"; continue }
      $name = $parts[0].Trim().ToLower()
      $key = $parts[1].Trim()
      try {
        $res = Add-FallbackKey -Provider $name -Key $key
        if ($res.Added) { Write-Ok "Saved a $name key to $($res.Path) ($($res.Count) there now)." } else { Write-Note "That $name key is already saved." }
        Set-FallbackUserSetting -Path "$name.enabled" -Value $true | Out-Null
        if (-not $NoVerifyKeys) {
          if (Test-OneKey -Provider $name -Key $key) { Write-Ok "$name accepted the key." } else { Write-Warn "$name did not accept that key yet." }
        }
      } catch { Write-Bad "$name`: $($_.Exception.Message)" }
    }
  }
  $SkipKeys = $true
}

if ($Yes -and -not $SkipKeys) { Write-Note 'Unattended run: skipping key entry. Run the installer without -Yes, or pass -KeysFile, to add keys.'; $SkipKeys = $true }
if (-not $SkipKeys) {
  Write-Head 'API keys (optional, any number of them)'
  Write-Host 'Each key goes into one local file in this folder. It is never printed, never logged,'
  Write-Host 'never committed (git ignores those files), and only ever sent to that provider.'
  $providers = @(
    @{ Name = 'gemini'; Title = 'Gemini (Google AI Studio)'; Where = 'https://aistudio.google.com/apikey' },
    @{ Name = 'nvidia'; Title = 'Nvidia NIM'; Where = 'https://build.nvidia.com' },
    @{ Name = 'openrouter'; Title = 'OpenRouter'; Where = 'https://openrouter.ai/keys' }
  )
  foreach ($prov in $providers) {
    Write-Host ""
    Write-Host "-- $($prov.Title) --" -ForegroundColor Cyan
    Write-Host "Free key: $($prov.Where)"
    $cfg = Get-FallbackConfig
    $existing = @(Read-KeyFile (Join-Path $root $cfg.($prov.Name).keysFile))
    if ($existing.Count -gt 0) { Write-Note "$($existing.Count) key(s) already saved for $($prov.Name)." }
    if (-not (Ask-YesNo "Add $($prov.Name) keys now?" ($existing.Count -eq 0))) {
      if ($existing.Count -gt 0) { Set-FallbackUserSetting -Path "$($prov.Name).enabled" -Value $true | Out-Null }
      else { Set-FallbackUserSetting -Path "$($prov.Name).enabled" -Value $false | Out-Null }
      continue
    }
    while ($true) {
      $key = Read-Secret "Paste a $($prov.Name) key, or press Enter on an empty line to finish"
      if (-not $key) { break }
      try {
        $res = Add-FallbackKey -Provider $prov.Name -Key $key
        if ($res.Added) { Write-Ok "Saved to $($res.Path) ($($res.Count) key(s) there now)." }
        else { Write-Note 'That key is already saved, skipping it.' }
        Write-Host '     Your key stays in that local file only: not in the repo, not in git, not in any log.'
      } catch { Write-Bad $_.Exception.Message; continue }
      if (-not $NoVerifyKeys) {
        if (Test-OneKey -Provider $prov.Name -Key $key) { Write-Ok "$($prov.Name) accepted the key." }
        else { Write-Warn "$($prov.Name) did not accept the key yet. It is saved; replace it later and re-run doctor.ps1." }
      }
    }
    $cfg = Get-FallbackConfig
    $count = @(Read-KeyFile (Join-Path $root $cfg.($prov.Name).keysFile)).Count
    if ($count -gt 0) { Set-FallbackUserSetting -Path "$($prov.Name).enabled" -Value $true | Out-Null }
    else { Set-FallbackUserSetting -Path "$($prov.Name).enabled" -Value $false | Out-Null; Write-Note "No $($prov.Name) keys, so that provider stays off." }
  }
  Write-Note 'Jimmy (the unofficial free endpoint) is off by default. See the README if you want it.'
}

if (-not $SkipDoctor) {
  Write-Head 'Testing each provider (one tiny request each)'
  $psExe = 'powershell'
  if ($PSVersionTable.PSEdition -eq 'Core') { $psExe = 'pwsh' }
  $docArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $root 'doctor.ps1'), '-Lenient', '-Json')
  $raw = & $psExe @docArgs 2>$null
  $summary = $null
  try { $summary = (($raw | Out-String).Trim()) | ConvertFrom-Json } catch { $summary = $null }
  if ($summary) {
    foreach ($r in @($summary.results)) {
      $line = "[$($r.status)] $($r.label)"
      if ($r.detail) { $line = "$line - $($r.detail)" }
      if ($r.status -eq 'PASS') { Write-Host $line -ForegroundColor Green }
      elseif ($r.status -eq 'FAIL') { Write-Host $line -ForegroundColor Red }
      else { Write-Host $line -ForegroundColor DarkGray }
    }
    Write-Host ""
    Write-Host ("working: {0}   failed: {1}   skipped: {2}" -f $summary.passed, $summary.failed, $summary.skipped) -ForegroundColor Cyan
  } else { Write-Warn 'doctor.ps1 did not return a summary. Run it yourself to see the details.' }
}

if ($AddToPath) {
  $shimDir = $root
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not $userPath) { $userPath = '' }
  if ($userPath -notlike "*$shimDir*") {
    $newPath = $userPath.TrimEnd(';')
    if ($newPath) { $newPath = "$newPath;$shimDir" } else { $newPath = $shimDir }
    [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
    Write-Ok "Added $shimDir to your user PATH. Open a new window to use: af `"your prompt`""
  } else { Write-Note "$shimDir is already on your user PATH." }
}

Write-Head 'Done'
Write-Host "Install folder: $root"
Write-Host "Your settings:  $localPath"
Write-Host ""
Write-Host 'Use it:' -ForegroundColor Cyan
Write-Host ('  powershell -ExecutionPolicy Bypass -File "' + (Join-Path $root 'agent-fallback.ps1') + '" "say hello in one line"')
if ($AddToPath) { Write-Host '  af "say hello in one line"    (in a new window)' }
Write-Host ""
Write-Host 'Check it any time:' -ForegroundColor Cyan
Write-Host ('  powershell -ExecutionPolicy Bypass -File "' + (Join-Path $root 'doctor.ps1') + '"')
Write-Host 'Update:' -ForegroundColor Cyan
Write-Host ('  git -C "' + $root + '" pull')
Write-Host ('Log of every chain run: ' + (Join-Path $root 'fallback.log'))
Write-Host ""
Write-Note 'Re-run this installer any time: it skips accounts already logged in and never duplicates a key.'
