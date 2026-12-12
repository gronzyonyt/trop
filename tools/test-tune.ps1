# The launcher's own checks: powershell -File tools\test-tune.ps1 (a settings.ini the game has written is needed).
param([string]$Tune = "$PSScriptRoot\..\bin\tune.ps1", [string]$Settings = "$PSScriptRoot\..\data\7952987A\settings.ini")
$ErrorActionPreference = 'Stop'
. $Tune
$fail = 0
function Check($ok, $msg) { if (-not $ok) { $script:fail++; Write-Host "FAIL: $msg" } }

# The settings.ini keys with their allowed values, from each key's "; Values:" comment.
$allowed = [ordered]@{}; $section = ''; $vals = $null
foreach ($line in [IO.File]::ReadAllLines($Settings)) {
    if ($line -match '^\[(\w+)\]') { $section = $Matches[1] }
    elseif ($line -match '^; Values: (.*?)\. (Takes|$)') { $vals = $Matches[1] }
    elseif (-not $line.Trim()) { $vals = $null }
    elseif ($line -match '^(\w+) = ' -and $section -in 'picture', 'untested') {
        # A row with no comment of its own (one the launcher added): its values come from $later below.
        if ($vals) { $allowed[$Matches[1]] = $vals }
        $vals = $null
    }
}
function Test-Allowed($list, $v) {
    foreach ($a in $list -split ', ') {
        if ($a -eq $v) { return $true }
        if ($a -match '^(-?[\d.]+) to (-?[\d.]+)$') {
            $lo = [double]$Matches[1]; $hi = [double]$Matches[2]
            if ($v -match '^-?[\d.]+$' -and [double]$v -ge $lo -and [double]$v -le $hi) { return $true }
        }
    }
    $false
}

# 1. Every [picture]/[untested] key is decided by the table or is a personal / layer key on purpose.
$personal = 'language', 'resolution', 'hud_placement', 'hud_scale', 'exposure', 'nvapi_cvv', 'first_person', 'gamma',
    'sync_interval', 'frame_generator', 'reflex', 'motion_blur_limit', 'motion_blur_scale', 'upscaler', 'frame_rate'
foreach ($k in $allowed.Keys) { Check ($LarpPresetTable.Contains($k) -or $k -in $personal) "settings.ini key not decided: $k" }
"keys in settings.ini [picture]+[untested]: $($allowed.Count); decided by the table: $($LarpPresetTable.Count); personal: $($personal.Count)"

# 2. Every table key exists, and every value is one the key takes.
# Rows of v1.3.1 an older settings.ini lacks until the game's first start: on/off/default.
$later = @{ film_grain = 'default (on), off, on' }
foreach ($k in $later.Keys) { $allowed[$k] = $later[$k] }
foreach ($k in $LarpPresetTable.Keys) {
    # The game leaves a setting at its default out of the file: no row, no values to check against.
    if (-not $allowed.Contains($k)) { continue }
    foreach ($v in $LarpPresetTable[$k]) { if ($null -ne $v) { Check (Test-Allowed $allowed[$k] $v) "$k = $v not in: $($allowed[$k])" } }
    Check ($LarpPresetTable[$k].Count -eq 3) "$k has not 3 tiers"
}
foreach ($u in 'dlss', 'fsr') { Check (Test-Allowed $allowed['upscaler'] $u) "upscaler $u" }

# 3. Tiers and per-card values.
$hw = { param($g, $v, $r) [pscustomobject]@{ Gpu = $g; VramGB = $v; RamGB = $r } }
Check ((Get-LarpTier (& $hw 'GTX 1650' 4 16)) -eq 'low') '4 GB card is low'
Check ((Get-LarpTier (& $hw 'RX 6600' 8 8)) -eq 'low') '8 GB RAM is low'
Check ((Get-LarpTier (& $hw 'unknown' 0 32)) -eq 'low') 'unknown card is low'
Check ((Get-LarpTier (& $hw 'RTX 3060 Ti' 8 32)) -eq 'medium') '8 GB card is medium'
Check ((Get-LarpTier (& $hw 'RTX 3060' 12 16)) -eq 'high') '12 GB card is high'
Check ((Get-LarpTierSettings 'medium' (& $hw 'NVIDIA GeForce RTX 3060 Ti' 8 32)).upscaler -eq 'dlss') 'RTX gets DLSS'
Check ((Get-LarpTierSettings 'low' (& $hw 'NVIDIA GeForce GTX 1660' 6 16)).upscaler -eq 'fsr') 'GTX gets FSR'
Check (-not (Get-LarpTierSettings 'high' (& $hw 'RTX 4080' 16 32)).Contains('frame_generation')) 'high leaves frame generation'
Check ((Get-LarpStreamBudgetStart (& $hw 'x' 8 32)) -eq 3000) '8 GB start 3000'
Check ((Get-LarpStreamBudgetStart (& $hw 'x' 6 16)) -eq 2400) '6 GB start 2400'
Check ($null -eq (Get-LarpStreamBudgetStart (& $hw 'x' 16 32))) '16 GB keeps Larp automatic'
Check ($null -eq (Get-LarpStreamBudgetStart (& $hw 'x' 0 32))) 'unread card size keeps Larp automatic, not 1800'
Check ((Get-LarpStreamBudgetStart (& $hw 'x' 4 16)) -eq 1800) '4 GB start 1800'


# 3-fg. Frame generation by tier and card: off unless high on RTX 40/50 (left to the player).
Check ((Get-LarpTierSettings 'medium' (& $hw 'NVIDIA GeForce RTX 3060 Ti' 8 32)).frame_generation -eq 'off') 'medium 3060 Ti: fg off'
Check ((Get-LarpTierSettings 'high' (& $hw 'NVIDIA GeForce RTX 3080 Ti' 12 32)).frame_generation -eq 'off') 'high 3080 Ti: fg off'
Check (-not (Get-LarpTierSettings 'high' (& $hw 'NVIDIA GeForce RTX 4070' 12 32)).Contains('frame_generation')) 'high 4070: fg left to player'
Check ((Get-LarpTierSettings 'high' (& $hw 'AMD Radeon RX 7800 XT' 16 32)).frame_generation -eq 'off') 'high Radeon: fg off'
$p1080 = [pscustomobject]@{ OutputHeight = 1080 }; $p1440 = [pscustomobject]@{ OutputHeight = 1440 }
Check ((Test-LarpUpscalerTooSmall 'balanced' $p1080) -and (Test-LarpUpscalerTooSmall 'performance' $p1080) -and (Test-LarpUpscalerTooSmall 'ultra performance' $p1080)) '1080p: under 720 lines refused'
Check (-not (Test-LarpUpscalerTooSmall 'quality' $p1080) -and -not (Test-LarpUpscalerTooSmall 'native' $p1080)) '1080p: quality (720p) and up kept'
Check (-not (Test-LarpUpscalerTooSmall 'balanced' $p1440) -and (Test-LarpUpscalerTooSmall 'ultra performance' $p1440)) '1440p: balanced (835p) kept, ultra performance refused'
Check (Test-LarpUpscalerTooSmall 'performance' (& $hw 'RTX 3060' 8 32)) 'unknown height counts as 1080p'
foreach ($tier in 'low', 'medium', 'high') { Check (-not (Test-LarpUpscalerTooSmall (Get-LarpTierSettings $tier (& $hw 'RTX 3060' 8 32)).upscaler_mode $p1080)) "$tier mode at least 720p" }

# 3a. Display refresh.
$r = 50, 59, 60, 75, 100
Check ((Get-LarpTargetRate 30 100 $r) -eq 60) '30 fps on 100 Hz -> 60'
Check ((Get-LarpTargetRate 60 100 $r) -eq 60) '60 shown on 100 Hz -> 60'
Check ((Get-LarpTargetRate 30 60 $r) -eq 60) '30 on 60 stays'
Check ($null -eq (Get-LarpTargetRate 40 100 $r)) '40 on this display: none fits'
Check ((Get-LarpTargetRate 30 144 @(60, 120, 144)) -eq 120) '30 on 144 -> 120'
Check ((Get-LarpTargetRate 60 240 @(60, 120, 240)) -eq 240) '60 on 240 stays'
$fgFile = Join-Path $env:TEMP "fg-test-$PID.ini"
$fgCase = { param($fg) Set-Content $fgFile "frame_generation = $fg"; Get-LarpFrameGenFactor $fgFile }
Check ((& $fgCase 'off') -eq 1) 'fg off -> 1'
Check ((& $fgCase '2x') -eq 2) 'fg 2x -> 2'
Check ((& $fgCase '6x') -eq 2) 'a 6x saved before is 2x -> 2'
Check ((& $fgCase 'default') -eq 1) 'default fg is off -> 1'
Remove-Item $fgFile
Check ((Get-LarpFrameGenFactor 'C:\nope\settings.ini') -eq 1) 'no settings.ini -> 1'

# 3b. Calibration.
$ses = { param($b, $peak, $cb, $min, $pin, $crash) [pscustomobject]@{ Budget = $b; PeakMB = $peak; CardBudgetMB = $cb; Minutes = $min; PinnedMinutes = $pin; PoolCrash = $crash } }
Check ((Get-LarpNextBudget 3000 (& $ses 3000 5100 7200 8 8 $false)) -eq 3300) 'pinned with room: up'
Check ((Get-LarpNextBudget 3000 (& $ses 3000 6300 7200 8 8 $false)) -eq 3000) 'pinned, little room: same'
Check ((Get-LarpNextBudget 3000 (& $ses 3000 7000 7200 8 1 $false)) -eq 2700) 'card short: down'
Check ((Get-LarpNextBudget 3000 (& $ses 3000 5000 7200 8 1 $false)) -eq 3000) 'fine: same'
Check ((Get-LarpNextBudget 3000 (& $ses 3000 5000 7200 3 0 $true)) -eq 3300) 'crash on full pool with room: up'
Check ((Get-LarpNextBudget 3000 (& $ses 2000 5000 7200 8 8 $false)) -eq 3000) 'other budget in log: same'
Check ((Get-LarpNextBudget 3000 (& $ses 3000 5000 7200 1 1 $false)) -eq 3000) 'too short a session: same'
Check ((Get-LarpNextBudget 3900 (& $ses 3900 4000 7200 8 8 $false)) -eq 3977) 'capped at the title own'
Check ((Get-LarpNextBudget 1600 (& $ses 1600 7100 7200 8 8 $false)) -eq 1600) 'already under Larp own: a down never raises'
Check ((Get-LarpNextBudget 3000 (& $ses 3000 9004 7173 10 5 $false)) -eq 2400) 'E3: 1.8 GB over -> down to Larp own (2400)'
Check ((Get-LarpNextBudget 3600 (& $ses 3600 7500 7200 10 0 $false)) -eq 3000) '300 over: room -300 -> 2 steps down'
Check ((Get-LarpNextBudget 1800 (& $ses 1800 3400 3500 10 0 $false)) -eq 1500) '4 GB card: floor 1500'
Check ((Get-LarpNextBudget 3000 $null) -eq 3000) 'no log: same'
# Minutes come from the card lines (one every 5 s), not from refusal lines: 30 min over budget, 1 refusal line.
$fake = Join-Path $env:TEMP "fake-log-$PID.log"
$fl = @('launch         --console series-s --stream-budget 3000')
$fl += 1..360 | % { "2026-12-10T19:00:00Z INFO larp: session: the card's own in use 7300 MB of a budget of 7185 MB" }
$fl += "2026-12-10T19:00:00Z INFO larp: streamed memory: 5 refusals of 1 MB in use 2900 MB of a 3000 MB budget"
Set-Content $fake $fl
$fs = Read-LarpSession $fake; Remove-Item $fake
Check ($fs.Minutes -eq 30 -and $fs.PeakMB -eq 7300) "fake log: 30 minutes from card lines (got $($fs.Minutes))"
Check ((Get-LarpNextBudget 3000 $fs) -eq 2400) 'fake log: over budget with few refusals still goes down'
# OurPort session 1: 9 menu minutes, 3 in the world; 422k refusals read after eviction (54% in use) still pin.
$fl = @('launch         --console series-s --stream-budget 3000')
$fl += 1..9 | % { "2026-12-10T20:30:00Z INFO larp_gpu::sessionwatch: session watch (x): minute ${_}: no second of it in the world; MB" }
$fl += 10..12 | % { "2026-12-10T20:40:00Z INFO larp_gpu::sessionwatch: session watch (x): minute ${_}: in the world 28.3 fps with 0.1 ms" }
$fl += 1..144 | % { "2026-12-10T20:40:00Z INFO larp_gpu::host: the card's own in use 5900 MB of a budget of 7256 MB" }
$fl += "2026-12-10T20:41:50Z INFO larp_gpu::pager: streamed memory: 421647 refusals of 60164.4 MB in all for the title's budget in the last 60 s (in use 1632.6 MB of a 3000.0 MB budget, asked for at launch)"
$fl += "2026-12-10T20:42:50Z INFO larp_gpu::pager: streamed memory: 98726 refusals of 23150.2 MB in all in the last 60 s (in use 2367.0 MB of a 3000.0 MB budget, asked for at launch)"
Set-Content $fake $fl
$fs = Read-LarpSession $fake; Remove-Item $fake
Check ($fs.Minutes -eq 3 -and $fs.PinnedMinutes -eq 1) "session 1: 3 world minutes, 1 pinned (got $($fs.Minutes), $($fs.PinnedMinutes))"
Check ((Get-LarpNextBudget 3000 $fs) -eq 3000) 'session 1 shape: 1 of 3 pinned stays'
# 2026-12-10 session: the budget fell 7256 -> 6773 mid-game (another program); peak 6843. The pool stays.
$fl = @('launch         --console series-s --stream-budget 3000')
$fl += 1..120 | % { "2026-12-10T02:40:00Z INFO larp_gpu::host: the card's own in use 6261 MB of a budget of 7256 MB" }
$fl += 1..120 | % { "2026-12-10T03:10:00Z INFO larp_gpu::host: the card's own in use 6843 MB of a budget of 6773 MB" }
Set-Content $fake $fl
$fs = Read-LarpSession $fake; Remove-Item $fake
Check ($fs.CardBudgetMB -eq 7256 -and $fs.CardBudgetLowMB -eq 6773 -and $fs.PeakMB -eq 6843) "budget drop: highest 7256, lowest 6773 (got $($fs.CardBudgetMB), $($fs.CardBudgetLowMB))"
Check ((Get-LarpNextBudget 3000 $fs) -eq 3000) 'budget taken by another program mid-game: pool stays 3000'

# 4. Writing: a copy changes, keeps comments, LF, no BOM; a second write changes nothing.
$copy = Join-Path $env:TEMP "settings-test-$PID.ini"; Copy-Item $Settings $copy
foreach ($tier in 'low', 'high', 'medium') {
    $n1 = Set-LarpSettings $copy (Get-LarpTierSettings $tier (& $hw 'RTX 3060 Ti' 8 32))
    $n2 = Set-LarpSettings $copy (Get-LarpTierSettings $tier (& $hw 'RTX 3060 Ti' 8 32))
    Check ($n2 -eq 0) "$tier second write changed $n2"
    "$tier write: $n1 lines changed"
}
$a = [IO.File]::ReadAllBytes($Settings); $b = [IO.File]::ReadAllBytes($copy)
Check ($b[0] -ne 0xEF) 'no BOM'
Check (([IO.File]::ReadAllText($copy)).Contains("`r`n") -eq ([IO.File]::ReadAllText($Settings)).Contains("`r`n")) 'line endings kept'
Check (([IO.File]::ReadAllLines($copy) | ? { $_ -like ';*' }).Count -eq ([IO.File]::ReadAllLines($Settings) | ? { $_ -like ';*' }).Count) 'comments kept'
Check (([IO.File]::ReadAllLines($copy)).Count -eq ([IO.File]::ReadAllLines($Settings)).Count) 'line count kept'
"medium vs this PC's current settings:"
Compare-Object ([IO.File]::ReadAllLines($Settings)) ([IO.File]::ReadAllLines($copy)) | % { "  $($_.SideIndicator) $($_.InputObject)" }
Remove-Item $copy

# 4b. Rows present: only table keys the file has, in order found.
$rows = Join-Path $env:TEMP "rows-test-$PID.ini"
Set-Content $rows "[picture]`nmotion_blur = on`nfilm_grain = on`nlanguage = en`nnot_a_row"
$t = [ordered]@{ motion_blur = 'off'; film_grain = 'off'; vignette = 'off' }
Check ((Get-LarpSettingsKeys $rows $t) -join ',' -eq 'motion_blur,film_grain') 'rows present'
$one = [ordered]@{ film_grain = 'off' }
Check ((Set-LarpSettings $rows $one) -eq 1 -and (Get-Content $rows) -contains 'film_grain = off' -and (Get-Content $rows) -contains 'motion_blur = on') 'new row only'
Remove-Item $rows

# 4c. Rows added to an older file: after [picture]'s last entry, once; nothing without [picture].
$rows = Join-Path $env:TEMP "add-test-$PID.ini"
[IO.File]::WriteAllText($rows, "; top`n[picture]`n`n; c`nmotion_blur = off`n`n[untested]`nwater_quality = default`n")
$v = [ordered]@{ motion_blur = 'off'; film_grain = 'off' }
$a1 = @(Add-LarpSettingsRows $rows $v); $l = [IO.File]::ReadAllLines($rows)
Check ($a1 -join ',' -eq 'film_grain' -and $l[5] -eq 'film_grain = off' -and $l[4] -eq 'motion_blur = off' -and $l[7] -eq '[untested]') 'row added after last [picture] entry'
Check (@(Add-LarpSettingsRows $rows $v).Count -eq 0 -and ([IO.File]::ReadAllLines($rows)).Count -eq $l.Count) 'second add: nothing'
Check (@(Add-LarpSettingsRows $rows ([ordered]@{ motion_blur = 'off' })).Count -eq 0) 'not in values: not added'
[IO.File]::WriteAllText($rows, "[untested]`nx = 1`n"); Check (@(Add-LarpSettingsRows $rows $v).Count -eq 0) 'no [picture]: nothing'
Remove-Item $rows

# 5. This PC.
$real = Get-LarpHardware
"this PC: $($real.Gpu), $($real.VramGB) GB card, $($real.RamGB) GB RAM, commit $($real.CommitGB) GB, auto page $($real.AutoPage), $($real.RefreshHz) Hz -> $(Get-LarpTier $real)"
Check ((Get-LarpTier $real) -eq 'medium') 'this PC is medium'
if ($fail) { "FAILED: $fail"; exit 1 } else { 'ALL PASSED' }
