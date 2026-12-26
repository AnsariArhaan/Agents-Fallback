# run-tests.ps1 - offline test suite for Agents-Fallback.
# Mocks the codex CLI and the HTTP APIs. No real keys, no network (except 127.0.0.1).
# Usage: pwsh ./tests/run-tests.ps1
$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$script:Pass = 0; $script:Fail = 0
function Test-Case($Name, [scriptblock]$Body) {
  try { & $Body; $script:Pass++; Write-Host "PASS  $Name" -ForegroundColor Green }
  catch { $script:Fail++; Write-Host "FAIL  $Name : $($_.Exception.Message)" -ForegroundColor Red }
}
function Assert($Cond, $Msg) { if (-not $Cond) { throw "assert failed: $Msg" } }

# --- Build an isolated copy of the repo in a temp dir -----------------------
$Work = Join-Path ([IO.Path]::GetTempPath()) ("af-test-" + [Guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $Work | Out-Null
Copy-Item (Join-Path $RepoRoot 'lib') -Destination $Work -Recurse
Copy-Item (Join-Path $RepoRoot '*.ps1') -Destination $Work
Copy-Item (Join-Path $RepoRoot 'fallback.config.json') -Destination $Work
Copy-Item (Join-Path $RepoRoot 'AGENTS.md') -Destination $Work
Write-Host "test sandbox: $Work"

# --- Fake codex CLI ----------------------------------------------------------
$BinDir = Join-Path $Work 'bin'
New-Item -ItemType Directory -Path $BinDir | Out-Null
$mockSh = @'
#!/usr/bin/env bash
if [ -f "$CODEX_HOME/fail_limit" ]; then echo "Error: 429 rate limit exceeded for this account" >&2; exit 1; fi
if [ -f "$CODEX_HOME/fail_fatal" ]; then echo "Error: unexpected argument --bogus" >&2; exit 2; fi
last="${@: -1}"
if [ -f "$CODEX_HOME/print_cwd" ]; then echo "cwd=$(pwd)"; if [ -f ./AGENTS.md ]; then echo "agents-md-visible"; fi; exit 0; fi
if [ -f "$CODEX_HOME/mention_limit" ]; then echo "codex-ok acct=$(basename "$CODEX_HOME") note: this answer mentions rate limit in prose"; exit 0; fi
echo "codex-ok acct=$(basename "$CODEX_HOME") prompt=$last"
'@
$mockPs1 = @'
$home_dir = $env:CODEX_HOME
if (Test-Path (Join-Path $home_dir 'fail_limit')) { [Console]::Error.WriteLine('Error: 429 rate limit exceeded for this account'); exit 1 }
if (Test-Path (Join-Path $home_dir 'fail_fatal')) { [Console]::Error.WriteLine('Error: unexpected argument --bogus'); exit 2 }
if (Test-Path (Join-Path $home_dir 'print_cwd')) { Write-Output "cwd=$((Get-Location).Path)"; if (Test-Path './AGENTS.md') { Write-Output 'agents-md-visible' }; exit 0 }
if (Test-Path (Join-Path $home_dir 'mention_limit')) { Write-Output "codex-ok acct=$(Split-Path -Leaf $home_dir) note: this answer mentions rate limit in prose"; exit 0 }
Write-Output "codex-ok acct=$(Split-Path -Leaf $home_dir) prompt=$($args[-1])"
'@
if ($env:OS -eq 'Windows_NT') {
  Set-Content (Join-Path $BinDir 'codex-mock.ps1') $mockPs1
  Set-Content (Join-Path $BinDir 'codex.cmd') "@echo off`r`npwsh -NoProfile -File `"%~dp0codex-mock.ps1`" %*"
} else {
  Set-Content (Join-Path $BinDir 'codex') $mockSh
  chmod +x (Join-Path $BinDir 'codex')
}
$sep = [IO.Path]::PathSeparator
$env:PATH = "$BinDir$sep$($env:PATH)"

function New-Accounts([int]$n) {
  $root = Join-Path $Work 'acctroot'
  foreach ($i in 1..$n) { New-Item -ItemType Directory -Path (Join-Path $root "acct$i") -Force | Out-Null }
  return $root
}
function Set-TestConfig([hashtable]$Over) {
  $cfg = Get-Content (Join-Path $Work 'fallback.config.json') -Raw | ConvertFrom-Json
  foreach ($k in $Over.Keys) { $cfg | Add-Member -NotePropertyName $k -NotePropertyValue $Over[$k] -Force }
  Set-Content (Join-Path $Work 'fallback.config.json') ($cfg | ConvertTo-Json -Depth 8)
}
function Reset-State {
  Get-ChildItem $Work -Filter '*_state.json' -ErrorAction SilentlyContinue | Remove-Item -Force
  Remove-Item (Join-Path $Work 'state.json') -ErrorAction SilentlyContinue
  Remove-Item (Join-Path $Work 'fallback.log') -ErrorAction SilentlyContinue
  Remove-Item (Join-Path $Work 'acctroot') -Recurse -Force -ErrorAction SilentlyContinue
}

# --- Unit: config + helpers ---------------------------------------------------
Import-Module (Join-Path $Work 'lib/FallbackCommon.psm1') -Force

Test-Case 'config loads and resolves ~ to the user home' {
  $cfg = Get-FallbackConfig -ConfigPath (Join-Path $Work 'fallback.config.json')
  Assert ($cfg.providerOrder[0] -eq 'codex') 'provider order'
  $r = Resolve-FallbackPath '~/.codex_accounts'
  Assert ($r -notlike '~*' -and $r -like '*codex_accounts*') "resolved: $r"
}

Test-Case 'rotatable classification: rotate on 429/401/quota, fail fast on 400/syntax' {
  Assert (Test-RotatableError -StatusCode 429 -ErrorText '') '429'
  Assert (Test-RotatableError -StatusCode 401 -ErrorText '') '401'
  Assert (Test-RotatableError -StatusCode $null -ErrorText 'RESOURCE_EXHAUSTED quota') 'quota text'
  Assert (-not (Test-RotatableError -StatusCode 400 -ErrorText 'bad request')) '400'
  Assert (-not (Test-RotatableError -StatusCode $null -ErrorText 'syntax error near unexpected token')) 'syntax'
}

# --- Codex rotation (mocked CLI) ----------------------------------------------
Test-Case 'codex: success on first healthy account, state saved' {
  Reset-State
  $root = New-Accounts 4
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1','acct2','acct3','acct4'); args=@() } }
  $out = & pwsh -NoProfile -File (Join-Path $Work 'codex-fallback.ps1') 'hello' 2>$null
  Assert ($LASTEXITCODE -eq 0) "exit 0, got: $out"
  Assert (($out | Out-String) -match 'codex-ok acct=acct1') "acct1 answered: $out"
  Assert (Test-Path (Join-Path $Work 'codex_state.json')) 'state file written'
}

Test-Case 'codex: rotates past a rate-limited account to the next one' {
  Reset-State
  $root = New-Accounts 4
  New-Item -ItemType File -Path (Join-Path $root 'acct1/fail_limit') -Force | Out-Null
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1','acct2','acct3','acct4'); args=@() } }
  $out = & pwsh -NoProfile -File (Join-Path $Work 'codex-fallback.ps1') 'hello' 2>$null
  Assert ($LASTEXITCODE -eq 0) "exit 0"
  Assert (($out | Out-String) -match 'codex-ok acct=acct2') "acct2 answered: $out"
}

Test-Case 'codex: fails fast on a non-rotatable error instead of burning all accounts' {
  Reset-State
  $root = New-Accounts 4
  New-Item -ItemType File -Path (Join-Path $root 'acct1/fail_fatal') -Force | Out-Null
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1','acct2','acct3','acct4'); args=@() } }
  $out = & pwsh -NoProfile -File (Join-Path $Work 'codex-fallback.ps1') 'hello' 2>&1
  Assert ($LASTEXITCODE -eq 1) "exit 1"
  $log = Get-Content (Join-Path $Work 'fallback.log') -Raw
  Assert ($log -match 'acct1') 'acct1 tried'
  Assert ($log -notmatch 'trying acct2') 'acct2 NOT tried after fatal error'
}

Test-Case 'codex: an answer that mentions rate limit but exits 0 is a SUCCESS' {
  Reset-State
  $root = New-Accounts 4
  New-Item -ItemType File -Path (Join-Path $root 'acct1/mention_limit') -Force | Out-Null
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1','acct2'); args=@() } }
  $out = & pwsh -NoProfile -File (Join-Path $Work 'codex-fallback.ps1') 'hello' 2>$null
  Assert ($LASTEXITCODE -eq 0) "exit 0"
  Assert (($out | Out-String) -match 'acct=acct1') "acct1 answer accepted despite prose: $out"
  Assert (Test-Path (Join-Path $Work 'codex_state.json')) 'state saved on prose-limit answer'
}

# --- Mock HTTP server for the API-key providers --------------------------------
$script:ReqLog = Join-Path $Work 'requests.log'
$Port = 8787
$script:HttpJob = Start-Job -ScriptBlock {
  param($Port, $ReqLog)
  $listener = New-Object System.Net.HttpListener
  $listener.Prefixes.Add("http://127.0.0.1:$Port/")
  $listener.Start()
  while ($true) {
    $ctx = $listener.GetContext()
    $req = $ctx.Request
    Add-Content $ReqLog ("{0} {1} apikey={2} auth={3}" -f $req.HttpMethod, $req.Url.AbsoluteUri, $req.Headers['x-goog-api-key'], $req.Headers['Authorization'])
    $body = New-Object IO.StreamReader($req.InputStream).ReadToEnd()
    $res = $ctx.Response
    $json = ''
    $status = 200
    if ($req.Url.AbsolutePath -match 'generateContent$') {
      $key = $req.Headers['x-goog-api-key']
      if ($key -eq 'good') { $json = '{"candidates":[{"content":{"parts":[{"text":"gemini-answer"}]}}]}' }
      elseif ($key -eq 'fatal') { $status = 400; $json = '{"error":{"message":"bad request"}}' }
      else { $status = 429; $json = '{"error":{"message":"RESOURCE_EXHAUSTED"}}' }
    } elseif ($req.Url.AbsolutePath -match 'chat/completions$') {
      if ($req.Headers['Authorization'] -eq 'Bearer good') { $json = '{"choices":[{"message":{"content":"chat-answer"}}]}' }
      else { $status = 429; $json = '{"error":{"message":"rate limited"}}' }
    } else { $status = 404; $json = '{}' }
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $res.StatusCode = $status
    $res.ContentType = 'application/json'
    $res.OutputStream.Write($bytes, 0, $bytes.Length)
    $res.Close()
  }
} -ArgumentList $Port, $script:ReqLog
Start-Sleep -Seconds 2

function Enable-TestProvider([string]$Name, [string[]]$Keys) {
  $cfg = Get-Content (Join-Path $Work 'fallback.config.json') -Raw | ConvertFrom-Json
  $p = $cfg.$Name
  $p.enabled = $true
  if ($Name -eq 'gemini') { $p.baseUrl = "http://127.0.0.1:$Port/v1beta" }
  else { $p.baseUrl = "http://127.0.0.1:$Port/v1" }
  Set-Content (Join-Path $Work 'fallback.config.json') ($cfg | ConvertTo-Json -Depth 8)
  Set-Content (Join-Path $Work $p.keysFile) ($Keys -join "`n")
}

# --- Gemini (mocked HTTP) ------------------------------------------------------
Test-Case 'gemini: rotates past a 429 key, key sent in header not URL' {
  Reset-State; Remove-Item $script:ReqLog -ErrorAction SilentlyContinue
  Enable-TestProvider 'gemini' @('bad','good')
  $out = & pwsh -NoProfile -File (Join-Path $Work 'gemini-fallback.ps1') 'hello' 2>$null
  Assert ($LASTEXITCODE -eq 0) "exit 0"
  Assert (($out | Out-String) -match 'gemini-answer') "answer: $out"
  $reqs = Get-Content $script:ReqLog -Raw
  Assert ($reqs -match 'apikey=good') 'good key used'
  Assert ($reqs -notmatch '[?&]key=') 'key never in URL query'
}

Test-Case 'gemini: fails fast on 400 without trying the next key' {
  Reset-State; Remove-Item $script:ReqLog -ErrorAction SilentlyContinue
  Enable-TestProvider 'gemini' @('fatal','good')
  $out = & pwsh -NoProfile -File (Join-Path $Work 'gemini-fallback.ps1') 'hello' 2>&1
  Assert ($LASTEXITCODE -eq 1) "exit 1"
  $reqs = Get-Content $script:ReqLog
  Assert ($reqs.Count -eq 1) "exactly one request made, got $($reqs.Count)"
}

Test-Case 'nvidia: chat-completions rotation via Bearer header' {
  Reset-State; Remove-Item $script:ReqLog -ErrorAction SilentlyContinue
  Enable-TestProvider 'nvidia' @('bad','good')
  $out = & pwsh -NoProfile -File (Join-Path $Work 'nvidia-fallback.ps1') 'hello' 2>$null
  Assert ($LASTEXITCODE -eq 0) "exit 0"
  Assert (($out | Out-String) -match 'chat-answer') "answer: $out"
  Assert ((Get-Content $script:ReqLog -Raw) -match 'auth=Bearer good') 'bearer header used'
}

# --- Full chain ---------------------------------------------------------------
Test-Case 'chain: codex all rate-limited -> falls through to gemini' {
  Reset-State
  $root = New-Accounts 2
  New-Item -ItemType File -Path (Join-Path $root 'acct1/fail_limit') -Force | Out-Null
  New-Item -ItemType File -Path (Join-Path $root 'acct2/fail_limit') -Force | Out-Null
  Enable-TestProvider 'gemini' @('good')
  $cfg = Get-Content (Join-Path $Work 'fallback.config.json') -Raw | ConvertFrom-Json
  $cfg.codex.accountsRoot = $root; $cfg.codex.accounts = @('acct1','acct2'); $cfg.codex.args = @()
  $cfg.providerOrder = @('codex','gemini')
  Set-Content (Join-Path $Work 'fallback.config.json') ($cfg | ConvertTo-Json -Depth 8)
  $out = & pwsh -NoProfile -File (Join-Path $Work 'agent-fallback.ps1') 'hello' 2>$null
  if ($LASTEXITCODE -ne 0) { Write-Host "DEBUG chain out: $out"; Write-Host (Get-Content (Join-Path $Work 'fallback.log') -Raw -ErrorAction SilentlyContinue); Write-Host "DEBUG reqs:"; Write-Host (Get-Content $script:ReqLog -Raw -ErrorAction SilentlyContinue); Write-Host "DEBUG keys:"; Write-Host (Get-Content (Join-Path $Work 'gemini_keys.txt') -Raw) }
  Assert ($LASTEXITCODE -eq 0) "exit 0"
  Assert (($out | Out-String) -match 'gemini-answer') "gemini answered the chain: $out"
}

Test-Case 'chain: everything down -> exit 1 with per-provider errors' {
  Reset-State
  $root = New-Accounts 1
  New-Item -ItemType File -Path (Join-Path $root 'acct1/fail_limit') -Force | Out-Null
  Enable-TestProvider 'gemini' @('bad')
  $cfg = Get-Content (Join-Path $Work 'fallback.config.json') -Raw | ConvertFrom-Json
  $cfg.codex.accountsRoot = $root; $cfg.codex.accounts = @('acct1'); $cfg.codex.args = @()
  $cfg.providerOrder = @('codex','gemini')
  Set-Content (Join-Path $Work 'fallback.config.json') ($cfg | ConvertTo-Json -Depth 8)
  $out = & pwsh -NoProfile -File (Join-Path $Work 'agent-fallback.ps1') 'hello' 2>&1
  Assert ($LASTEXITCODE -eq 1) "exit 1"
  Assert (($out | Out-String) -match 'codex' -and ($out | Out-String) -match 'gemini') 'both provider errors reported'
}

Test-Case 'jimmy: documented, off by default, no token shipped, last in chain' {
  $cfg = Get-FallbackConfig -ConfigPath (Join-Path $RepoRoot 'fallback.config.json')
  Assert (-not $cfg.jimmy.enabled) 'disabled by default'
  Assert ($cfg.jimmy.baseUrl -eq 'https://jimmy.aikit.club/v1') 'url'
  Assert ($cfg.jimmy.model -eq 'llama3.1-8B') 'model'
  Assert ([string]::IsNullOrEmpty($cfg.jimmy.apiKey)) 'no token shipped'
  Assert ($cfg.providerOrder[-1] -eq 'jimmy') 'last in chain'
}

Test-Case 'chain: codex down -> jimmy answers via Bearer header (mock server)' {
  Reset-State; Remove-Item $script:ReqLog -ErrorAction SilentlyContinue
  $root = New-Accounts 1
  New-Item -ItemType File -Path (Join-Path $root 'acct1/fail_limit') -Force | Out-Null
  $cfg = Get-Content (Join-Path $Work 'fallback.config.json') -Raw | ConvertFrom-Json
  $cfg.codex.accountsRoot = $root; $cfg.codex.accounts = @('acct1'); $cfg.codex.args = @()
  $cfg.providerOrder = @('codex','jimmy')
  $cfg.jimmy.baseUrl = "http://127.0.0.1:$Port/v1"; $cfg.jimmy.apiKey = 'good'
  Set-Content (Join-Path $Work 'fallback.config.json') ($cfg | ConvertTo-Json -Depth 8)
  $out = & pwsh -NoProfile -File (Join-Path $Work 'agent-fallback.ps1') 'hello' 2>$null
  Assert ($LASTEXITCODE -eq 0) 'exit 0'
  Assert (($out | Out-String) -match 'chat-answer') "jimmy answered: $out"
  Assert ((Get-Content $script:ReqLog -Raw) -match 'auth=Bearer good') 'bearer header used'
}


# --- Neutral cwd: codex must NOT run inside the repo (it would read AGENTS.md) -----
Test-Case 'codex: runs in a neutral working dir, never the repo (AGENTS.md not visible)' {
  Reset-State
  $root = New-Accounts 1
  New-Item -ItemType File -Path (Join-Path $root 'acct1/print_cwd') -Force | Out-Null
  $neutral = Join-Path $Work 'neutral-dir'
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1'); args=@(); workDir=$neutral } }
  Assert (Test-Path (Join-Path $Work 'AGENTS.md')) 'sandbox has an AGENTS.md next to the scripts'
  Push-Location $Work
  try { $out = (& pwsh -NoProfile -File (Join-Path $Work 'codex-fallback.ps1') 'hello' 2>$null | Out-String) } finally { Pop-Location }
  Assert ($LASTEXITCODE -eq 0) "exit 0: $out"
  Assert ($out -match 'cwd=') "mock reported cwd: $out"
  Assert ($out -match [regex]::Escape('neutral-dir')) "ran in configured neutral dir: $out"
  Assert ($out -notmatch 'agents-md-visible') "AGENTS.md must not be visible to codex: $out"
}

Test-Case 'codex: default neutral dir (no workDir in config) is also not the repo' {
  Reset-State
  $root = New-Accounts 1
  New-Item -ItemType File -Path (Join-Path $root 'acct1/print_cwd') -Force | Out-Null
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1'); args=@() } }
  Push-Location $Work
  try { $out = (& pwsh -NoProfile -File (Join-Path $Work 'codex-fallback.ps1') 'hello' 2>$null | Out-String) } finally { Pop-Location }
  Assert ($out -match 'agents-fallback-workdir') "default workdir used: $out"
  Assert ($out -notmatch 'agents-md-visible') 'AGENTS.md not visible'
}

# --- UTF-8 + friendly errors + secrets -------------------------------------------
Test-Case 'encoding: Initialize-FallbackEncoding sets UTF-8 and never throws' {
  Initialize-FallbackEncoding
  Assert ($global:OutputEncoding.WebName -eq 'utf-8') "OutputEncoding is $($global:OutputEncoding.WebName)"
}

Test-Case 'encoding: UTF-8 answer from codex survives the wrapper' {
  Reset-State
  $root = New-Accounts 1
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1'); args=@(); workDir=(Join-Path $Work 'neutral-dir') } }
  $out = & pwsh -NoProfile -File (Join-Path $Work 'codex-fallback.ps1') "couldn't caf$([char]0xE9)" 2>$null
  Assert ($LASTEXITCODE -eq 0) 'exit 0'
  Assert (($out | Out-String) -match "couldn't caf$([char]0xE9)") "apostrophe and accent intact: $out"
}

Test-Case 'friendly errors: login, key, quota, model, network, codex missing' {
  Assert ((Get-FriendlyError -Provider 'codex' -StatusCode $null -ErrorText 'Error: not logged in') -match 'not logged in') 'codex login'
  Assert ((Get-FriendlyError -Provider 'gemini' -StatusCode 403 -ErrorText 'x' -KeysFile 'gemini_keys.txt') -match 'gemini_keys.txt') 'key file named'
  Assert ((Get-FriendlyError -Provider 'nvidia' -StatusCode 429 -ErrorText '') -match 'rate limit') 'quota'
  Assert ((Get-FriendlyError -Provider 'openrouter' -StatusCode 404 -ErrorText '') -match 'model') 'model'
  Assert ((Get-FriendlyError -Provider 'jimmy' -StatusCode $null -ErrorText 'The operation has timed out') -match 'network') 'network'
  Assert ((Get-FriendlyError -Provider 'codex' -StatusCode $null -ErrorText "The term 'codex' is not recognized") -match 'npm i -g') 'codex missing'
}

Test-Case 'Hide-Secrets scrubs every key from text' {
  $t = Hide-Secrets 'bad key sk-ABCD1234 and tok-9999 here' @('sk-ABCD1234','tok-9999')
  Assert ($t -notmatch 'ABCD1234' -and $t -notmatch '9999') "scrubbed: $t"
}

# --- doctor: each provider tested separately, no keys printed ---------------------
Test-Case 'doctor codex: per-account PASS/FAIL lines, exit 1 when one account fails' {
  Reset-State
  $root = New-Accounts 2
  New-Item -ItemType File -Path (Join-Path $root 'acct2/fail_limit') -Force | Out-Null
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1','acct2'); args=@(); workDir=(Join-Path $Work 'neutral-dir') } }
  $out = (& pwsh -NoProfile -File (Join-Path $Work 'doctor.ps1') -Only codex 2>&1 | Out-String)
  Assert ($LASTEXITCODE -eq 1) "exit 1, got $LASTEXITCODE"
  Assert ($out -match '\[PASS\] codex acct1') "acct1 pass: $out"
  Assert ($out -match '\[FAIL\] codex acct2 - rate limit') "acct2 readable fail: $out"
}

Test-Case 'doctor codex: all accounts good -> exit 0; missing account folder -> readable FAIL' {
  Reset-State
  $root = New-Accounts 1
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1'); args=@(); workDir=(Join-Path $Work 'neutral-dir') } }
  $out = (& pwsh -NoProfile -File (Join-Path $Work 'doctor.ps1') -Only codex 2>&1 | Out-String)
  Assert ($LASTEXITCODE -eq 0) "exit 0: $out"
  Set-TestConfig @{ codex = @{ enabled=$true; accountsRoot=$root; accounts=@('acct1','acct9'); args=@(); workDir=(Join-Path $Work 'neutral-dir') } }
  $out = (& pwsh -NoProfile -File (Join-Path $Work 'doctor.ps1') -Only codex 2>&1 | Out-String)
  Assert ($out -match '\[FAIL\] codex acct9 - folder .* not found. Run install.ps1') "missing folder message: $out"
}

Test-Case 'doctor gemini: tests each key separately and never prints a key' {
  Reset-State; Remove-Item $script:ReqLog -ErrorAction SilentlyContinue
  Enable-TestProvider 'gemini' @('sekret-bad-key','good')
  $out = (& pwsh -NoProfile -File (Join-Path $Work 'doctor.ps1') -Only gemini 2>&1 | Out-String)
  Assert ($out -match '\[FAIL\] gemini key 1') "key 1 fails: $out"
  Assert ($out -match '\[PASS\] gemini key 2') "key 2 passes: $out"
  Assert ($out -notmatch 'sekret-bad-key') 'bad key not printed'
  Assert ($out -notmatch '(?m)good\s*$') 'good key not printed'
}

Test-Case 'doctor nvidia/openrouter/jimmy: SKIP when disabled or no keys, jimmy PASS via mock' {
  Reset-State; Remove-Item $script:ReqLog -ErrorAction SilentlyContinue
  $cfg = Get-Content (Join-Path $Work 'fallback.config.json') -Raw | ConvertFrom-Json
  $cfg.openrouter.enabled = $false
  $cfg.nvidia.enabled = $true; Remove-Item (Join-Path $Work $cfg.nvidia.keysFile) -ErrorAction SilentlyContinue
  $cfg.jimmy.enabled = $true; $cfg.jimmy.baseUrl = "http://127.0.0.1:$Port/v1"; $cfg.jimmy.apiKey = 'good'
  Set-Content (Join-Path $Work 'fallback.config.json') ($cfg | ConvertTo-Json -Depth 8)
  $o1 = (& pwsh -NoProfile -File (Join-Path $Work 'doctor.ps1') -Only openrouter 2>&1 | Out-String)
  Assert ($o1 -match '\[SKIP\] openrouter') "openrouter skipped: $o1"
  $o2 = (& pwsh -NoProfile -File (Join-Path $Work 'doctor.ps1') -Only nvidia 2>&1 | Out-String)
  Assert ($o2 -match '\[SKIP\] nvidia .*no keys') "nvidia no keys: $o2"
  $o3 = (& pwsh -NoProfile -File (Join-Path $Work 'doctor.ps1') -Only jimmy 2>&1 | Out-String)
  Assert ($LASTEXITCODE -eq 0) "jimmy exit 0: $o3"
  Assert ($o3 -match '\[PASS\] jimmy') "jimmy pass: $o3"
}

# --- Syntax check every shipped script ------------------------------------------
Test-Case 'all .ps1/.psm1 files parse without syntax errors' {
  $files = Get-ChildItem $RepoRoot -Recurse -Include *.ps1,*.psm1 | Where-Object { $_.FullName -notlike '*tests*' }
  foreach ($f in $files) {
    $errs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
    Assert ($errs.Count -eq 0) "$($f.Name): $($errs[0].Message)"
  }
}

# --- Cleanup + summary -----------------------------------------------------------
Stop-Job $script:HttpJob -ErrorAction SilentlyContinue; Remove-Job $script:HttpJob -Force -ErrorAction SilentlyContinue
Remove-Item $Work -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ""
Write-Host "passed: $script:Pass  failed: $script:Fail" -ForegroundColor Cyan
if ($script:Fail -gt 0) { exit 1 }
