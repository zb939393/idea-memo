@echo off
chcp 65001 >nul
title 市场概况截图
cd /d "%~dp0"
echo 正在截取「市场概况」窗口...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0capture-window.ps1" -TitleHint "市场概况"
echo.
echo 截图已保存到 data\screenshots 目录
explorer "%~dp0data\screenshots"
