@echo off
title Memo Popup Test
cd /d "%~dp0"
for /d %%D in ("%USERPROFILE%\.workbuddy\binaries\node\versions\*") do set "NODE_DIR=%%D"
if defined NODE_DIR set "PATH=%NODE_DIR%;%PATH%"
echo Testing system popup... A window should appear on top.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0reminder-watch.ps1" -Test
pause
