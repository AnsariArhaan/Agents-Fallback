param(
  [Parameter(Mandatory=$true)] [string]$Prompt,
  [Parameter(ValueFromRemainingArguments=$true)] [string[]]$CodexArgs
)
$Accounts = @(
  "C:\Users\HP\.codex_accounts\acct1",
  "C:\Users\HP\.codex_accounts\acct2",
  "C:\Users\HP\.codex_accounts\acct3",
  "C:\Users\HP\.codex_accounts\acct4"
)
$StateFile = Join-Path $PSScriptRoot "state.json"
$LogFile = Join-Path $PSScriptRoot "fallback.log"
function Write-Log($msg) {
  $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm"), $msg
  Add-Content -Path $LogFile -Value $line
}
$startIdx = 0
if (Test-Path $StateFile) {
  try {
    $s = Get-Content $StateFile -Raw | ConvertFrom-Json
    if ($s.lastIndex -ge 0 -and $s.lastIndex -lt $Accounts.Count) { $startIdx = $s.lastIndex }
  } catch { $startIdx = 0 }
}
$order = @()
for ($i = $startIdx; $i -lt $Accounts.Count; $i++) { $order += $i }
for ($i = 0; $i -lt $startIdx; $i++) { $order += $i }
$lastError = ""
foreach ($idx in $order) {
  $env:CODEX_HOME = $Accounts[$idx]
  Write-Log "Trying acct$($idx+1) ($($Accounts[$idx]))"
  $lines = & codex exec --skip-git-repo-check $Prompt @CodexArgs 2>&1
  $code = $LASTEXITCODE
  $text = ($lines | Out-String)
  Write-Host $text
  $limit = $text -match 'rate limit|too many requests|429|usage limit|quota|insufficient|limit reached|exceeded|billing|credit|invalid_grant|token expired'
  if ($code -eq 0 -and -not $limit) {
    $text.Trim() | Add-Content -Path $LogFile
    $state = @{ lastIndex = $idx; lastAccount = $Accounts[$idx]; lastSuccess = (Get-Date).ToString("o") } | ConvertTo-Json
    Set-Content -Path $StateFile -Value $state
    Write-Log "acct$($idx+1) OK"
    exit 0
  } else {
    $lastError = $text.Trim()
    Write-Log "acct$($idx+1) FAILED code=$code : $lastError"
    Write-Host "acct$($idx+1) failed, shifting..."
  }
}
Write-Log "ALL FAILED: $lastError"
Write-Error "All 4 Codex accounts exhausted - check fallback.log"
exit 1
