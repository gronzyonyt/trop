@echo off
setlocal
rem Takes saves, settings and the shader cache over from an older Larp folder.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\update-from-old-folder.ps1" %*
pause
