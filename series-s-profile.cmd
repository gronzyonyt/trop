@echo off
setlocal
rem Series S, gamepad, with the card's time by what ran written to logs\play.log (LARP_CARD_TIMES).
rem Slower while on: play 5 minutes where the frame rate drops, quit, and send logs\play.log.
if not exist "%~dp0bin\larp.exe" (
  echo There is no bin\larp.exe yet. Build it first: see README.md.
  pause
  exit /b 1
)
set LARPCITY_PAD=1
set LARPCITY_PROFILE=1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\launch.ps1" -SeriesS %*
pause
