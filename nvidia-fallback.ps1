param([Parameter(Mandatory=$true, ValueFromRemainingArguments=$true)][string[]]$P)
$Prompt = $P -join " "
$KeysFile = Join-Path $PSScriptRoot "nvidia_keys.txt"
$StateFile = Join-Path $PSScriptRoot "nvidia_state.json"
$LogFile = Join-Path $PSScriptRoot "nvidia.log"
function Log($m){ Add-Content $LogFile "$(Get-Date -Format 'HH:mm:ss') $m" }
$keys = @(Get-Content $KeysFile | ForEach-Object{$_.Trim()}|Where-Object{$_ -ne ""})
if($keys.Count -eq 0){ Write-Host "No keys"; exit 1 }
$startIdx=0
if(Test-Path $StateFile){ try{$s=Get-Content $StateFile -Raw|ConvertFrom-Json;$startIdx=[int]$s.lastIndex}catch{} }
$body = @{model="nvidia/nemotron-3.5-bolt-e4b";messages=@(@{role="user";content=$Prompt});temperature=0.2;max_tokens=500}|ConvertTo-Json -Depth 5
for($t=0;$t -lt $keys.Count;$t++){
  $idx=($startIdx+$t)%$keys.Count; $key=$keys[$idx]
  Log "Trying Nvidia key $($idx+1)"
  try{
    $headers=@{Authorization="Bearer $key";"Content-Type"="application/json"}
    $resp=Invoke-RestMethod -Uri "https://integrate.api.nvidia.com/v1/chat/completions" -Method Post -Body $body -Headers $headers -ErrorAction Stop -TimeoutSec 60
    $ans=$resp.choices[0].message.content
    Log "OK key $($idx+1)"
    Set-Content $StateFile (@{lastIndex=$idx;lastSuccess=(Get-Date).ToString("o")}|ConvertTo-Json)
    Write-Host $ans; exit 0
  }catch{ Log "FAILED key $($idx+1): $($_.Exception.Message)"; continue }
}
Write-Host "All Nvidia keys exhausted."; exit 1
