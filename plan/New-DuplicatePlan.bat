@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-DuplicatePlan.ps1"
set "status=%ERRORLEVEL%"
pause
exit /b %status%
