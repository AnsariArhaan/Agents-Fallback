# ag-fallback.ps1 - run ONLY the Antigravity CLI (agy) stage.
# For the full chain use agent-fallback.ps1 instead.
# Usage: pwsh ./ag-fallback.ps1 [-ConfigPath ./fallback.config.json] "your prompt"
# Note: agy keeps one Google account per machine, so there is no account rotation here.
param(
  [Parameter(Position=0, Mandatory=$true, ValueFromRemainingArguments=$true)][string[]]$PromptParts,
  [string]$ConfigPath
)
$Prompt = $PromptParts -join ' '
Import-Module (Join-Path $PSScriptRoot 'lib/FallbackCommon.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib/FallbackProviders.psm1') -Force
Initialize-FallbackEncoding
try { $cfg = Get-FallbackConfig -ConfigPath $ConfigPath } catch { Write-Error $_.Exception.Message; exit 1 }
$cfg | Add-Member -NotePropertyName prompt -NotePropertyValue $Prompt -Force
$r = Invoke-AgFallback $cfg
if ($r.Ok) { Write-Output $r.Text; exit 0 }
if ($r.Skipped) { Write-Error 'ag: Antigravity CLI is not installed (or ag is disabled in the config). Install it with: irm https://antigravity.google/cli/install.ps1 | iex'; exit 1 }
Write-Error $r.Error
exit 1
