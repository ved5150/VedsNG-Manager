@echo off
title VedsNG Manager
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\beamhost.ps1" %*
if errorlevel 1 (
  echo.
  echo VedsNG Manager stopped with the error above.
  pause
)
