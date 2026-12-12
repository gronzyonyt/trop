# OurPort session check after playing: reads a play.log and prints, per minute in the
# world, what decides whether 30 fps held: fps, the wait for the GPU, the card's memory against its budget,
# the free space held in the layer's heaps, refused stream loads; then frame-time spread, errors, F10
# rebuilds, crashes. Baseline to beat (E3, rc.3 15:36 log): collapse at minute 33 (card 9004 of 7231 MB,
# 1829 MB free in heaps), 4-22 million refusals a minute in the slow minutes.
#
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tools\session-check.ps1 [path\to\play.log]
param([string]$Log = (Join-Path (Split-Path $PSScriptRoot) 'logs\play.log'))
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $Log)) { throw "no log at $Log" }
$lines = [IO.File]::ReadAllLines($Log) | ForEach-Object { $_ -replace '\x1b\[[0-9;]*m', '' }
"== $Log ($((Get-Item -LiteralPath $Log).LastWriteTime))"
$lines | Where-Object { $_ -match '^(launch|console|settings  )\s' } | Select-Object -First 4 | ForEach-Object { $_.Substring(0, [math]::Min(220, $_.Length)) }

# Per minute: session watch (fps, GPU wait, card, free heaps) and the pager's refusals.
$rows = [ordered]@{}
$row = { param($m) if (-not $rows.Contains($m)) { $rows[$m] = [ordered]@{ fps = ''; wait = ''; card = ''; budget = ''; free = ''; freeTex = ''; refusals = '' } }; $rows[$m] }
foreach ($t in $lines) {
    if ($t -match "T(\d\d:\d\d):.*minute \d+: in the world ([\d.]+) fps with ([\d.]+) ms a frame waiting for the GPU") {
        $r = & $row $Matches[1]; $r.fps = $Matches[2]; $r.wait = $Matches[3]
        if ($t -match "the card's own in use (\d+) \([^)]*\), its budget (\d+)") { $r.card = $Matches[1]; $r.budget = $Matches[2] }
        if ($t -match "free in the layer's heaps on the card (\d+)") { $r.free = $Matches[1] }
        if ($t -match "free in the streamed textures' heaps (\d+)") { $r.freeTex = $Matches[1] }
    }
    elseif ($t -match "T(\d\d:\d\d):.*streamed memory: (\d+) refusals? of [\d.]+ MB in all for the title.s budget .* in the last (\d+) s") {
        $r = & $row $Matches[1]; $r.refusals = '{0:N0}' -f ([double]$Matches[2] * 60 / [int]$Matches[3])
    }
}
''
'minute  fps    GPU-wait  card/budget MB   free-heaps  free-tex  refusals/min  flags'
$worst = 99.0; $over = 0
foreach ($m in $rows.Keys) {
    $r = $rows[$m]; if (-not $r.fps) { continue }
    $flags = @()
    if ([double]$r.fps -lt 28) { $flags += 'SLOW' }
    if ($r.wait -and [double]$r.wait -gt 5) { $flags += 'GPU-WAIT' }
    if ($r.card -and [int]$r.card -gt [int]$r.budget) { $flags += 'OVER-BUDGET'; $over++ }
    $worst = [math]::Min($worst, [double]$r.fps)
    '{0}   {1,5}  {2,6} ms  {3,6}/{4,-6}    {5,6}     {6,6}   {7,12}  {8}' -f $m, $r.fps, $r.wait, $r.card, $r.budget, $r.free, $r.freeTex, $r.refusals, ($flags -join ' ')
}

# Frame-time spread from the 5-second present lines (30 fps = 33.3 ms).
$p95 = @(); $max = @()
foreach ($t in $lines) {
    if ($t -match 'times between presents over \d+ frames: .*median ([\d.]+), 95th percentile ([\d.]+), 99th ([\d.]+), longest ([\d.]+)') {
        $p95 += [double]$Matches[2]; $max += [double]$Matches[4]
    }
}
''
if ($p95.Count) {
    $s95 = $p95 | Sort-Object; $smax = $max | Sort-Object
    'frame times (5 s windows: {0}): 95th percentile median {1} ms, worst {2} ms; windows with a frame over 70 ms: {3}' -f `
        $p95.Count, $s95[[int]($s95.Count / 2)], $s95[-1], @($max | Where-Object { $_ -gt 70 }).Count
}
$errors = @($lines | Where-Object { $_ -match '^\S+\s+ERROR ' })
$rebuilds = @($lines | Where-Object { $_ -match "the settings' choice taken at the title's frame reset" })
'errors: {0} ({1})' -f $errors.Count, (($errors | ForEach-Object { if ($_ -match 'ERROR\s+(\S+?):') { $Matches[1] } } | Group-Object | ForEach-Object { "$($_.Count)x $($_.Name)" }) -join ', ')
'F10 renderer rebuilds mid-game: {0} (OurPort makes these wait for a restart: expect 0)' -f $rebuilds.Count
'title slot past its end (black views): {0}' -f @($lines | Where-Object { $_ -match 'a title slot past its end' }).Count
'indirect executions dropped (one-frame pops): {0}' -f @($lines | Where-Object { $_ -match 'indirect execution: dropped' }).Count
$crash = $lines | Where-Object { $_ -match '0x80000003|0x887A0005|device removed' } | Select-Object -First 1
'crash / device removed: {0}' -f $(if ($crash) { $crash.Substring(0, [math]::Min(200, $crash.Length)) } else { 'none' })
''
'VERDICT: {0}' -f $(if ($rows.Count -eq 0) { 'no minute in the world was logged' }
    elseif ($worst -ge 28 -and $over -eq 0 -and -not $crash) { "30 fps held (worst minute $worst fps), never over budget" }
    else { "not yet: worst minute $worst fps, $over minute(s) over budget$(if ($crash) { ', a crash' })" })
