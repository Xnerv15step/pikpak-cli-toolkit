@echo off
chcp 65001 >nul
title PikPak Video Flatten

echo =====================================
echo       PikPak Video Flatten
echo =====================================
echo.

set "SCRIPT=%~dp0PikPakVideoFlatten.ps1"

if not exist "%SCRIPT%" (
    echo [ERROR] Cannot find PikPakVideoFlatten.ps1
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%"
pause
