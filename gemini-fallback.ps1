param([Parameter(Mandatory=$true, ValueFromRemainingArguments=$true)][string[]]$PromptParts)
$Prompt = ($PromptParts -join " ")
$KeysFile = Join-Path $PSScriptRoot "gemini_keys.txt"
$StateFile = Join-Path $PSScriptRoot "gemini_state.json"
$LogFile = Join-Path $PSScriptRoot "gemini.log"
$Model = "gemini-3.8-flash"
function Log($m){ Add-Content $LogFile "$(Get-Date -Format 'HH:mm:ss') $m" }
if(!(Test-Path $KeysFile)){ Write-Host "gemini_keys.txt not found"; exit 1 }
$keys = Get-Content $KeysFile | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }
if($keys.Count -eq 0){ Write-Host "No keys in file"; exit 1 }
$startIdx = 0
if(Test-Path $StateFile){
  try { $s = Get-Content $StateFile -Raw | ConvertFrom-Json; $startIdx = [int]$s.lastIndex } catch {}
}
$bodyObj = @{ contents = @(@{ parts = @(@{ text = $Prompt }) }) }
$bodyJson = $bodyObj | ConvertTo-Json -Depth 5
for($t=0; $t -lt $keys.Count; $t++){
  $idx = ($startIdx + $t) % $keys.Count
  $key = $keys[$idx]
  Log "Trying Gemini key $($idx+1) of $($keys.Count)"
  $url = "https://generativelanguage.googleapis.com/v1beta/models/${Model}:generateContent?key=$key"
  try {
    $resp = Invoke-RestMethod -Uri $url -Method Post -Body $bodyJson -ContentType "application/json" -ErrorAction Stop -TimeoutSec 60
    $text = $resp.candidates[0].content.parts[0].text
    Log "OK key $($idx+1) ($($resp.usageMetadata.totalTokenCount) tokens)"
    $state = @{ lastIndex = $idx; lastSuccess = (Get-Date).ToString("o") } | ConvertTo-Json
    Set-Content $StateFile $state
    Write-Host $text
    exit 0
  } catch {
    $msg = $_.Exception.Message
    Log "FAILED key $($idx+1): $msg"
    if($msg -match "429|403|RESOURCE_EXHAUSTED|quota|rate|limit|exceeded|PERMISSION_DENIED|API_KEY_INVALID"){
      continue
    } else { continue }
  }
}
Write-Host "All Gemini keys exhausted."
exit 1
