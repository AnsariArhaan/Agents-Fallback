# FallbackCommon.psm1 - shared helpers for Agents-Fallback.
# Dot-sourced by the provider scripts and agent-fallback.ps1. Not run directly.

function Get-FallbackRoot {
  # Scripts live in the repo root; this module lives in /lib.
  return (Split-Path -Parent $PSScriptRoot)
}

function Get-FallbackUserConfigPath {
  # Per-machine settings live next to the config they override and stay git-ignored,
  # so a git pull never touches them.
  param([string]$ConfigPath)
  if (-not $ConfigPath) { $ConfigPath = Join-Path (Get-FallbackRoot) 'fallback.config.json' }
  return (Join-Path (Split-Path -Parent $ConfigPath) 'fallback.config.local.json')
}

function Merge-FallbackConfig {
  # Deep merge: nested objects merge key by key, everything else (arrays included)
  # is replaced by the override. Mutates and returns the base object.
  param($Base, $Override)
  if ($null -eq $Override -or $null -eq $Base) { return $Base }
  foreach ($prop in $Override.PSObject.Properties) {
    $val = $prop.Value
    if ($null -eq $val) { continue }
    $existing = $Base.PSObject.Properties[$prop.Name]
    if ($existing -and ($existing.Value -is [System.Management.Automation.PSCustomObject]) -and ($val -is [System.Management.Automation.PSCustomObject])) {
      Merge-FallbackConfig -Base $existing.Value -Override $val | Out-Null
    } else {
      $Base | Add-Member -NotePropertyName $prop.Name -NotePropertyValue $val -Force
    }
  }
  return $Base
}

function Get-FallbackConfig {
  # Repo defaults (tracked, a template) merged with this machine's local overrides.
  param([string]$ConfigPath, [string]$UserConfigPath)
  $root = Get-FallbackRoot
  if (-not $ConfigPath) { $ConfigPath = Join-Path $root 'fallback.config.json' }
  if (-not (Test-Path $ConfigPath)) { throw "Config file not found: $ConfigPath. Run install.ps1 first." }
  $cfg = Get-Content $ConfigPath -Raw | ConvertFrom-Json
  if (-not $UserConfigPath) { $UserConfigPath = Get-FallbackUserConfigPath -ConfigPath $ConfigPath }
  if (Test-Path $UserConfigPath) {
    $raw = Get-Content $UserConfigPath -Raw
    if ($raw -and $raw.Trim()) {
      try { $user = $raw | ConvertFrom-Json }
      catch { throw "Your local config is not valid JSON: $UserConfigPath. Fix or delete it, then retry. ($($_.Exception.Message))" }
      if ($user) { $cfg = Merge-FallbackConfig -Base $cfg -Override $user }
    }
  }
  return $cfg
}

function Write-FallbackJson {
  # UTF-8 without a BOM, written through a temp file, so a crash cannot leave a
  # half-written config behind.
  param($Object, [string]$Path)
  $json = $Object | ConvertTo-Json -Depth 12
  $dir = Split-Path -Parent $Path
  if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $tmp = "$Path.tmp"
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  [IO.File]::WriteAllText($tmp, $json + [Environment]::NewLine, $utf8)
  Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Set-FallbackUserSetting {
  # Sets one dotted path ('gemini.enabled', 'codex.accounts') in the local config
  # and leaves every other key alone.
  param([string]$Path, $Value, [string]$UserConfigPath)
  if (-not $Path) { throw 'Set-FallbackUserSetting needs a path like gemini.enabled.' }
  if (-not $UserConfigPath) { $UserConfigPath = Get-FallbackUserConfigPath }
  $doc = $null
  if (Test-Path $UserConfigPath) {
    $raw = Get-Content $UserConfigPath -Raw
    if ($raw -and $raw.Trim()) {
      try { $doc = $raw | ConvertFrom-Json }
      catch { throw "Your local config is not valid JSON: $UserConfigPath. Fix or delete it, then retry." }
    }
  }
  if (-not $doc) { $doc = New-Object System.Management.Automation.PSObject }
  $parts = @($Path.Split('.'))
  $node = $doc
  for ($i = 0; $i -lt ($parts.Count - 1); $i++) {
    $existing = $node.PSObject.Properties[$parts[$i]]
    if (-not $existing -or -not ($existing.Value -is [System.Management.Automation.PSCustomObject])) {
      $node | Add-Member -NotePropertyName $parts[$i] -NotePropertyValue (New-Object System.Management.Automation.PSObject) -Force
    }
    $node = $node.PSObject.Properties[$parts[$i]].Value
  }
  $node | Add-Member -NotePropertyName $parts[$parts.Count - 1] -NotePropertyValue $Value -Force
  Write-FallbackJson -Object $doc -Path $UserConfigPath
  return $UserConfigPath
}

function Add-FallbackKey {
  # Appends one API key to its provider's key file (deduped) and returns where it
  # went. The key is never echoed, logged, or written anywhere else.
  param([string]$Provider, [string]$Key, [string]$ConfigPath)
  if (-not $Provider) { throw 'Add-FallbackKey needs a provider name.' }
  $Key = "$Key".Trim()
  if (-not $Key) { throw 'That key is empty.' }
  if ($Key.Length -lt 8) { throw 'That key looks too short. Copy the whole key.' }
  $cfg = Get-FallbackConfig -ConfigPath $ConfigPath
  $p = $cfg.$Provider
  if (-not $p -or -not $p.keysFile) { throw "Unknown provider: $Provider" }
  $path = Join-Path (Get-FallbackRoot) $p.keysFile
  $existing = @(Read-KeyFile $path)
  if ($existing -contains $Key) { return @{ Path = $path; Added = $false; Count = $existing.Count } }
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  if (-not (Test-Path $path)) {
    [IO.File]::WriteAllText($path, "# One API key per line. Only used when '$Provider' is enabled in fallback.config.local.json." + [Environment]::NewLine, $utf8)
  }
  [IO.File]::AppendAllText($path, $Key + [Environment]::NewLine, $utf8)
  return @{ Path = $path; Added = $true; Count = ($existing.Count + 1) }
}

function Resolve-FallbackPath {
  # Expands ~ and %USERPROFILE%-style roots so no path is hardcoded to one machine.
  param([string]$Path)
  if ($Path -like '~*') {
    $homeDir = [Environment]::GetFolderPath('UserProfile')
    if (-not $homeDir) { $homeDir = $env:HOME }
    return (Join-Path $homeDir ($Path.Substring(1).TrimStart('/','\')))
  }
  return $Path
}

function Read-KeyFile {
  param([string]$Path)
  if (-not (Test-Path $Path)) { return @() }
  return @(Get-Content $Path | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' -and -not $_.StartsWith('#') })
}

function Get-RotationStart {
  param([string]$StateFile)
  if (Test-Path $StateFile) {
    try {
      $s = Get-Content $StateFile -Raw | ConvertFrom-Json
      $i = [int]$s.lastIndex
      if ($i -ge 0) { return $i }
    } catch { }
  }
  return 0
}

function Save-RotationState {
  param([string]$StateFile, [int]$Index, [string]$Note)
  $state = @{ lastIndex = $Index; lastSuccess = (Get-Date).ToString('o'); note = $Note } | ConvertTo-Json
  Set-Content -Path $StateFile -Value $state
}

function Write-FallbackLog {
  param([string]$LogFile, [string]$Message)
  $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
  Add-Content -Path $LogFile -Value $line
}

function Get-HttpStatusCode {
  # Best-effort extraction of an HTTP status code from a PowerShell error record.
  param([System.Management.Automation.ErrorRecord]$Err)
  try {
    if ($Err.Exception.Response -and $Err.Exception.Response.StatusCode) {
      return [int]$Err.Exception.Response.StatusCode
    }
  } catch { }
  return $null
}

function Test-RotatableError {
  <#
  Decides whether a failure justifies trying the NEXT account/key.
  Rotatable  = the account/key is the problem: rate limit, quota, auth, billing.
  Not rotatable = the REQUEST is the problem (bad prompt, bad model name, bad
  flags) or the network is down: every other account would fail the same way,
  so we fail fast instead of burning all accounts.
  #>
  param([Nullable[int]]$StatusCode, [string]$ErrorText)
  if ($StatusCode -in @(401, 403, 429)) { return $true }
  $t = ''
  if ($ErrorText) { $t = $ErrorText }
  $pat = 'rate limit|too many requests|429|usage limit|quota|RESOURCE_EXHAUSTED|limit reached|billing|insufficient|credit|invalid api key|API_KEY_INVALID|PERMISSION_DENIED|invalid_grant|token expired|unauthorized|authentication'
  if ($t -match $pat) {
    # A plain "exceeded" only counts with quota/limit context; the words above are specific enough.
    return $true
  }
  return $false
}

function Invoke-GeminiApi {
  # Key goes in the x-goog-api-key HEADER, never the URL, so it cannot leak into logs.
  param([string]$ApiKey, [string]$Model, [string]$Prompt, [string]$BaseUrl = 'https://generativelanguage.googleapis.com/v1beta', [int]$MaxOutputTokens = 8192)
  $uri = "$BaseUrl/models/${Model}:generateContent"
  $headers = @{ 'x-goog-api-key' = $ApiKey }
  $body = @{
    contents = @(@{ parts = @(@{ text = $Prompt }) })
    generationConfig = @{ maxOutputTokens = $MaxOutputTokens }
  } | ConvertTo-Json -Depth 8
  $resp = Invoke-RestMethod -Uri $uri -Method Post -Body $body -Headers $headers -ContentType 'application/json' -TimeoutSec 90 -ErrorAction Stop
  return $resp.candidates[0].content.parts[0].text
}

function Invoke-ChatCompletionsApi {
  # OpenAI-compatible endpoint: covers Nvidia NIM and OpenRouter.
  param([string]$ApiKey, [string]$BaseUrl, [string]$Model, [string]$Prompt, [int]$MaxTokens = 8192, [int]$TimeoutSec = 90)
  $headers = @{ Authorization = "Bearer $ApiKey" }
  $body = @{
    model = $Model
    messages = @(@{ role = 'user'; content = $Prompt })
    max_tokens = $MaxTokens
  } | ConvertTo-Json -Depth 8
  $resp = Invoke-RestMethod -Uri "$BaseUrl/chat/completions" -Method Post -Body $body -Headers $headers -ContentType 'application/json' -TimeoutSec $TimeoutSec -ErrorAction Stop
  return $resp.choices[0].message.content
}

function Initialize-FallbackEncoding {
  # Windows PowerShell 5.1 decodes native-command output with the OEM code page,
  # which turns UTF-8 text from codex into mojibake (couldn't -> couldnGGGt).
  # Force UTF-8 for console output and piped native output. Also enables TLS 1.2,
  # which 5.1 does not always negotiate by default. Safe to call repeatedly.
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
  try {
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [Console]::OutputEncoding = $utf8
    $global:OutputEncoding = $utf8
  } catch { }
}

function Get-DefaultCodexWorkDir {
  return (Join-Path ([IO.Path]::GetTempPath()) 'agents-fallback-workdir')
}

function Hide-Secrets {
  # Replaces every known secret value in a string with ***. Never log or print
  # text that has not been through this when keys could be inside it.
  param([string]$Text, [string[]]$Secrets)
  if (-not $Text) { return '' }
  foreach ($s in @($Secrets)) {
    if ($s -and $s.Length -ge 4) { $Text = $Text.Replace($s, '***') }
  }
  return $Text
}

function Get-FriendlyError {
  # Turns a raw provider failure into one readable line with the fix.
  param([string]$Provider, [Nullable[int]]$StatusCode, [string]$ErrorText, [string]$KeysFile)
  $t = ''
  if ($ErrorText) { $t = $ErrorText }
  if ($Provider -eq 'codex' -and $t -match 'not recognized|CommandNotFound|command not found|cannot find the file|No such file or directory') {
    return 'codex CLI not found. Install it with: npm i -g @openai/codex (then open a new PowerShell window).'
  }
  if ($Provider -eq 'ag' -and $t -match 'not recognized|CommandNotFound|command not found|cannot find the file|No such file or directory') {
    return 'Antigravity CLI not found. Install it with: irm https://antigravity.google/cli/install.ps1 | iex (then open a new PowerShell window).'
  }
  if ($Provider -eq 'ag' -and $t -match 'not signed in|sign in|login|log in|unauthorized|authentication|auth') {
    return 'not signed in to Antigravity CLI. Run: agy login (it opens a browser), then retry.'
  }
  $isAuth = ($StatusCode -in @(401, 403)) -or ($t -match 'invalid api key|API_KEY_INVALID|PERMISSION_DENIED|unauthorized|authentication|invalid_grant|token expired|refresh token|not logged in|log ?in|sign in|auth\.json')
  $isRate = ($StatusCode -eq 429) -or ($t -match 'rate limit|too many requests|usage limit|limit reached|quota|RESOURCE_EXHAUSTED|billing|insufficient|credit')
  if ($isRate -and -not $isAuth) {
    return 'rate limit or quota used up. Wait and retry, or add another account/key.'
  }
  if ($isAuth) {
    if ($Provider -eq 'codex') { return 'not logged in, or the login expired. Run install.ps1 again, or: $env:CODEX_HOME="<account folder>"; codex login' }
    if ($Provider -eq 'jimmy') { return 'the free endpoint rejected its token. It may be down or changed; Jimmy is only a last resort.' }
    $where = 'its keys file'
    if ($KeysFile) { $where = $KeysFile }
    return "API key rejected (wrong, revoked, or for another provider). Replace it in $where."
  }
  if ($StatusCode -eq 404 -or $t -match 'model.*(not found|does not exist|not supported)|\(404\)') {
    return 'model or URL not found. Check "model" and "baseUrl" for this provider in fallback.config.json.'
  }
  if ($t -match 'timed out|timeout|unable to connect|could not be resolved|name resolution|no such host|network|actively refused|connection') {
    return 'network problem or the provider is unreachable. Check your internet and retry.'
  }
  $short = $t.Trim()
  if ($short.Length -gt 240) { $short = $short.Substring(0, 240) + '...' }
  if (-not $short) { $short = 'unknown error (see fallback.log)' }
  return $short
}

function Invoke-CodexExec {
  # Runs the codex CLI for one account. Returns an object; caller decides rotation
  # from ExitCode + StdErr ONLY (never by regexing the normal answer text).
  # Runs inside a NEUTRAL working directory, never the repo: codex reads AGENTS.md
  # from its cwd, and this repo's AGENTS.md is setup instructions, which made
  # codex answer "setup check" instead of the prompt.
  param([string]$AccountDir, [string]$Prompt, [string[]]$ExtraArgs, [string]$WorkDir)
  if (-not $WorkDir) { $WorkDir = Get-DefaultCodexWorkDir }
  if (-not (Test-Path $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null }
  Initialize-FallbackEncoding
  $env:CODEX_HOME = $AccountDir
  Push-Location $WorkDir
  try {
    $argList = @('exec') + @($ExtraArgs) + @($Prompt)
    $tmpErr = [IO.Path]::GetTempFileName()
    try {
      $stdoutText = & codex @argList 2>$tmpErr | Out-String
      $code = $LASTEXITCODE
      $stderrText = (Get-Content $tmpErr -Raw)
    } catch {
      return @{ ExitCode = 127; StdOut = ''; StdErr = $_.Exception.Message }
    } finally {
      Remove-Item $tmpErr -ErrorAction SilentlyContinue
    }
    return @{ ExitCode = $code; StdOut = $stdoutText; StdErr = $stderrText }
  } finally {
    Pop-Location
    $env:CODEX_HOME = $null
  }
}

Export-ModuleMember -Function *-*
