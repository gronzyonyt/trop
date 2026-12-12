@echo off
setlocal
rem Series X: for cards of 16 GB and more only. On an 8-12 GB card start series-s.cmd.
if not exist "%~dp0bin\larp.exe" (
  echo There is no bin\larp.exe yet. Build it first: see README.md.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\launch.ps1" %*
pause
