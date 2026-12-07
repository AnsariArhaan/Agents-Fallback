# FallbackCommon.psm1 - shared helpers for Agents-Fallback.
# Dot-sourced by the provider scripts and agent-fallback.ps1. Not run directly.

function Get-FallbackRoot {
  # Scripts live in the repo root; this module lives in /lib.
  return (Split-Path -Parent $PSScriptRoot)
}

function Get-FallbackConfig {
  param([string]$ConfigPath)
  $root = Get-FallbackRoot
  if (-not $ConfigPath) { $ConfigPath = Join-Path $root 'fallback.config.json' }
  if (-not (Test-Path $ConfigPath)) { throw "Config file not found: $ConfigPath. Run install.ps1 first." }
  $cfg = Get-Content $ConfigPath -Raw | ConvertFrom-Json
  return $cfg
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

function Invoke-CodexExec {
  # Runs the codex CLI for one account. Returns an object; caller decides rotation
  # from ExitCode + StdErr ONLY (never by regexing the normal answer text).
  param([string]$AccountDir, [string]$Prompt, [string[]]$ExtraArgs)
  $env:CODEX_HOME = $AccountDir
  try {
    $argList = @('exec') + @($ExtraArgs) + @($Prompt)
    $tmpErr = [IO.Path]::GetTempFileName()
    try {
      $stdoutText = & codex @argList 2>$tmpErr | Out-String
      $code = $LASTEXITCODE
      $stderrText = (Get-Content $tmpErr -Raw)
    } finally {
      Remove-Item $tmpErr -ErrorAction SilentlyContinue
    }
    return @{ ExitCode = $code; StdOut = $stdoutText; StdErr = $stderrText }
  } finally {
    $env:CODEX_HOME = $null
  }
}

Export-ModuleMember -Function *-*
