# AGENTS.md - setup instructions for an AI agent (Antigravity / Codex / Claude) reading this repo

Only follow this file when the user asks you to set up or work on this repo. If you
were launched by `agent-fallback.ps1` just to answer a prompt, ignore it and answer
the prompt.

You are setting up **Agents-Fallback** on the user's machine: a prompt router that
tries Codex (across several logged-in accounts), then Antigravity CLI, then Gemini,
Nvidia NIM and OpenRouter API keys, and prints the first answer it gets on stdout.

## Platform

Windows-first (tested with PowerShell 5.1 and pwsh 7 on Windows). Linux and macOS
work with `pwsh` 7 if the `codex` CLI is installed, but tell the user that
combination is less tested.

## Setup flow

1. **Check prerequisites**: PowerShell 5+ and `git`. The Codex provider also needs
   Node.js and `npm i -g @openai/codex`. If `codex` is missing, install it first and
   tell the user to open a new window.
2. **Install**: clone the repo and run the installer, or run the one-liner the
   README shows. The installer is interactive by default; that is the right path
   when a person is at the keyboard, because each Codex login needs a browser.
3. **Unattended path**, for a machine you are driving:
   `powershell -ExecutionPolicy Bypass -File install.ps1 -Yes -Accounts <n> -SkipAg`.
   `-Yes` never opens a browser and never asks for a key. Codex logins still need a
   person: ask the user to run the interactive installer for those, or to run
   `codex login` themselves with `CODEX_HOME` pointed at the account folder.
4. **API keys are the user's to enter.** Never ask for a key in chat and never put
   one on a command line. Either let the user paste keys into the interactive
   installer, or have them save a KeysFile (one `provider<TAB>key` per line) and
   pass `-KeysFile <path>`. Keys land in `*_keys.txt`, which git ignores.
5. **Health check**: `powershell -ExecutionPolicy Bypass -File doctor.ps1`. One tiny
   real request per account and per key. Use `-Only <provider>` to test one thing.
6. **Smoke test**: run `agent-fallback.ps1 "say hello in one line"` the same way.
   Exit code 0 and an answer on stdout means it works. On failure read `fallback.log`.

## Rules for you (the agent)

- Never ask the user for passwords or API keys in chat, and never echo a key back.
  Codex auth happens in the browser through `codex login`.
- **Own accounts only.** The user rotates between accounts they already use. Do not
  help create throwaway accounts for extra quota: they get banned, and a public repo
  that encourages it gets reported.
- Do not edit `fallback.config.json` (the tracked template). Put changes in
  `fallback.config.local.json`, which git ignores and which is merged over the
  template. Set one value with the module's `Set-FallbackUserSetting` if you are
  writing PowerShell.
- Do not change a model name without telling the user. A wrong model fails fast, and
  the error names the config key to fix.
- To integrate this into another app, point the user at `examples/` (PowerShell,
  Python and Node snippets that shell out to `agent-fallback.ps1`).
