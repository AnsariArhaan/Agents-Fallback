// integrate.js - call Agents-Fallback from your own Node.js app.
const { execFile } = require('child_process');

const WRAPPER = 'C:\\path\\to\\Agents-Fallback\\agent-fallback.ps1'; // <-- change this

function askAgent(prompt) {
  return new Promise((resolve, reject) => {
    execFile('pwsh', ['-NoProfile', '-File', WRAPPER, prompt],
      { maxBuffer: 16 * 1024 * 1024 }, (err, stdout, stderr) => {
        if (err) return reject(new Error(`All providers failed: ${stderr.trim()} (see fallback.log)`));
        resolve(stdout.trim());
      });
  });
}

askAgent('Write a haiku about CI pipelines.').then(console.log).catch(console.error);
