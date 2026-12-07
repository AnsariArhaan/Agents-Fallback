# Agents-Fallback

One command, many backends. Give it a prompt and it tries, in order:

**Codex CLI (multiple logged-in accounts) → Gemini API keys → Nvidia NIM keys → OpenRouter keys → Jimmy (free endpoint, last resort)**

and prints the first real answer on stdout. If an account or key is rate-limited,
out of quota, or unauthorized, it moves to the next one automatically.

## Requirements

- Windows with PowerShell 5.1+ **or** any OS with PowerShell 7 (`pwsh`)
- [Codex CLI](https://www.npmjs.com/package/@openai/codex) (`npm i -g @openai/codex`) - **required**
- API keys for Gemini / Nvidia / OpenRouter - **optional**

## Install

```powershell
git clone https://github.com/AnsariArhaan/Agents-Fallback.git
cd Agents-Fallback
pwsh ./install.ps1
```

`install.ps1` creates `~/.codex_accounts/acct1..4`, opens `codex login` once per
account (log in with a different account each time), and creates the empty key
files. Using an AI agent (Antigravity, Codex, Claude)? Just tell it:
"read AGENTS.md in this repo and set it up."

## Use

```powershell
pwsh ./agent-fallback.ps1 "write a python function that reverses a string"
```

Exit code `0` = an answer on stdout. Exit code `1` = everything failed; see `fallback.log`.

Single provider only: `codex-fallback.ps1`, `gemini-fallback.ps1`,
`nvidia-fallback.ps1`, `openrouter-fallback.ps1` (same arguments).

## Configure (`fallback.config.json`)

- `providerOrder`: chain order. Remove or reorder entries freely.
- `enabled`: turn a provider on/off without deleting its config.
- `codex.accountsRoot` / `codex.accounts`: where the account folders live. `~` = your home folder.
- `model`: change the model per provider. Wrong model names fail fast (no silent account burn).

## API keys (optional)

One key per line: `gemini_keys.txt`, `nvidia_keys.txt`, `openrouter_keys.txt`.
These files (plus logs and state) are git-ignored. Gemini keys are sent in the
`x-goog-api-key` header, never in the URL, so they cannot leak into logs.

## How rotation decides

- **Rotates** to the next account/key only on account-specific failures:
  rate limit (429), quota exhausted, auth errors (401/403), billing/credit errors.
- **Fails fast** on request problems (bad flags, bad model, bad prompt shape):
  trying other accounts would fail the same way.
- Codex is judged by **exit code + stderr**, never by pattern-matching the answer
  text, so an answer that merely mentions "limit" is not mistaken for a failure.
- The last working account/key is remembered (`*_state.json`) and tried first next time.

## Integrate it into your own app

Your app runs the wrapper as a subprocess and reads stdout. Copy one of:

- `examples/integrate.ps1` (PowerShell)
- `examples/integrate.py` (Python)
- `examples/integrate.js` (Node)

Each is ~10 lines: call `agent-fallback.ps1` with the prompt, get the answer back,
get an exception if every provider failed.

## Tests

```powershell
pwsh ./tests/run-tests.ps1
```

Runs fully offline with a mocked `codex` CLI and mocked HTTP: rotation, fail-fast
behavior, state files, config loading, and the end-to-end chain.

## Notes

- Built and tested on Windows PowerShell; Linux/macOS + pwsh 7 works but is less tested.
- Logs and state never contain your API keys.
