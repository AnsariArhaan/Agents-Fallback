# FallbackAg.psm1 - the Antigravity CLI (agy) provider.
# Headless mode is `agy -p "<prompt>"`: one prompt, the answer on stdout, then exit.
# One account per machine: agy keeps a single Google session in the system keyring,
# so unlike codex there is nothing to rotate. Signing in is `agy login` (browser),
# and `agy login --status` exits 0 when a session exists.

Import-Module (Join-Path $PSScriptRoot 'FallbackCommon.psm1') -Force

function Test-AgAvailable {
  param([string]$Command = 'agy')
  if (-not $Command) { $Command = 'agy' }
  return [bool](Get-Command $Command -ErrorAction SilentlyContinue)
}

function Test-AgLoggedIn {
  param([string]$Command = 'agy')
  if (-not $Command) { $Command = 'agy' }
  if (-not (Test-AgAvailable $Command)) { return $false }
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    & $Command login --status *> $null
    return ($LASTEXITCODE -eq 0)
  } catch { return $false }
  finally { $ErrorActionPreference = $prev }
}

function Get-AgUsage {
  # Quota readout, best effort: returns the raw text, or '' when unavailable.
  param([string]$Command = 'agy')
  if (-not $Command) { $Command = 'agy' }
  if (-not (Test-AgAvailable $Command)) { return '' }
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $out = (& $Command usage 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) { return '' }
    return $out.Trim()
  } catch { return '' }
  finally { $ErrorActionPreference = $prev }
}

function Invoke-AgExec {
  # Runs one headless prompt. Returns @{ ExitCode; StdOut; StdErr }.
  # The CLI's own --print-timeout caps the turn, so this can never hang the chain.
  # Runs in the same neutral temp folder as codex, so agy never picks up the repo's
  # AGENTS.md and answers a setup question instead of the prompt.
  param(
    [string]$Prompt,
    [string]$Command = 'agy',
    [string[]]$ExtraArgs = @(),
    [string]$Model,
    [string]$PrintTimeout = '120s',
    [string]$WorkDir
  )
  if (-not $Command) { $Command = 'agy' }
  if (-not $WorkDir) { $WorkDir = Get-DefaultCodexWorkDir }
  if (-not (Test-Path $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null }
  Initialize-FallbackEncoding
  $argList = @('-p', $Prompt)
  if ($ExtraArgs) { $argList += @($ExtraArgs) }
  if ($PrintTimeout) { $argList += @('--print-timeout', $PrintTimeout) }
  if ($Model) { $argList += @('--model', $Model) }
  Push-Location $WorkDir
  try {
    $tmpErr = [IO.Path]::GetTempFileName()
    try {
      $stdoutText = & $Command @argList 2>$tmpErr | Out-String
      $code = $LASTEXITCODE
      $stderrText = (Get-Content $tmpErr -Raw)
    } catch {
      return @{ ExitCode = 127; StdOut = ''; StdErr = $_.Exception.Message }
    } finally {
      Remove-Item $tmpErr -ErrorAction SilentlyContinue
    }
    return @{ ExitCode = $code; StdOut = $stdoutText; StdErr = $stderrText }
  } finally {
    Pop-Location
  }
}

Export-ModuleMember -Function *-*
