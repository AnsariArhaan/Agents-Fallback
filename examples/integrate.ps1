# integrate.ps1 - call Agents-Fallback from your own PowerShell app.
$Wrapper = "C:\path\to\Agents-Fallback\agent-fallback.ps1"   # <-- change this
function Ask-Agent([string]$Prompt) {
  $out = & pwsh -NoProfile -File $Wrapper $Prompt 2>$null
  if ($LASTEXITCODE -ne 0) { throw "All providers failed - see fallback.log next to the wrapper." }
  return ($out | Out-String).Trim()
}
$answer = Ask-Agent "Write a haiku about CI pipelines."
Write-Host $answer
