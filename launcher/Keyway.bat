@echo off
setlocal
title Keyway Launcher
cd /d "%~dp0"
if not exist "launcher" mkdir "launcher"

powershell -NoProfile -ExecutionPolicy Bypass -Command "$ProgressPreference='SilentlyContinue'; try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; $t = 'launcher\KeywayUpdater.ps1.new'; Invoke-WebRequest -UseBasicParsing -TimeoutSec 15 -Headers @{'User-Agent'='KeywayLauncher'} -Uri 'https://raw.githubusercontent.com/CBASS-lab/keyway-releases/main/launcher/KeywayUpdater.ps1' -OutFile $t; if ((Get-Item $t).Length -gt 1000) { Move-Item $t 'launcher\KeywayUpdater.ps1' -Force } else { Remove-Item $t -Force } } catch { }"

if not exist "launcher\KeywayUpdater.ps1" (
    echo Could not download the Keyway updater. Check your internet connection and try again.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "launcher\KeywayUpdater.ps1" -Root "%~dp0." %*
if errorlevel 1 (
    echo.
    pause
    exit /b 1
)
ping -n 4 127.0.0.1 >nul
