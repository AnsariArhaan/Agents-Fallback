# Agents-Fallback

One prompt in, one answer out. It tries your providers in order and moves to the
next one when an account is rate-limited, out of quota, or signed out:

**Codex CLI (any number of logged-in accounts) -> Antigravity CLI -> Gemini API keys -> Nvidia NIM keys -> OpenRouter keys -> Jimmy (off by default)**

Useful when the free quota on one account runs out mid-day and your own scripts
or agents should keep working. Everything runs locally: the wrapper is a
PowerShell script, your keys sit in files on your machine, and nothing talks to a
server of ours, because there isn't one.

## Install (Windows)

One command in PowerShell. It needs `git`, and Node.js if you do not have the
Codex CLI yet:

```powershell
irm https://raw.githubusercontent.com/AnsariArhaan/Agents-Fallback/main/bootstrap.ps1 | iex
```

That clones the repo into `~/Agents-Fallback` and starts the installer. It asks,
in this order:

1. **How many Codex CLI logins** you want. It opens a browser once per login. Use
   a **different ChatGPT account for each one**; the same account twice adds no
   quota. Your answer is saved, so a re-run only asks about accounts that are not
   signed in yet.
2. **Antigravity CLI** (optional). If `agy` is installed it offers a sign-in; if
   not, it offers to install it and you can skip.
3. **API keys** for Gemini, Nvidia and OpenRouter, as many as you want, one at a
   time. Each key is checked with a tiny request as you paste it.
4. **A health check**: `doctor.ps1` sends one small prompt to every account and
   every key and prints PASS / FAIL / SKIP per item.

Prefer not to pipe a script into `iex`? The same thing by hand:

```powershell
git clone https://github.com/AnsariArhaan/Agents-Fallback.git
cd Agents-Fallback
powershell -ExecutionPolicy Bypass -File install.ps1
```

Unattended, for a script or an AI agent:

```powershell
powershell -ExecutionPolicy Bypass -File install.ps1 -Yes -Accounts 1 -SkipAg -SkipKeys
powershell -ExecutionPolicy Bypass -File install.ps1 -KeysFile mykeys.txt
```

`-KeysFile` is one key per line as `provider<TAB>key`, where provider is `gemini`,
`nvidia` or `openrouter`, and `#` starts a comment. `-Yes` never opens a browser or
asks for a key; use `-KeysFile` for keys in unattended runs.

## Use it

```powershell
powershell -ExecutionPolicy Bypass -File agent-fallback.ps1 "say hello in one line"
```

Or install the short command, which puts this folder on your user PATH:

```powershell
powershell -ExecutionPolicy Bypass -File install.ps1 -AddToPath
af "say hello in one line"
```

Exit code `0` means a provider answered and the answer is on stdout. Exit code `1`
means everything failed; the reasons are printed and the full run is in
`fallback.log`.

One provider only: `codex-fallback.ps1`, `ag-fallback.ps1`, `gemini-fallback.ps1`,
`nvidia-fallback.ps1`, `openrouter-fallback.ps1` (same arguments).

Codex always runs in a neutral temp folder, so it never picks up an `AGENTS.md` or
other project files from the folder you called the wrapper from. Output is forced
to UTF-8, so Windows PowerShell 5.1 does not garble characters like `'`.

## Where your keys live

In this folder, one file per provider, one key per line:

```
gemini_keys.txt      nvidia_keys.txt      openrouter_keys.txt
```

Those files are git-ignored, never printed, and never written to `fallback.log`.
The only place a key is sent is that provider's own API. Gemini keys go in the
`x-goog-api-key` header, never in the URL, so they cannot leak into a log through
a request line.

Your settings (how many accounts, which providers are on) live in
`fallback.config.local.json`, also git-ignored. The repo's `fallback.config.json`
stays a template, so `git pull` never overwrites your setup and your edits never
block an update.

## Use only your own accounts

This tool rotates between accounts **you already own**: the ChatGPT accounts you
use on Codex, the API keys from your own free tiers. It is not a way to farm quota
with throwaway accounts. Dummy accounts get banned, and a public repo that
encourages it gets reported and taken down. Do not do it.

## Providers

| Provider | What you need | Default model | Notes |
| --- | --- | --- | --- |
| `codex` | `codex` CLI, logged in once per account folder | the CLI's own default | Free quota per ChatGPT account. Each login is its own `CODEX_HOME` under `~/.codex_accounts/acctN`. |
| `ag` | Antigravity CLI (`agy`) signed in | the CLI's own default | One Google account per machine, no rotation. The wrapper asks for an answer only. |
| `gemini` | Key from https://aistudio.google.com/apikey | `gemini-3.5-flash-lite` | Free tier per key. `gemini-2.5-flash` is deprecated and re-routes to 3.5 Flash-Lite, so the default is explicit. |
| `nvidia` | Key from https://build.nvidia.com | `nvidia/nemotron-3-ultra-550b-a55b` | Free trial endpoints, retired often. If one 404s, pick another model on that site and set it in your local config. |
| `openrouter` | Key from https://openrouter.ai/keys | `openrouter/free` | That id is OpenRouter's free-models router: it picks a free model per request. |
| `jimmy` | your own token | `llama3.1-8B` | Off by default, no token shipped. An unofficial endpoint, documented but not in the default chain. If you run your own, set `jimmy.enabled` and `jimmy.apiKey` in your local config. |

## Antigravity CLI

Antigravity CLI has a headless mode (`agy -p "prompt"`), so it works as a provider
between Codex and Gemini. Two things differ from the API providers:

- **One account per machine.** `agy` keeps a single Google session in your system
  keyring, so there is nothing to rotate: it is one provider, not four accounts.
- **It is an agent, not a chat endpoint.** The wrapper passes
  `--disable-slash-commands` and a `--print-timeout`, and asks for an answer only.
  For plain prompts that is what you want; do not expect it to edit files for you
  through this wrapper.

Check it any time with `agy login --status` (exit 0 means signed in) and
`agy usage` (your quota). If you do not have it, the installer offers to run the
official install line, which is also here:

```powershell
irm https://antigravity.google/cli/install.ps1 | iex
```

## Doctor

```powershell
powershell -ExecutionPolicy Bypass -File doctor.ps1
powershell -ExecutionPolicy Bypass -File doctor.ps1 -Only codex
powershell -ExecutionPolicy Bypass -File doctor.ps1 -Json
```

One line per account and per key, keys masked as `key 1`, `key 2`. Exit code 0
means nothing failed and at least one provider passed. `-Lenient` exits 0 when at
least one provider works even if another fails (the installer uses that).

```
[PASS] codex acct1 - 6.2s
[FAIL] codex acct2 - not logged in, or the login expired. Run install.ps1 again
[SKIP] ag - agy not installed (optional)
[SKIP] gemini - enabled but no keys in gemini_keys.txt
```

Each run makes one small real request per account or key, so it counts against
your quotas. Use `-Only` when you only care about one provider.

## How rotation decides

- Rotates to the next account or key only on account-specific failures: rate limit
  (429), quota exhausted, auth errors (401/403), billing or credit.
- Fails fast on request problems (bad flags, bad model, bad prompt shape): every
  other account would fail the same way, so it does not burn them.
- Codex and ag are judged by exit code plus stderr, never by pattern-matching the
  answer text, so an answer that merely mentions "limit" is not a failure.
- The last working account or key is remembered (`*_state.json`) and tried first
  next time.
- A provider with no keys, or a CLI that is not installed, is skipped without
  being reported as a failure.

## Configure

`fallback.config.json` in the repo is the template. Your own overrides go in
`fallback.config.local.json`, which is git-ignored and merged over the template
key by key:

```json
{
  "codex": { "accounts": ["acct1", "acct2"] },
  "gemini": { "enabled": false },
  "nvidia": { "model": "nvidia/some-other-model" }
}
```

- `providerOrder`: the chain order. Remove or reorder entries freely.
- `enabled`: turn a provider on or off without deleting its settings.
- `codex.accountsRoot` / `codex.accounts`: where the account folders live (`~` is
  your home folder).
- `model`: per provider. A wrong model name fails fast instead of burning
  accounts, and the error says which key to fix.
- `ag.printTimeout`: the CLI's own time limit for one headless turn.

## Update and uninstall

```powershell
# update: your local config and keys are untouched
irm https://raw.githubusercontent.com/AnsariArhaan/Agents-Fallback/main/bootstrap.ps1 | iex

# uninstall
Remove-Item -Recurse -Force ~/Agents-Fallback
Remove-Item -Recurse -Force ~/.codex_accounts
```

The second line only if you do not use those account folders elsewhere. If you
used `-AddToPath`, also remove the folder from your user PATH.

## Integrate it into your own app

Your app runs the wrapper as a subprocess and reads stdout. Copy one of the three
examples in `examples/`: PowerShell, Python or Node. Each is about ten lines: pass
the prompt, get the answer back, get an exception if every provider failed.

## Tests

```powershell
pwsh ./tests/run-tests.ps1
```

Runs fully offline with a mocked codex, a mocked agy and mocked HTTP: rotation, fail-fast behavior, state files, the config merge and the local override, the installer's unattended path, key saving, doctor output and exit codes, the neutral working directory, UTF-8 handling and readable errors.

## Requirements

- Windows 10 or 11 with Windows PowerShell 5.1, or PowerShell 7 (`pwsh`).
- `git` for the one-line install and for updates.
- Node.js plus `npm i -g @openai/codex` for the Codex provider.
- Optional: Antigravity CLI (`agy`), API keys.

Linux and macOS work with `pwsh` 7 and the `codex` CLI, but they are less tested.
Using an AI agent (Antigravity, Codex, Claude)? Tell it: "read AGENTS.md in this
repo and set it up."

MIT licensed. Logs and state never contain your API keys.
