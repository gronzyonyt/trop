# OurPort: one unattended benchmark run. Starts the game through the normal launcher, lets the save load,
# stays in the world for -Seconds, closes it, and keeps play.log as bench\<Name>.log plus the parser's JSON.
# The save loads at the same spot every time, so runs of the same build and settings are comparable.
#   powershell -File tools\bench-run.ps1 -Name fg-off -Seconds 360
# -CardTimes: the card's time by what ran, in play.log (LARP_CARD_TIMES, slower while on; for finding the cost only).
param([Parameter(Mandatory)][string]$Name, [int]$Seconds = 360, [string]$Play, [switch]$CardTimes)
$ErrorActionPreference = 'Stop'
if (-not $Play) { $Play = Split-Path $PSScriptRoot }   # not in param(): PowerShell 5.1 has no $PSScriptRoot there yet
$bench = Join-Path $Play 'bench'
New-Item -ItemType Directory -Force $bench | Out-Null
if (Get-Process larp -ErrorAction SilentlyContinue | Where-Object Path -like "$Play\*") { throw 'the game is already running' }

function Read-Shared($p) {
    try { $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $t = $sr.ReadToEnd(); $sr.Close(); $t } catch { '' }
}

$env:LARPCITY_PAD = '1'
# Presses A through the account picker and menus into the save (gameinput\script.rs).
$env:LARP_INPUT_SCRIPT = Join-Path $PSScriptRoot 'bench-input.txt'
if ($CardTimes) { $env:LARPCITY_PROFILE = '1' }
$launcher = Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$Play\bin\launch.ps1", '-SeriesS' `
    -WorkingDirectory $Play -PassThru -WindowStyle Minimized
$began = Get-Date
# The window title carries draws/frame once the world renders (play.log is buffered and says it late).
$game = $null; $inWorld = $null
while (-not $inWorld) {
    Start-Sleep 5
    if ($launcher.HasExited) { throw "the launcher ended before the world (see $Play\logs\play.log)" }
    if (((Get-Date) - $began).TotalMinutes -gt 30) { throw 'no world after 30 minutes' }
    $game = Get-Process larp -ErrorAction SilentlyContinue | Where-Object Path -like "$Play\*" | Select-Object -First 1
    if ($game -and $game.MainWindowTitle -match '(\d+) draws/frame' -and [int]$Matches[1] -ge 500) { $inWorld = Get-Date }
}
Write-Host ("{0}: in the world after {1:n0} s; staying {2} s" -f $Name, ($inWorld - $began).TotalSeconds, $Seconds)
# Closed early (by hand or a crash): the log is taken at once, before another run can write over it.
if (-not $game.WaitForExit($Seconds * 1000)) {
    [void]$game.CloseMainWindow()
    if (-not $game.WaitForExit(30000)) { Stop-Process -Id $game.Id -Force }
} else { Write-Warning "$Name ended after $([int]((Get-Date) - $inWorld).TotalSeconds) s in the world, before the $Seconds s" }
[void]$launcher.WaitForExit(60000)
$log = Join-Path $bench "$Name.log"
Copy-Item "$Play\logs\play.log" $log -Force
$py = Join-Path $PSScriptRoot 'parse_log.py'
python $py $log --json (Join-Path $bench "$Name.json") | Out-Null
python -c "import json,sys; d=json.load(open(sys.argv[1])); print({k: d.get(k) for k in ('fps_sustained','fps_worst_minute','fps_best_minute','present_p95_ms_median_window','windows_with_frame_over_45ms','present_max_ms','refusals_per_s','vram_in_use_mb_max','shared_spill_mb_max','draws_per_frame_p95','prepare_ms_p99','system_commit_mb_max','pso_waits_in_play')})" (Join-Path $bench "$Name.json")



