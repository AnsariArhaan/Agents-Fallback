# agent-fallback.ps1 - ONE entry point for the whole chain.
# Usage:
#   pwsh ./agent-fallback.ps1 "your prompt"
#   pwsh ./agent-fallback.ps1 -ConfigPath ./fallback.config.json "your prompt"
# Tries providers in the order from fallback.config.json (default:
# Codex -> Gemini -> Nvidia -> OpenRouter -> Jimmy). Prints the answer on stdout.
# Exit code 0 = a provider answered. 1 = everything failed (see fallback.log).
param(
  [Parameter(Position=0, Mandatory=$true, ValueFromRemainingArguments=$true)][string[]]$PromptParts,
  [string]$ConfigPath
)
$Prompt = $PromptParts -join ' '
Import-Module (Join-Path $PSScriptRoot 'lib/FallbackCommon.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib/FallbackProviders.psm1') -Force
Initialize-FallbackEncoding
try {
  $cfg = Get-FallbackConfig -ConfigPath $ConfigPath
} catch {
  Write-Error $_.Exception.Message
  exit 1
}
$cfg | Add-Member -NotePropertyName prompt -NotePropertyValue $Prompt -Force
$log = Join-Path (Get-FallbackRoot) $cfg.logFile
$map = @{
  codex      = 'Invoke-CodexFallback'
  ag         = 'Invoke-AgFallback'
  gemini     = 'Invoke-GeminiFallback'
  nvidia     = 'Invoke-NvidiaFallback'
  openrouter = 'Invoke-OpenRouterFallback'
  jimmy      = 'Invoke-JimmyFallback'
}
$errors = @()
foreach ($name in @($cfg.providerOrder)) {
  $p = $cfg.$name
  if ($null -eq $p -or -not $p.enabled) { Write-FallbackLog $log "$name skipped (disabled)"; continue }
  if (-not $map.ContainsKey($name)) { Write-FallbackLog $log "$name unknown provider, skipped"; continue }
  Write-FallbackLog $log "chain: trying $name"
  $r = & $map[$name] $cfg
  if ($r.Ok) { Write-Output $r.Text; exit 0 }
  if ($r.Skipped) { continue }
  $errors += $r.Error
  Write-FallbackLog $log "chain: $name failed - $($r.Error)"
}
Write-FallbackLog $log "chain: ALL FAILED"
Write-Error ("All providers failed:`n" + ($errors -join "`n"))
exit 1
