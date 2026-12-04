@echo off
chcp 65001 >nul
title PikPak Duplicate Scanner

set "SCRIPT=%~dp0PikPakDuplicateScanner.ps1"

echo =====================================
echo       PikPak Duplicate Scanner
echo =====================================
echo.
echo This tool scans PikPak from the root folder.
echo It does NOT move, rename, or delete cloud files.
echo.

if not exist "%SCRIPT%" (
    echo [ERROR] Cannot find PikPakDuplicateScanner.ps1
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%"
pause
