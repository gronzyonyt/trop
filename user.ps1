# Launcher tuning, read by bin\launch.ps1 at each start just before the game (see user.example.ps1).
# No Larp zip contains this file, so updates keep it. It needs bin\tune.ps1 and bin\display.cs.
#
#   $preset    auto (by this PC's card and memory), low, medium, high, or off (Larp's own behaviour)
#   $displayHz auto: while the game runs, the display switches to a refresh rate the frames shown fit
#              (30 fps on 100 Hz judders: frames stay up 3, 3, 4 refreshes); off for G-Sync / FreeSync
$preset = 'auto'
$displayHz = 'auto'
#   $mfgExternal  full path of an external frame generator's .exe (e.g. MFG Super Motion), started after the game
#                 and stopped with it; '' = none (the layer's own F10 frame generation only). You install it yourself.
$mfgExternal = ''
#   $dlssgCompat  NVIDIA DLSS frame generation on an RTX 20/30 card, inside the game (no program beside it): 'auto'
#                 sets it up from the MFG Super Motion install at each start; 'off' takes it out again.
$dlssgCompat = 'auto'

# Larp's launcher turns these on; both are off here. The trainer holds back A/B/D-pad/LB/RB from the game
# while its menu reports open (#4994); the DualSense hooks turn on by themselves when a PlayStation pad is in.
Remove-Item env:LARP_TRAINER, env:LARP_DS_TRIGGERS -ErrorAction SilentlyContinue
# series-s-controller.cmd: gamepad only (the title reads one device per player; KB+M's can take it from the pad).
if ($env:LARPCITY_PAD -eq '1') { $env:LARP_CONTROLS = 'pad' }
# The one-line fps / frame time / 1% low counter, top left, from the start (F9: full panel, then off).
$env:LARP_PERF_OVERLAY = 'mini'
# Frames reach the screen at its refresh, never mid-scan: no tear line at 30 fps on a fixed 60 Hz display
# (play.log 2026-12-10: "tearing=true"). Drop this line only with G-Sync / FreeSync and $displayHz = 'off'.
$env:LARP_NO_TEARING = '1'
# ...over the whole screen, so Windows shows the game's frames directly instead of through the desktop compositor
# (a pixel short, as LARP_NO_TEARING alone leaves it, costs up to one refresh more input delay).
$env:LARP_BORDERLESS_EXACT = '1'
# series-s-profile.cmd: the card's time by what ran, in play.log (slower while on; for finding the cause only).
if ($env:LARPCITY_PROFILE -eq '1') { $env:LARP_CARD_TIMES = '1' }

$tune = Join-Path $bin 'tune.ps1'
if (-not (Test-Path -LiteralPath $tune)) { Write-Warning "user.ps1: no $tune, starting without the tuning"; return }
. $tune
$hw = $null
if ($preset -ne 'off') {
    try { $hw = Get-LarpHardware } catch { Write-Warning "hardware not read ($_): starting without the preset" }
}
if ($hw) {
    $tier = if ($preset -in 'low', 'medium', 'high') { $preset } else { Get-LarpTier $hw }
    if ($preset -notin 'auto', 'low', 'medium', 'high') { Write-Warning "user.ps1: `$preset '$preset' is not auto, low, medium, high or off: using auto ($tier)" }
    Write-Host "preset: $tier ($($hw.Gpu), $($hw.VramGB) GB card, $($hw.RamGB) GB RAM, $($hw.RefreshHz) Hz)"
    $values = Get-LarpTierSettings $tier $hw

    # settings.ini gets a tier's values once, so F10 changes made afterwards are kept. launcher-preset.txt:
    # line 1 "tier vN", then the keys written; rows a newer Larp adds later get the tier's value once too.
    $settings = Join-Path $env:LARP_DATA_DIR '7952987A\settings.ini'
    $marker = Join-Path $env:LARP_DATA_DIR '7952987A\launcher-preset.txt'
    $stamp = "$tier v$LarpPresetVersion"
    # Its own try: a locked settings.ini must not skip the stream budget and the rest below.
    try { if (Test-Path -LiteralPath $settings) {
        $added = Add-LarpSettingsRows $settings $values
        if ($added.Count) { Write-Host "settings.ini: rows added: $(($added | ForEach-Object { "$_ = $($values[$_])" }) -join ', ')" }
        $have = Get-LarpSettingsKeys $settings $values
        $old = if (Test-Path -LiteralPath $marker) { @(Get-Content -LiteralPath $marker) } else { @() }
        if ($old.Count -eq 0 -or $old[0] -ne $stamp) {
            $bak = "$settings.before-launcher-preset.bak"
            if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $settings $bak }
            $n = Set-LarpSettings $settings $values
            Write-Host "settings.ini: $stamp preset written ($n values changed, first old file in $bak); F10 changes from now on are kept"
        } else {
            $new = [ordered]@{}
            foreach ($k in $have) { if ($k -notin $old) { $new[$k] = $values[$k] } }
            if ($new.Count) { $n = Set-LarpSettings $settings $new; Write-Host "settings.ini: new rows $($new.Keys -join ', ') set ($n changed)" }
        }
        Set-Content -LiteralPath $marker (@($stamp) + $have)
        # An upscaler mode that renders too small (F10 changes it at once) goes back to the tier's.
        $mode = $null
        foreach ($line in [IO.File]::ReadAllLines($settings)) { if (-not $mode -and $line -match '^upscaler_mode = (.+)$') { $mode = $Matches[1] } }
        if ($mode -and (Test-LarpUpscalerTooSmall $mode $hw)) {
            [void](Set-LarpSettings $settings ([ordered]@{ upscaler_mode = $values.upscaler_mode }))
            Write-Host "settings.ini: upscaler_mode $mode -> $($values.upscaler_mode) (renders under 720 lines at $($hw.OutputHeight)p: blur and artifacts)"
        }
    } else {
        # First start, before the game has made settings.ini: the main values go by the environment this once.
        $env:LARP_UPSCALER = $values.upscaler
        $env:LARP_UPSCALER_SCALE = $values.upscaler_mode
        $env:LARP_TEXTURE_DETAIL = $values.texture_detail
        $env:LARP_SHARPENING = $values.upscaler_sharpening
        if ($values.frame_generation) { $env:LARP_FRAME_GENERATION = $values.frame_generation }
    } } catch { Write-Warning "settings.ini not tuned this start ($_)" }

    # Borderless at start: a smaller window scales each frame down (blurrier, and frame generation's work is wasted).
    $env:LARP_DISPLAY_MODE = 'borderless'
    # Up to 8 ms a frame waits for a pipeline being made instead of a shader-compile hitch (docs: driving hitches).
    $env:LARP_PIPELINE_WAIT_MS = '8'
    # A pipeline loaded from its blob in play took 0.3-1 s on NVIDIA 621.14: its draw is left out for up to
    # 30 frames (1 s at 30 fps) while the workers make it, instead of a frozen frame. Lasting targets still wait.
    $env:LARP_PIPELINE_DROP_FRAMES = '30'
    # The cache of unused texture levels at its floor on the smallest cards only (a smaller cache rereads more).
    # 512 on medium (the layer's own is 320 at 8 GB): turning back reads fewer textures again; it gives way when the card is full.
    if ($tier -eq 'low') { $env:LARP_KEPT_MIPS_MB = '128' } elseif ($tier -eq 'medium') { $env:LARP_KEPT_MIPS_MB = '512' }
    # Keep pipelines made during world load (no 1.6 s frame entering the world); needs commit headroom.
    if ($hw.RamGB -ge 24) { $env:LARP_KEEP_WORLD_LOAD = '1' }
    # DLSS preset K: sharp, and lighter than the default M on cards without FP8 (RTX 20 and 30).
    if ($hw.Gpu -match 'RTX\s*(20|30)\d\d') { $env:LARP_DLSS_PRESET = 'K' }

    # NVIDIA shader heap: 1024 MiB on 8 GB cards and smaller, 2048 above (driver default 512 crashes, docs/FAQ).
    if ($hw.Gpu -match 'NVIDIA') {
        $want = if ($hw.VramGB -lt 9.5) { 1024 } else { 2048 }
        $larpExe = Join-Path $bin 'larp.exe'
        try {
            if ((& $larpExe nv-profile | Out-String) -notmatch "shader heap $want MiB") {
                & $larpExe nv-profile --mb $want | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "exit $LASTEXITCODE" }
            }
        } catch { Write-Warning "NVIDIA shader heap not set to $want MiB ($_): run once from an Administrator PowerShell: & `"$larpExe`" nv-profile --mb $want" }
    }

    if (-not $SeriesS -and $hw.VramGB -lt 12) { Write-Warning "a $($hw.VramGB) GB card runs far better as a Series S: start series-s.cmd" }
    if (-not $hw.AutoPage -and $hw.CommitGB -lt 2 * $hw.RamGB) {
        Write-Host "tip: page file $($hw.CommitGB) GB is small for this game (freezes); set System managed: Win+R, SystemPropertiesPerformance.exe, Advanced, Virtual memory" -ForegroundColor Yellow
    }
}

# Stream budget, when options.ini leaves it at default: start by the card, then calibrate a step at a time
# from the last session's log (read before this start writes a new one); kept in launcher-stream-budget.txt.
# Outside the hardware check: Larp's own automatic value (~2400 on 8 GB) is where the prestream crashed.
if ($opt['stream_budget'] -eq 'default') {
    $budgetFile = Join-Path $env:LARP_DATA_DIR 'launcher-stream-budget.txt'
    $saved = if (Test-Path -LiteralPath $budgetFile) { "$(Get-Content -LiteralPath $budgetFile -TotalCount 1)".Trim() }
    $budget = if ($saved -match '^\d{3,7}$') { [int]$saved } elseif ($hw) { Get-LarpStreamBudgetStart $hw }
    if ($budget) {
        $next = $budget
        try {
            $session = Read-LarpSession (Join-Path $here 'logs\play.log')
            $next = Get-LarpNextBudget $budget $session
            if ($session -and $session.CardBudgetLowMB -gt 0 -and $session.CardBudgetMB - $session.CardBudgetLowMB -ge 300) {
                Write-Host ("tip: another program took {0} MB of the card's memory during the last session (a browser, Discord or an overlay with hardware acceleration): close it while playing" -f ($session.CardBudgetMB - $session.CardBudgetLowMB)) -ForegroundColor Yellow
            }
            if ($next -ne $budget) {
                Write-Host ("stream budget: {0} -> {1} MB (last session: pool full {2} of {3} min{4}, card peak {5} of {6} MB)" -f $budget, $next,
                    $session.PinnedMinutes, $session.Minutes, $(if ($session.PoolCrash) { ', stopped on the full pool' } else { '' }), $session.PeakMB, $session.CardBudgetMB)
            }
            Set-Content -LiteralPath $budgetFile $next
        } catch { Write-Warning "stream budget: last session not read ($_), keeping $budget" }
        $opt['stream_budget'] = "$next"
    }
}

# Display refresh. Windows puts the user's own rate back when this launcher's process ends, however it ends.
if ($displayHz -eq 'auto') {
    try {
        Add-Type -Path (Join-Path $bin 'display.cs')
        $shown = [int]$opt['frame_rate'] * $(if ($hw) { Get-LarpFrameGenFactor (Join-Path $env:LARP_DATA_DIR '7952987A\settings.ini') } else { 1 })
        $hz = [LarpDisplay]::Current().dmDisplayFrequency
        $fit = Get-LarpTargetRate $shown $hz ([LarpDisplay]::Rates())
        if ($null -eq $fit) {
            Write-Warning "display: $hz Hz shows $shown frames a second unevenly (judder) and the display has no rate that fits; G-Sync / FreeSync, if it has it, removes it"
        } elseif ($fit -ne $hz) {
            if ([LarpDisplay]::SetRate($fit) -eq 0) {
                Write-Host "display: $hz -> $fit Hz while the game runs, so $shown frames a second show evenly (`$displayHz = 'off' in user.ps1 keeps $hz)"
            } else { Write-Warning "display: could not switch to $fit Hz; frames may judder at $hz Hz" }
        }
    } catch { Write-Warning "display: refresh left as it is ($_)" }
}
