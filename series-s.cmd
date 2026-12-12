@echo off
setlocal
rem Series S: the profile for 6 to 12 GB cards. options.ini and user.ps1 set the rest;
rem series-s-controller.cmd is the same with the gamepad only, series-s-profile.cmd adds the card's times to the log.
if not exist "%~dp0bin\larp.exe" (
  echo There is no bin\larp.exe yet. Build it first: see README.md.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\launch.ps1" -SeriesS %*
pause
