# Starts the game with the program in this folder, in its window, and waits for it to end. Started by
# series-x.cmd (the game sees an Xbox Series X) and series-s.cmd (which passes -SeriesS); both hand on
# -Intro, which keeps the game's intro video.
#
# The game's folder is read from game-dir.txt (configure.cmd writes it), the frame-rate cap and the
# stream budget from options.ini, both in the package's folder, at each launch. The shader cache, the
# game's saves and settings, and the log stay there too: cache\, data\, logs\play.log (written anew at
# each launch).
param([switch]$Intro, [switch]$SeriesS)
$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'OurPort - leave this window open while you play'
$bin = $PSScriptRoot
$here = Split-Path -Parent $bin

$gameFile = Join-Path $here 'game-dir.txt'
if (-not (Test-Path $gameFile)) { throw 'no game-dir.txt: run configure.cmd first' }
$gameDir = (Get-Content $gameFile -TotalCount 1).Trim()
$title = Join-Path $gameDir 'game_scarlett_master.exe'
if (-not (Test-Path $title)) { throw "no game at ${title}: run configure.cmd again" }

# options.ini: `key = value` lines, `;` starts a comment. A key left out keeps the value below.
$ini = Join-Path $here 'options.ini'
$opt = @{ frame_rate = '60'; stream_budget = 'default' }
if (Test-Path $ini) {
    foreach ($line in Get-Content $ini) {
        $t = ($line -replace '[;#].*$', '').Trim()
        if (-not $t) { continue }
        $k, $v = $t -split '=', 2 | ForEach-Object { $_.Trim().ToLowerInvariant() }
        # A key this version does not know (left from an older package, as wave_lanes) is skipped, not fatal.
        if ($null -eq $v -or -not $opt.ContainsKey($k)) { Write-Warning "${ini}: skipped, not an option of this version: $line"; continue }
        $opt[$k] = $v
    }
}
if ($opt['frame_rate'] -notin '30', '40', '60') {
    throw "${ini}: frame_rate is 30, 40 or 60, not $($opt['frame_rate'])"
}
if ($opt['stream_budget'] -notmatch '^(default|[1-9][0-9]{0,6})$') {
    throw "${ini}: stream_budget is default or a number of MB (as 2000), not $($opt['stream_budget'])"
}

# Only these switches: none taken over from the shell this is started in.
Get-ChildItem env:LARP_* | ForEach-Object { Remove-Item "env:$($_.Name)" }
$env:LARP_CACHE_DIR = Join-Path $here 'cache'
$env:LARP_DATA_DIR = Join-Path $here 'data'
$env:LARP_FRAME_RATE = $opt['frame_rate']
$env:LARP_DLSS_PATH = Join-Path $bin 'dlss'
$env:LARP_FSR_PATH = Join-Path $bin 'fsr'
$env:LARP_DS_TRIGGERS = '1'
$env:LARP_PROMPTS = 'auto'
$env:LARP_TRAINER = '1'
# Optional: uncomment to enable MFGUnlocker (DLSS FG on RTX 30-series) or HDR10 output:
# $env:LARP_MFG_UNLOCKER = '1'
# $env:LARP_HDR = '1'

$logs = Join-Path $here 'logs'
New-Item -ItemType Directory -Force $env:LARP_CACHE_DIR, $env:LARP_DATA_DIR, $logs | Out-Null
$log = Join-Path $logs 'play.log'
Set-Location $here

# Your own settings: user.env and user.ps1 in the package's folder, beside options.ini. No zip carries them, so
# an update never replaces them (it replaces this file: nothing of yours belongs in here). They are read after
# the settings above and before the game starts, so what they set wins. A mistake in them is reported and the
# game starts all the same. user.example.ps1 and user.example.env show what goes in them.
$userEnv = Join-Path $here 'user.env'
if (Test-Path -LiteralPath $userEnv -PathType Leaf) {
    Write-Host "user.env: $userEnv"
    try {
        # NAME=value lines, taken as written (nothing in them is run); `#` or `;` starts a comment line.
        foreach ($userLine in Get-Content -LiteralPath $userEnv) {
            $userText = $userLine.Trim()
            if (-not $userText -or $userText -match '^[#;]') { continue }
            if ($userText -notmatch '^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
                Write-Warning "user.env: skipped, not NAME=value: $userLine"
                continue
            }
            $userName = $Matches[1]
            $userValue = $Matches[2]
            if ($userValue -match '^"(.*)"$' -or $userValue -match "^'(.*)'$") { $userValue = $Matches[1] }
            # An empty value takes the variable away.
            if ($userValue) { Set-Item -LiteralPath "env:$userName" -Value $userValue }
            elseif (Test-Path -LiteralPath "env:$userName") { Remove-Item -LiteralPath "env:$userName" }
        }
    } catch {
        Write-Warning "user.env: $($_.Exception.Message) The game starts all the same."
    }
}
$userPs1 = Join-Path $here 'user.ps1'
if (Test-Path -LiteralPath $userPs1 -PathType Leaf) {
    Write-Host "user.ps1: $userPs1"
    try {
        . $userPs1
    } catch {
        Write-Warning "user.ps1, line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message) The game starts all the same."
    }
    $ErrorActionPreference = 'Stop'
    Set-Location -LiteralPath $here
}
$args_ = @('run', "`"$title`"", '--execute')
if ($SeriesS) { $args_ += @('--console', 'series-s') }
if ($opt['stream_budget'] -ne 'default') { $args_ += @('--stream-budget', $opt['stream_budget']) }
$args_ += '--'
if (-not $Intro) { $args_ += '-skipToIIS' }
# LarpCity build line
$buildFile = Join-Path $here 'BUILD.txt'
if (Test-Path -LiteralPath $buildFile) { Write-Host ((Get-Content -LiteralPath $buildFile -TotalCount 1) + ' - official builds: github.com/larpcity/larp/releases') }
Write-Host "game: $title, as an Xbox Series $(if ($SeriesS) { 'S' } else { 'X' })"
Write-Host "options.ini: $($opt['frame_rate']) frames a second, stream budget $($opt['stream_budget'])"
Write-Host "log:  $log"
# OurPort: MFG-Unlocker (github.com/dashdogy/MFG-Unlocker, MIT), where you put its winmm.dll in the mfg folder here: DLSS
# frame generation on RTX 20/30 through NVIDIA's own Streamline (its five signed sl.*.dll in bin\streamline), in place
# of the proxy below, never beside it: two would fight over the same calls. With frame generation off in settings.ini
# it stays out, so the game's own frames run with nothing hooked. LARP_MFG_UNLOCKER, if you set it, decides instead.
$mfgDll = @($here, $bin) | ForEach-Object { Join-Path $_ 'mfg\winmm.dll'; Join-Path $_ 'mfg\MFGUnlocker.dll' } |
    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if ($mfgDll -and -not $env:LARP_MFG_UNLOCKER) {
    $slMissing = @('sl.interposer', 'sl.common', 'sl.dlss_g', 'sl.reflex', 'sl.pcl' |
        Where-Object { -not (Test-Path -LiteralPath (Join-Path $bin "streamline\$_.dll")) })
    $mfgIni = Join-Path $env:LARP_DATA_DIR '7952987A\settings.ini'
    $fgOn = (Test-Path -LiteralPath $mfgIni) -and (Select-String -LiteralPath $mfgIni -Pattern '^frame_generation = [2-6]x' -Quiet)
    if ($fgOn -and -not $slMissing) {
        $dlssgCompat = 'off'
        Write-Host "dlss frame generation: MFG-Unlocker ($mfgDll) through Streamline; take the file out to go back"
    } else {
        $env:LARP_MFG_UNLOCKER = '0'
        if ($slMissing) { Write-Host "dlss frame generation: MFG-Unlocker not used, bin\streamline has no $($slMissing -join ', ')" }
    }
}
# OurPort: NVIDIA DLSS frame generation (2x) on RTX 20/30 inside the game, with nothing running beside it:
# dlssg_for_sm86 (sdli1995, MIT; NVIDIA's own DLSS-G 310.9.16 with its kernels built for these cards) taken from the
# MFG Super Motion install, as the version.dll proxy beside larp.exe. $dlssgCompat in user.ps1: 'auto' or 'off'.
# The multiplier stays the menu's (F10 -> Frame generation, generator DLSS); off there, nothing is generated.
$dlssgDll = Join-Path $bin 'version.dll'; $dlssgIni = Join-Path $bin 'dlssg_sm86.ini'
$dlssgOurs = (Test-Path -LiteralPath $dlssgIni) -and ((Get-Content -LiteralPath $dlssgIni -TotalCount 1) -match 'OurPort')
if ($dlssgCompat -eq 'off') {
    if ($dlssgOurs) {
        Remove-Item -LiteralPath $dlssgDll, $dlssgIni -ErrorAction SilentlyContinue
        Write-Host 'dlss frame generation: RTX 20/30 support removed ($dlssgCompat = off)'
    }
} elseif ($dlssgCompat -eq 'auto') {
    $gpu = (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object Name) -join ', '
    $engine = Join-Path $env:LOCALAPPDATA 'Programs\MFG SUPER MOTION\Engine'
    $from = [ordered]@{
        'version.dll'                         = 'dlssg_compat\version.dll'
        'dlssg_sm86\backend\sm86_backend.dll' = 'dlssg_compat\sm86_backend.dll'
        'dlssg_sm86\kernels\fg_kernels.dll'   = 'dlssg_compat\fg_kernels.dll'
        'dlssg_sm86\runtime\nvngx_dlssg.dll'  = 'nvngx_dlssg.dll'
        'dlssg_sm86\LICENSE.md'               = 'dlssg_compat\LICENSE.md'
        'dlssg_sm86\THIRD_PARTY_NOTICES.txt'  = 'dlssg_compat\THIRD_PARTY_NOTICES.txt'
    }
    if ($gpu -notmatch 'RTX (20|30)\d\d') {
        if ($dlssgOurs) { Remove-Item -LiteralPath $dlssgDll, $dlssgIni -ErrorAction SilentlyContinue }
    } elseif (-not (Test-Path -LiteralPath (Join-Path $engine 'dlssg_compat\version.dll'))) {
        if (-not $dlssgOurs) { Write-Host "dlss frame generation: RTX 20/30 support needs MFG Super Motion installed ($engine); F10 offers MVFG and FSR" }
    } elseif ((Test-Path -LiteralPath $dlssgDll) -and -not $dlssgOurs) {
        Write-Warning "dlss frame generation: $dlssgDll is not ours (OptiScaler or another mod?); left as it is"
    } else {
        try {
            foreach ($to in $from.Keys) {
                $src = Get-Item -LiteralPath (Join-Path $engine $from[$to])
                $dst = Join-Path $bin $to
                $have = Get-Item -LiteralPath $dst -ErrorAction SilentlyContinue
                if (-not $have -or $have.Length -ne $src.Length -or $have.LastWriteTimeUtc -ne $src.LastWriteTimeUtc) {
                    New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
                    Copy-Item -LiteralPath $src.FullName $dst -Force
                }
            }
            # Level 1: its log (bin\dlssg_sm86\logs) says errors only. One generated frame (2x) is the most.
            Set-Content -LiteralPath $dlssgIni -Encoding ascii -Value @(
                '; OurPort: written by the launcher at every start ($dlssgCompat in user.ps1); edits here are lost',
                '[General]', 'Enabled=1', '[FrameGeneration]', 'MaxGeneratedFrames=1', '[DLSSG]', 'Optimized=1',
                '[Runtime]', 'Mode=Bundled', '[SuperResolution]', 'Mode=Off', '[Compatibility]', 'SpoofArchToGame=0',
                '[Logging]', 'Level=1')
            Write-Host "dlss frame generation: RTX 20/30 support on ($gpu); pick DLSS and 2x in F10 -> Frame generation"
        } catch {
            Remove-Item -LiteralPath $dlssgDll -ErrorAction SilentlyContinue
            Write-Warning "dlss frame generation: RTX 20/30 support not set up ($($_.Exception.Message)); F10 offers MVFG and FSR"
        }
    }
}
$p = Start-Process -FilePath (Join-Path $bin 'larp.exe') -ArgumentList $args_ -NoNewWindow -PassThru `
    -RedirectStandardOutput $log -RedirectStandardError "$log.err"
$null = $p.Handle
# OurPort: an external frame generator set in user.ps1 as $mfgExternal. It runs as its
# own program beside the game; this launcher starts it after the game and stops it when the game ends.
$mfgNote = $null; $mfg = $null
if ($mfgExternal) {
    if (Test-Path -LiteralPath $mfgExternal -PathType Leaf) {
        Start-Sleep -Seconds 5   # the game's window first
        try {
            $mfg = Start-Process -FilePath $mfgExternal -WorkingDirectory (Split-Path -LiteralPath $mfgExternal) -PassThru
            $mfgNote = "mfg: external backend started: $mfgExternal (pid $($mfg.Id))"
        } catch { $mfgNote = "mfg: external backend failed to start: $($_.Exception.Message); frame generation stays the layer's own" }
    } else { $mfgNote = "mfg: external backend not found: $mfgExternal; frame generation stays the layer's own" }
    Write-Host $mfgNote
}
$p.WaitForExit()
Get-Content "$log.err" | Add-Content $log
Remove-Item -LiteralPath "$log.err"
if ($mfgNote) {
    if ($mfg -and -not $mfg.HasExited) { Stop-Process -Id $mfg.Id -Force -ErrorAction SilentlyContinue; $mfgNote += "; stopped with the game" }
    Add-Content $log $mfgNote
}
if ($p.ExitCode -eq 0) { Write-Host "game closed normally." -ForegroundColor Green }
else {
    # OurPort: say why, not just the number (the reason is in the log, not on this console).
    Write-Host "game stopped (exit $($p.ExitCode)). Last errors in the log:" -ForegroundColor Red
    $why = Get-Content -LiteralPath $log -Tail 400 | ForEach-Object { $_ -replace '\x1b\[[0-9;]*m', '' } |
        Where-Object { $_ -match '^Error:|\bERROR\b|panicked|0x80000003|device removed' } | Select-Object -Last 3
    if ($why) { $why | ForEach-Object { Write-Host "  $($_.Substring(0, [math]::Min(300, $_.Length)))" } }
    else { Write-Host "  (no error line; see $log)" }
}
exit $p.ExitCode
