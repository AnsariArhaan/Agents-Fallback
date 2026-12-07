# openrouter-fallback.ps1 - run ONLY the openrouter stage (with its own account/key rotation).
# For the full chain use agent-fallback.ps1 instead.
# Usage: pwsh ./openrouter-fallback.ps1 [-ConfigPath ./fallback.config.json] "your prompt"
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
$r = Invoke-OpenRouterFallback $cfg
if ($r.Ok) { Write-Output $r.Text; exit 0 }
Write-Error $r.Error
exit 1
