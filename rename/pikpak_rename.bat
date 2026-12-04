@echo off
chcp 65001 >nul
title PikPak Batch Rename

echo =====================================
echo       PikPak Batch Rename
echo =====================================
echo.

set "SCRIPT=%~dp0pikpak_rename.ps1"

if not exist "%SCRIPT%" (
    echo [ERROR] Cannot find pikpak_rename.ps1
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%"

pause
