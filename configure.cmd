@echo off
setlocal
rem Asks for the game's folder and writes game-dir.txt (a short path with no spaces).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\configure.ps1" %*
pause
