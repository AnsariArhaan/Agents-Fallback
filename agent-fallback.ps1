param([Parameter(Mandatory=$true, ValueFromRemainingArguments=$true)][string[]]$P)
$Prompt = $P -join " "
$CodexAccts = @("C:\Users\HP\.codex_accounts\acct1","C:\Users\HP\.codex_accounts\acct2","C:\Users\HP\.codex_accounts\acct3","C:\Users\HP\.codex_accounts\acct4")
$CodexState = Join-Path $PSScriptRoot "state.json"
$KeysFile = Join-Path $PSScriptRoot "gemini_keys.txt"
$GemState = Join-Path $PSScriptRoot "gemini_state.json"
$NvKeys = Join-Path $PSScriptRoot "nvidia_keys.txt"
$NvState = Join-Path $PSScriptRoot "nvidia_state.json"
$OrKeys = Join-Path $PSScriptRoot "openrouter_keys.txt"
$OrState = Join-Path $PSScriptRoot "openrouter_state.json"
$Log = Join-Path $PSScriptRoot "fallback.log"
function Log($m){ Add-Content $Log "$(Get-Date -Format 'HH:mm:ss') $m" }
function Get-Keys($f){ if(!(Test-Path $f)){ return @() }; return @(Get-Content $f | ForEach-Object{$_.Trim()} | Where-Object{$_ -ne ""}) }
function Get-Start($f){ if(Test-Path $f){ try{ $s=Get-Content $f -Raw|ConvertFrom-Json; return [int]$s.lastIndex }catch{} }; return 0 }
function Save-State($f,$idx){ Set-Content $f (@{lastIndex=$idx;lastSuccess=(Get-Date).ToString("o")}|ConvertTo-Json) }
$CodePat = "write|implement|fix|debug|code|create|build|refactor|run|execute|function|class|script|git"
$IsCode = $Prompt -match $CodePat
if($IsCode){ Log "Routing: Codex (coding) - $Prompt" } else { Log "Routing: Jimmy->Gemini (small) - $Prompt" }
function Try-Jimmy {
  Log "Trying Jimmy (small, llama3.1-8B)"
  try{
    $headers=@{Authorization="Bearer tarun-fallback"}
    $body=@{model="llama3.1-8B";messages=@(@{role="user";content=$Prompt});max_tokens=800}|ConvertTo-Json -Depth 5
    $r=Invoke-RestMethod -Uri "https://jimmy.aikit.club/v1/chat/completions" -Method Post -Body $body -Headers $headers -ContentType "application/json" -TimeoutSec 30 -ErrorAction Stop
    $ans=$r.choices[0].message.content
    if(-not $ans){ throw "empty response" }
    Log "Jimmy OK"
    Write-Host $ans; return $true
  }catch{ Log "Jimmy FAILED: $($_.Exception.Message)"; return $false }
}
function Try-Gemini {
  $keys = Get-Keys $KeysFile
  if($keys.Count -eq 0){ Log "Gemini: no keys"; return $false }
  $start = Get-Start $GemState
  $body = @{contents=@(@{parts=@(@{text=$Prompt})})}|ConvertTo-Json -Depth 5
  for($t=0;$t -lt $keys.Count;$t++){
    $idx=($start+$t)%$keys.Count; $key=$keys[$idx]
    Log "Trying Gemini key $($idx+1)"
    try{
      $r = Invoke-RestMethod -Uri "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:generateContent?key=$key" -Method Post -Body $body -ContentType "application/json" -TimeoutSec 60 -ErrorAction Stop
      $ans = $r.candidates[0].content.parts[0].text
      Log "Gemini key $($idx+1) OK"
      Save-State $GemState $idx
      Write-Host $ans; return $true
    }catch{ Log "Gemini key $($idx+1) FAILED: $($_.Exception.Message)"; continue }
  }
  return $false
}
function Try-Nvidia {
  $keys = Get-Keys $NvKeys
  if($keys.Count -eq 0){ Log "Nvidia: no keys"; return $false }
  $start = Get-Start $NvState
  $body = @{model="nvidia/nemotron-3.5-bolt-e4b";messages=@(@{role="user";content=$Prompt});max_tokens=800}|ConvertTo-Json -Depth 5
  for($t=0;$t -lt $keys.Count;$t++){
    $idx=($start+$t)%$keys.Count; $key=$keys[$idx]
    Log "Trying Nvidia key $($idx+1)"
    try{
      $headers=@{Authorization="Bearer $key"}
      $r = Invoke-RestMethod -Uri "https://integrate.api.nvidia.com/v1/chat/completions" -Method Post -Body $body -Headers $headers -ContentType "application/json" -TimeoutSec 60 -ErrorAction Stop
      $ans = $r.choices[0].message.content
      Log "Nvidia key $($idx+1) OK"
      Save-State $NvState $idx
      Write-Host $ans; return $true
    }catch{ Log "Nvidia key $($idx+1) FAILED: $($_.Exception.Message)"; continue }
  }
  return $false
}
function Try-OpenRouter {
  $keys = Get-Keys $OrKeys
  if($keys.Count -eq 0){ Log "OpenRouter: no keys"; return $false }
  $start = Get-Start $OrState
  $body = @{model="openrouter/free";messages=@(@{role="user";content=$Prompt});max_tokens=800}|ConvertTo-Json -Depth 5
  for($t=0;$t -lt $keys.Count;$t++){
    $idx=($start+$t)%$keys.Count; $key=$keys[$idx]
    Log "Trying OpenRouter key $($idx+1)"
    try{
      $headers=@{Authorization="Bearer $key"}
      $r = Invoke-RestMethod -Uri "https://openrouter.ai/api/v1/chat/completions" -Method Post -Body $body -Headers $headers -ContentType "application/json" -TimeoutSec 60 -ErrorAction Stop
      $ans = $r.choices[0].message.content
      Log "OpenRouter key $($idx+1) OK"
      Save-State $OrState $idx
      Write-Host $ans; return $true
    }catch{ Log "OpenRouter key $($idx+1) FAILED: $($_.Exception.Message)"; continue }
  }
  return $false
}
function Try-Codex {
  $LimitPat = "rate limit|too many requests|429|usage limit|quota|insufficient|limit reached|exceeded|billing|credit|invalid_grant|token expired"
  $start = Get-Start $CodexState
  $order=@()
  for($i=$start;$i -lt $CodexAccts.Count;$i++){ $order+=$i }
  for($i=0;$i -lt $start;$i++){ $order+=$i }
  foreach($idx in $order){
    $acct=$CodexAccts[$idx]
    $env:CODEX_HOME=$acct
    Log "Trying Codex acct$($idx+1)"
    $out = & codex exec --skip-git-repo-check $Prompt 2>&1 | Out-String
    if($LASTEXITCODE -ne 0 -or $out -match $LimitPat){ Log "Codex acct$($idx+1) FAILED"; continue }
    Log "Codex acct$($idx+1) OK"
    Save-State $CodexState $idx
    Write-Host $out
    $env:CODEX_HOME=""
    return $true
  }
  $env:CODEX_HOME=""
  return $false
}
$ok=$false
if($IsCode){
  if(Try-Codex){ $ok=$true }
  elseif(Try-Gemini){ $ok=$true }
  elseif(Try-Nvidia){ $ok=$true }
  elseif(Try-OpenRouter){ $ok=$true }
} else {
  if(Try-Jimmy){ $ok=$true }
  elseif(Try-Gemini){ $ok=$true }
  elseif(Try-Nvidia){ $ok=$true }
  elseif(Try-OpenRouter){ $ok=$true }
  elseif(Try-Codex){ $ok=$true }
}
if(-not $ok){ Write-Host "All providers exhausted."; Log "ALL FAILED"; exit 1 }
exit 0
