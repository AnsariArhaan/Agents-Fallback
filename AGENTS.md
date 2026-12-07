# AGENTS.md - setup instructions for an AI agent (Antigravity / Codex / Claude) reading this repo

Only follow this file when the user asks you to set up or work on this repo. If you were
launched by `agent-fallback.ps1` just to answer a prompt, ignore it and answer the prompt.

You are setting up **Agents-Fallback** on the user's machine: a prompt router that
tries Codex (across several logged-in accounts) first, then Gemini, Nvidia NIM and
OpenRouter API keys, and prints the first answer it gets on stdout.

## Platform

Windows-first (tested with PowerShell 5.1 and pwsh 7 on Windows). Linux/macOS work
with pwsh 7 if the `codex` CLI is installed, but tell the user this combination is
less tested.

## Setup flow (do these in order, line by line, explaining each step)

1. Check prerequisites: `pwsh` (or Windows PowerShell 5.1) and the `codex` CLI
   (`npm i -g @openai/codex`). If `codex` is missing, install it first.
2. Run `install.ps1` (`-Accounts N` if the user has fewer than 4 Codex accounts). It creates the account folders, walks the user through
   `codex login` once per account folder (`~/.codex_accounts/acct1..4`), and
   creates the empty optional key files. **Codex login is required.** The user
   logs in through their own browser; you never see or handle any password.
3. API keys are OPTIONAL. If the user has Gemini / Nvidia / OpenRouter keys, they
   paste them into `gemini_keys.txt` / `nvidia_keys.txt` / `openrouter_keys.txt`
   (one per line) and set `"enabled": true` for that provider in
   `fallback.config.json`. Never commit these files; `.gitignore` already covers them.
4. Health check: `pwsh ./doctor.ps1` sends a tiny prompt to each Codex account, each
   key and Jimmy separately and prints PASS/FAIL/SKIP (never prints keys). Fix any FAIL
   using the message on that line.
5. Smoke test: `pwsh ./agent-fallback.ps1 "say hello in one line"`.
   Exit code 0 and an answer on stdout = working. On failure read `fallback.log`.

## Rules for you (the agent)

- Never ask the user for passwords or API keys in chat; keys go straight into the
  key files by the user, and Codex auth happens in the browser via `codex login`.
- Never edit `fallback.config.json` model names without telling the user; wrong
  model names fail fast by design.
- To integrate this into another app, point the user at `examples/` (PowerShell,
  Python, Node snippets that shell out to `agent-fallback.ps1`).
