@echo off
rem af.cmd - short alias for agent-fallback.ps1.
rem install.ps1 -AddToPath puts this folder on your user PATH, then you can run:
rem   af "your prompt"
rem It is just the wrapper with the execution policy set, so a stock Windows
rem machine does not refuse to run the .ps1 file.
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0agent-fallback.ps1" %*
exit /b %ERRORLEVEL%
