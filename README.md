# Agents-Fallback

One command, many backends. Give it a prompt and it tries, in order:

**Codex CLI (multiple logged-in accounts) → Gemini API keys → Nvidia NIM keys → OpenRouter keys → Jimmy (free endpoint, last resort)**

and prints the first real answer on stdout. If an account or key is rate-limited,
out of quota, or unauthorized, it moves to the next one automatically.

## Quick start (Windows)

1. Install [Node.js](https://nodejs.org), then the Codex CLI, and open a **new** PowerShell window:

   ```powershell
   npm i -g @openai/codex
   ```

2. One-line install (needs `git`; clones into `~\Agents-Fallback` and starts the setup):

   ```powershell
   irm https://raw.githubusercontent.com/AnsariArhaan/Agents-Fallback/main/bootstrap.ps1 | iex
   ```

   Prefer not to pipe a script into `iex`? Do the same by hand:

   ```powershell
   git clone https://github.com/AnsariArhaan/Agents-Fallback.git
   cd Agents-Fallback
   powershell -ExecutionPolicy Bypass -File .\install.ps1
   ```

   The installer creates `~\.codex_accounts\acct1..4` and runs `codex login` once per
   account (a browser opens). **Use a different ChatGPT account for each one**; the same
   account twice adds no quota. Only have 2 accounts? `install.ps1 -Accounts 2`
   (or `$env:AF_ACCOUNTS = "2"` before the one-liner). Accounts that are already logged
   in are skipped, so you can re-run it safely.

3. Check that every provider works:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\doctor.ps1
   ```

4. Use it:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\agent-fallback.ps1 "say hello"
   ```

Works in Windows PowerShell 5.1 and PowerShell 7 (`pwsh`). Linux/macOS work with `pwsh` 7
and the `codex` CLI but are less tested. Using an AI agent (Antigravity, Codex, Claude)?
Tell it: "read AGENTS.md in this repo and set it up."

## Check your setup: `doctor.ps1`

Sends one tiny prompt to **each provider separately** (every Codex account, every API key,
and Jimmy) and prints a line per item. Keys are never printed; they show as `key 1`, `key 2`.

```
[PASS] codex acct1 - 6.2s
[FAIL] codex acct2 - not logged in, or the login expired. Run install.ps1 again, ...
[SKIP] gemini - enabled but no keys in gemini_keys.txt
[PASS] jimmy - 0.5s
```

`-Only codex|gemini|nvidia|openrouter|jimmy` tests one provider. Exit code 0 means nothing
failed and at least one provider passed. Each run uses one small request per account/key.

## Use

```powershell
powershell -ExecutionPolicy Bypass -File .\agent-fallback.ps1 "write a python function that reverses a string"
```

Exit code `0` = an answer on stdout. Exit code `1` = everything failed (readable reasons are
printed; raw details are in `fallback.log`).

Single provider only: `codex-fallback.ps1`, `gemini-fallback.ps1`,
`nvidia-fallback.ps1`, `openrouter-fallback.ps1` (same arguments).

Codex always runs in a neutral temp folder (`codex.workDir` in the config overrides it), so it
never picks up an `AGENTS.md` or other project files from the folder you call the wrapper from.
Output is forced to UTF-8, so Windows PowerShell 5.1 does not garble characters like `'`.

## Troubleshooting

| You see | Fix |
| --- | --- |
| `codex CLI not found` | `npm i -g @openai/codex`, then open a new PowerShell window |
| `not logged in, or the login expired` | run `install.ps1` again (it only asks for accounts that need it) |
| `API key rejected` | replace the key in the named `*_keys.txt` file |
| `rate limit or quota used up` | wait, or add another account/key; the chain moves on by itself |
| `model or URL not found` | fix `model` / `baseUrl` for that provider in `fallback.config.json` |
| `running scripts is disabled` | start scripts with `powershell -ExecutionPolicy Bypass -File ...` |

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
behavior, state files, config loading, the end-to-end chain, the neutral working
directory, UTF-8 handling, readable errors and `doctor.ps1`.

## Notes

- Built for Windows PowerShell; Linux/macOS + pwsh 7 works but is less tested.
- Logs and state never contain your API keys.
