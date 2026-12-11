@echo off
title Idea Memo Launcher
cd /d "%~dp0"

rem Locate WorkBuddy bundled Node.js and add to PATH
for /d %%D in ("%USERPROFILE%\.workbuddy\binaries\node\versions\*") do set "NODE_DIR=%%D"
if defined NODE_DIR set "PATH=%NODE_DIR%;%PATH%"

echo Cleaning up old processes...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and (($_.Name -eq 'powershell.exe' -and $_.CommandLine -like '*reminder-watch.ps1*') -or ($_.Name -eq 'node.exe' -and $_.CommandLine -like '*server.js*')) } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }"

echo Starting local server...
start "MemoServer" /min cmd /c "node server.js"

echo Starting reminder watcher...
start "MemoWatch" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0reminder-watch.ps1"

echo Opening memo page...
start "" "http://127.0.0.1:8765/index.html"

echo.
echo Started. Keep this window open; closing it stops the server and watcher.
echo Page: http://127.0.0.1:8765/index.html
echo.
pause
