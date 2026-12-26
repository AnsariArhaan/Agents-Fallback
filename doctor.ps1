# doctor.ps1 - test every provider SEPARATELY with a tiny prompt and print pass/fail.
# Each Codex account, Antigravity CLI, each API key, and Jimmy get their own line.
# Keys are never printed (keys are labelled "key 1", "key 2", ...), and error text
# is scrubbed.
# Usage:
#   pwsh ./doctor.ps1                      # test everything that is enabled
#   pwsh ./doctor.ps1 -Only codex          # codex | ag | gemini | nvidia | openrouter | jimmy
#   pwsh ./doctor.ps1 -Json                # machine-readable summary (used by install.ps1)
#   pwsh ./doctor.ps1 -Lenient             # exit 0 when at least one provider works
# Windows PowerShell 5.1 works too: powershell -ExecutionPolicy Bypass -File .\doctor.ps1
# Exit code: 0 = nothing failed and at least one provider passed. 1 = a failure, or
# nothing usable. With -Lenient: 0 when at least one provider passed.
# Note: this makes ONE tiny real request per account/key (counts against quotas).
param(
  [string]$ConfigPath,
  [ValidateSet('', 'codex', 'ag', 'gemini', 'nvidia', 'openrouter', 'jimmy')][string]$Only = '',
  [string]$Prompt = 'Reply with the single word: pong',
  [switch]$Json,
  [switch]$Lenient
)
Import-Module (Join-Path $PSScriptRoot 'lib/FallbackCommon.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib/FallbackProviders.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib/FallbackAg.psm1') -Force
Initialize-FallbackEncoding
try { $cfg = Get-FallbackConfig -ConfigPath $ConfigPath } catch { Write-Host $_.Exception.Message -ForegroundColor Red; exit 1 }
$root = Get-FallbackRoot

$script:Pass = 0; $script:Fail = 0; $script:Skip = 0
$script:Results = @()
function Write-Result([string]$Status, [string]$Label, [string]$Detail) {
  $color = 'Gray'
  if ($Status -eq 'PASS') { $color = 'Green'; $script:Pass++ }
  elseif ($Status -eq 'FAIL') { $color = 'Red'; $script:Fail++ }
  else { $script:Skip++ }
  $script:Results += [pscustomobject]@{ status = $Status; label = $Label; detail = $Detail }
  if ($Json) { return }
  $line = "[{0}] {1}" -f $Status, $Label
  if ($Detail) { $line += " - $Detail" }
  Write-Host $line -ForegroundColor $color
}
function Test-Wanted([string]$Name) { return ($Only -eq '' -or $Only -eq $Name) }
function Get-Seconds($sw) { return ('{0:N1}s' -f $sw.Elapsed.TotalSeconds) }

if (-not $Json) { Write-Host "== Agents-Fallback doctor (tiny prompt to each provider, one by one) ==" -ForegroundColor Cyan }

# --- Codex: one real call per account folder ---------------------------------
if (Test-Wanted 'codex') {
  $p = $cfg.codex
  if ($null -eq $p -or -not $p.enabled) { Write-Result 'SKIP' 'codex' 'disabled in fallback.config.json' }
  elseif (-not (Get-Command codex -ErrorAction SilentlyContinue)) {
    Write-Result 'FAIL' 'codex' 'codex CLI not found. Install it with: npm i -g @openai/codex (then open a new PowerShell window).'
  } else {
    $acctsRoot = Resolve-FallbackPath $p.accountsRoot
    $workDir = $null
    if ($p.workDir) { $workDir = Resolve-FallbackPath $p.workDir }
    foreach ($a in @($p.accounts)) {
      $dir = Join-Path $acctsRoot $a
      if (-not (Test-Path $dir)) { Write-Result 'FAIL' "codex $a" "folder $dir not found. Run install.ps1 first."; continue }
      $sw = [Diagnostics.Stopwatch]::StartNew()
      $r = Invoke-CodexExec -AccountDir $dir -Prompt $Prompt -ExtraArgs @($p.args) -WorkDir $workDir
      $sw.Stop()
      if ($r.ExitCode -eq 0 -and $r.StdOut -and $r.StdOut.Trim()) { Write-Result 'PASS' "codex $a" (Get-Seconds $sw) }
      else {
        $raw = ($r.StdErr, $r.StdOut | Where-Object { $_ } | Select-Object -First 1)
        Write-Result 'FAIL' "codex $a" (Get-FriendlyError -Provider 'codex' -StatusCode $null -ErrorText $raw)
      }
    }
  }
}

# --- Antigravity CLI: one account per machine, no rotation --------------------
if (Test-Wanted 'ag') {
  $p = $cfg.ag
  if ($null -eq $p -or -not $p.enabled) { Write-Result 'SKIP' 'ag' 'disabled in fallback.config.json' }
  elseif (-not (Test-AgAvailable $p.command)) {
    Write-Result 'SKIP' 'ag' 'agy not installed (optional). Install: irm https://antigravity.google/cli/install.ps1 | iex'
  }
  elseif (-not (Test-AgLoggedIn $p.command)) {
    Write-Result 'FAIL' 'ag' 'not signed in to Antigravity CLI. Run: agy login (it opens a browser).'
  } else {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-AgExec -Prompt $Prompt -Command $p.command -ExtraArgs @($p.args) -Model $p.model -PrintTimeout $p.printTimeout
    $sw.Stop()
    if ($r.ExitCode -eq 0 -and $r.StdOut -and $r.StdOut.Trim()) { Write-Result 'PASS' 'ag' (Get-Seconds $sw) }
    else {
      $raw = ($r.StdErr, $r.StdOut | Where-Object { $_ } | Select-Object -First 1)
      Write-Result 'FAIL' 'ag' (Get-FriendlyError -Provider 'ag' -StatusCode $null -ErrorText $raw)
    }
  }
}

# --- API-key providers: one real call per key ---------------------------------
foreach ($name in 'gemini', 'nvidia', 'openrouter') {
  if (-not (Test-Wanted $name)) { continue }
  $p = $cfg.$name
  if ($null -eq $p -or -not $p.enabled) { Write-Result 'SKIP' $name 'disabled (optional). Set "enabled": true in fallback.config.json to use it.'; continue }
  $keys = @(Read-KeyFile (Join-Path $root $p.keysFile))
  if ($keys.Count -eq 0) { Write-Result 'SKIP' $name "enabled but no keys in $($p.keysFile)"; continue }
  for ($i = 0; $i -lt $keys.Count; $i++) {
    $label = "$name key $($i + 1)"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
      if ($name -eq 'gemini') {
        $text = Invoke-GeminiApi -ApiKey $keys[$i] -Model $p.model -Prompt $Prompt -BaseUrl $p.baseUrl -MaxOutputTokens 64
      } else {
        $text = Invoke-ChatCompletionsApi -ApiKey $keys[$i] -BaseUrl $p.baseUrl -Model $p.model -Prompt $Prompt -MaxTokens 64 -TimeoutSec 60
      }
      $sw.Stop()
      if ($text -and $text.Trim()) { Write-Result 'PASS' $label (Get-Seconds $sw) }
      else { Write-Result 'FAIL' $label 'empty answer from the provider' }
    } catch {
      $sw.Stop()
      $msg = Hide-Secrets $_.Exception.Message $keys
      Write-Result 'FAIL' $label (Get-FriendlyError -Provider $name -StatusCode (Get-HttpStatusCode $_) -ErrorText $msg -KeysFile $p.keysFile)
    }
  }
}

# --- Jimmy: opt-in free endpoint, token comes from the user's local config -----
if (Test-Wanted 'jimmy') {
  $p = $cfg.jimmy
  if ($null -eq $p -or -not $p.enabled) { Write-Result 'SKIP' 'jimmy' 'disabled (optional). See README: unofficial endpoint, off by default.' }
  elseif (-not $p.apiKey) { Write-Result 'SKIP' 'jimmy' 'enabled but no apiKey in your local config' }
  else {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
      $text = Invoke-ChatCompletionsApi -ApiKey $p.apiKey -BaseUrl $p.baseUrl -Model $p.model -Prompt $Prompt -MaxTokens 64 -TimeoutSec $p.timeoutSec
      $sw.Stop()
      if ($text -and $text.Trim()) { Write-Result 'PASS' 'jimmy' (Get-Seconds $sw) }
      else { Write-Result 'FAIL' 'jimmy' 'empty answer from the provider' }
    } catch {
      $sw.Stop()
      $msg = Hide-Secrets $_.Exception.Message @($p.apiKey)
      Write-Result 'FAIL' 'jimmy' (Get-FriendlyError -Provider 'jimmy' -StatusCode (Get-HttpStatusCode $_) -ErrorText $msg)
    }
  }
}

if ($Json) {
  [pscustomobject]@{
    passed  = $script:Pass
    failed  = $script:Fail
    skipped = $script:Skip
    results = @($script:Results)
  } | ConvertTo-Json -Depth 6
} else {
  Write-Host ""
  Write-Host ("passed: {0}  failed: {1}  skipped: {2}" -f $script:Pass, $script:Fail, $script:Skip) -ForegroundColor Cyan
}
if ($script:Pass -eq 0) {
  if (-not $Json) { Write-Host 'Chain is NOT usable: no provider passed.' -ForegroundColor Red }
  exit 1
}
if ($script:Fail -gt 0) {
  if ($Lenient) {
    if (-not $Json) { Write-Host 'Chain works. Fix the FAIL lines above for full fallback coverage.' -ForegroundColor Yellow }
    exit 0
  }
  if (-not $Json) { Write-Host 'Chain works, but fix the FAIL lines above to get full fallback coverage.' -ForegroundColor Yellow }
  exit 1
}
if (-not $Json) { Write-Host 'All tested providers passed.' -ForegroundColor Green }
exit 0
