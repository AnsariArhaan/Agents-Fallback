# integrate.py - call Agents-Fallback from your own Python app.
import subprocess

WRAPPER = r"C:\path\to\Agents-Fallback\agent-fallback.ps1"  # <-- change this

def ask_agent(prompt: str) -> str:
    r = subprocess.run(["pwsh", "-NoProfile", "-File", WRAPPER, prompt],
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(f"All providers failed: {r.stderr.strip()} (see fallback.log)")
    return r.stdout.strip()

if __name__ == "__main__":
    print(ask_agent("Write a haiku about CI pipelines."))
