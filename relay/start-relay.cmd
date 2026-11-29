@echo off
rem Unofficial; not affiliated with Roblox Corporation. License: CC0 1.0.
rem Double-click to start the LocalRobloxRelay (uses Windows PowerShell, nothing to install).
title LocalRobloxRelay
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0relay.ps1" %*
pause
