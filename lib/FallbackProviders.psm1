# FallbackProviders.psm1 - one function per provider. Each returns:
#   @{ Ok = <bool>; Text = <answer>; Error = <string>; Provider = <name> }
# Rotation across accounts/keys happens INSIDE a provider, only on
# account-specific failures (Test-RotatableError). Request problems fail fast.

Import-Module (Join-Path $PSScriptRoot 'FallbackCommon.psm1') -Force

function Invoke-CodexFallback {
  param($Cfg)
  $root = Get-FallbackRoot
  $log = Join-Path $root $Cfg.logFile
  $stateFile = Join-Path $root 'codex_state.json'
  $acctsRoot = Resolve-FallbackPath $Cfg.codex.accountsRoot
  $accounts = @($Cfg.codex.accounts | ForEach-Object { Join-Path $acctsRoot $_ })
  if ($accounts.Count -eq 0) { return @{ Ok=$false; Text=''; Error='codex: no accounts configured'; Provider='codex' } }
  $start = Get-RotationStart $stateFile
  $order = @()
  for ($i = $start; $i -lt $accounts.Count; $i++) { $order += $i }
  for ($i = 0; $i -lt $start; $i++) { $order += $i }
  $lastErr = ''
  foreach ($idx in $order) {
    $acct = $accounts[$idx]
    Write-FallbackLog $log "codex: trying $($Cfg.codex.accounts[$idx])"
    $r = Invoke-CodexExec -AccountDir $acct -Prompt $Cfg.prompt -ExtraArgs @($Cfg.codex.args)
    if ($r.ExitCode -eq 0) {
      Save-RotationState $stateFile $idx 'codex'
      Write-FallbackLog $log "codex: $($Cfg.codex.accounts[$idx]) OK"
      return @{ Ok=$true; Text=$r.StdOut; Error=''; Provider='codex' }
    }
    $lastErr = ($r.StdErr, $r.StdOut | Where-Object { $_ } | Select-Object -First 1)
    Write-FallbackLog $log "codex: $($Cfg.codex.accounts[$idx]) failed exit=$($r.ExitCode): $lastErr"
    $rotatable = Test-RotatableError -StatusCode $null -ErrorText $r.StdErr
    if (-not $rotatable) {
      # Request/setup problem: burning the other accounts would not help.
      return @{ Ok=$false; Text=''; Error="codex: $lastErr"; Provider='codex' }
    }
  }
  return @{ Ok=$false; Text=''; Error="codex: all accounts exhausted. Last: $lastErr"; Provider='codex' }
}

function Invoke-KeyRotatingProvider {
  # Shared loop for the API-key providers (gemini, nvidia, openrouter).
  param([string]$Name, $Cfg)
  $root = Get-FallbackRoot
  $log = Join-Path $root $Cfg.logFile
  $p = $Cfg.$Name
  $keysFile = Join-Path $root $p.keysFile
  $stateFile = Join-Path $root ($Name + '_state.json')
  $keys = @(Read-KeyFile $keysFile)
  if ($keys.Count -eq 0) { return @{ Ok=$false; Text=''; Error="${Name}: no keys in $($p.keysFile)"; Provider=$Name } }
  $start = Get-RotationStart $stateFile
  $lastErr = ''
  for ($t = 0; $t -lt $keys.Count; $t++) {
    $idx = ($start + $t) % $keys.Count
    Write-FallbackLog $log ("{0}: trying key {1} of {2}" -f $Name, ($idx+1), $keys.Count)
    try {
      if ($Name -eq 'gemini') {
        $text = Invoke-GeminiApi -ApiKey $keys[$idx] -Model $p.model -Prompt $Cfg.prompt -BaseUrl $p.baseUrl -MaxOutputTokens $p.maxOutputTokens
      } else {
        $text = Invoke-ChatCompletionsApi -ApiKey $keys[$idx] -BaseUrl $p.baseUrl -Model $p.model -Prompt $Cfg.prompt -MaxTokens $p.maxTokens
      }
      Save-RotationState $stateFile $idx $Name
      Write-FallbackLog $log "${Name}: key $($idx+1) OK"
      return @{ Ok=$true; Text=$text; Error=''; Provider=$Name }
    } catch {
      $status = Get-HttpStatusCode $_
      $msg = $_.Exception.Message
      $lastErr = $msg
      Write-FallbackLog $log "${Name}: key $($idx+1) failed ($status): $msg"
      $rotatable = Test-RotatableError -StatusCode $status -ErrorText $msg
      if (-not $rotatable) {
        return @{ Ok=$false; Text=''; Error="${Name}: $msg"; Provider=$Name }
      }
    }
  }
  return @{ Ok=$false; Text=''; Error="${Name}: all keys exhausted. Last: $lastErr"; Provider=$Name }
}

function Invoke-JimmyFallback {
  # Free community endpoint (small llama3.1-8B). One static bearer token from the
  # config, no key rotation. Restored as it was in the original agent-fallback.ps1.
  param($Cfg)
  $root = Get-FallbackRoot
  $log = Join-Path $root $Cfg.logFile
  $p = $Cfg.jimmy
  Write-FallbackLog $log "jimmy: trying $($p.model)"
  try {
    $text = Invoke-ChatCompletionsApi -ApiKey $p.apiKey -BaseUrl $p.baseUrl -Model $p.model -Prompt $Cfg.prompt -MaxTokens $p.maxTokens -TimeoutSec $p.timeoutSec
    if (-not $text) { throw 'empty response' }
    Write-FallbackLog $log 'jimmy: OK'
    return @{ Ok=$true; Text=$text; Error=''; Provider='jimmy' }
  } catch {
    Write-FallbackLog $log "jimmy: failed: $($_.Exception.Message)"
    return @{ Ok=$false; Text=''; Error="jimmy: $($_.Exception.Message)"; Provider='jimmy' }
  }
}

function Invoke-GeminiFallback     { param($Cfg) return Invoke-KeyRotatingProvider -Name 'gemini' -Cfg $Cfg }
function Invoke-NvidiaFallback     { param($Cfg) return Invoke-KeyRotatingProvider -Name 'nvidia' -Cfg $Cfg }
function Invoke-OpenRouterFallback { param($Cfg) return Invoke-KeyRotatingProvider -Name 'openrouter' -Cfg $Cfg }

Export-ModuleMember -Function *-*
