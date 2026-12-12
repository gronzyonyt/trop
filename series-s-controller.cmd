@echo off
setlocal
rem Series S, gamepad only (user.ps1 sets LARP_CONTROLS=pad when LARPCITY_PAD is 1).
if not exist "%~dp0bin\larp.exe" (
  echo There is no bin\larp.exe yet. Build it first: see README.md.
  pause
  exit /b 1
)
set LARPCITY_PAD=1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\launch.ps1" -SeriesS %*
pause
