param([Parameter(Mandatory=$true, ValueFromRemainingArguments=$true)][string[]]$P)
$Prompt = $P -join " "
$KeysFile = Join-Path $PSScriptRoot "openrouter_keys.txt"
$StateFile = Join-Path $PSScriptRoot "openrouter_state.json"
$LogFile = Join-Path $PSScriptRoot "openrouter.log"
function Log($m){ Add-Content $LogFile "$(Get-Date -Format 'HH:mm:ss') $m" }
$keys = @(Get-Content $KeysFile | ForEach-Object{$_.Trim()}|Where-Object{$_ -ne ""})
if($keys.Count -eq 0){ Write-Host "No keys"; exit 1 }
$body = @{model="openrouter/free";messages=@(@{role="user";content=$Prompt});max_tokens=500}|ConvertTo-Json -Depth 5
for($i=0;$i -lt $keys.Count;$i++){
  $key=$keys[$i]
  Log "Trying OpenRouter key $($i+1)"
  try{
    $headers=@{Authorization="Bearer $key";"Content-Type"="application/json"}
    $resp=Invoke-RestMethod -Uri "https://openrouter.ai/api/v1/chat/completions" -Method Post -Body $body -Headers $headers -ErrorAction Stop -TimeoutSec 60
    $ans=$resp.choices[0].message.content
    Log "OK key $($i+1)"
    Set-Content $StateFile (@{lastIndex=$i;lastSuccess=(Get-Date).ToString("o")}|ConvertTo-Json)
    Write-Host $ans; exit 0
  }catch{ Log "FAILED key $($i+1): $($_.Exception.Message)"; continue }
}
Write-Host "OpenRouter exhausted."; exit 1
