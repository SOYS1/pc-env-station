@echo off
title PC Env Station - Close window to exit
set "PS51=C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS51%" goto :missing
"%PS51%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1" -Root "%~dp0." %*
goto :eof
:missing
echo PowerShell 5.1 not found: %PS51%
pause
