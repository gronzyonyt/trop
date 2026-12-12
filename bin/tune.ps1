# Hardware-based tuning, dot-sourced by user.ps1 (the Larp folder). `$preset` in user.ps1: auto (by this PC's
# card and memory), low, medium, high, or off (the package's stock behaviour). Values follow docs/environment-variables.md,
# the FAQ, and the streaming reports in issues #3453, #5467 and #2728.

$LarpGpuClass = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'

# The card with the most memory (the discrete one on a laptop). Win32_VideoController caps memory at 4 GB, the driver's key does not.
function Get-LarpHardware {
    $best = $null; $bestMem = [uint64]0
    foreach ($k in Get-ChildItem $LarpGpuClass -ErrorAction SilentlyContinue) {
        $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
        if (-not $p.DriverDesc) { continue }
        $m = $p.'HardwareInformation.qwMemorySize'
        if ($null -eq $m) { $m = $p.'HardwareInformation.MemorySize' }
        if ($m -is [byte[]]) { $m = if ($m.Length -ge 8) { [BitConverter]::ToUInt64($m, 0) } else { [BitConverter]::ToUInt32($m, 0) } }
        $m = [uint64]$m
        if ($m -gt $bestMem -or -not $best) { $best = $p.DriverDesc; $bestMem = $m }
    }
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    $vc = Get-CimInstance Win32_VideoController | Where-Object CurrentRefreshRate | Select-Object -First 1
    [pscustomobject]@{
        Gpu       = "$best"
        VramGB    = [math]::Round($bestMem / 1GB, 1)
        RamGB     = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
        CommitGB  = [math]::Round($os.TotalVirtualMemorySize / 1MB, 1)
        AutoPage  = [bool]$cs.AutomaticManagedPagefile
        RefreshHz = [int]$vc.CurrentRefreshRate
        # The desktop's height: borderless, the game's output (0: not read, taken as 1080).
        OutputHeight = [int]$vc.CurrentVerticalResolution
    }
}

# low: up to 6 GB card or under 16 GB RAM (an unknown card counts as low); medium: 8 GB; high: more.
function Get-LarpTier($hw) {
    if ($hw.VramGB -lt 7 -or $hw.RamGB -lt 15) { 'low' } elseif ($hw.VramGB -lt 9.5) { 'medium' } else { 'high' }
}

# Bumped when the table changes, so settings.ini gets the new values once (launcher-preset.txt holds "tier vN").
$LarpPresetVersion = 4

# Every [picture] and [untested] setting the presets decide: low, medium, high. $null leaves the key as it is
# (personal ones: language, resolution, HUD, exposure, gamma, first person, sync, frame rate; frame generation
# above low). Version 1 lowered lighting, shadows, ray tracing and detail distances below the title's own,
# which showed light blobs, sunlight through walls, low-poly and vanishing interiors: anything that decides
# what geometry or light is seen now stays at the title's (Series S) values in every tier. The cuts left are
# effects that stand alone (hair, fur, particles, water, flares), and texture memory on the smaller cards.
$LarpPresetTable = [ordered]@{
    # [picture]. taa and scaling_mode do nothing under an upscaler; motion blur only smears.
    # quality on every tier: 720p at 1080p. balanced (626p) and performance (540p) are under CLAUDE.md 2.3's floor.
    upscaler_mode                           = 'quality', 'quality', 'quality'
    upscaler_sharpening                     = '0.5', '0.5', '0.3'
    # Off up to medium: FSR's from a 30 fps base doubled edges (log 2026-12-10) and costs GPU time and
    # card memory. high: the player's choice on RTX 40/50 (DLSS FG), else off (Get-LarpTierSettings).
    frame_generation                        = 'off', 'off', $null
    texture_detail                          = '2 levels down', '1 level down', 'full'
    taa                                     = 'default', 'default', 'default'
    scaling_mode                            = 'default', 'default', 'default'
    motion_blur                             = 'off', 'off', 'off'
    # v1.3.1 rows (settings.ini has them after its first start): grain is noise the upscaler and sharpening
    # then amplify; the vignette and the title's own lens flares are its look and stay.
    film_grain                              = 'off', 'off', 'off'
    # No reader found / the title's queues, damage, streaming: left to the title.
    desired_fps                             = 'default', 'default', 'default'
    graphics_quality_preset                 = 'default', 'default', 'default'
    texture_quality                         = 'default', 'default', 'default'
    sharpen_intensity                       = 'default', 'default', 'default'
    async_compute_enabled                   = 'default', 'default', 'default'
    transfer_queues_enabled                 = 'default', 'default', 'default'
    damage_models_enabled                   = 'default', 'default', 'default'
    texture_upgrades_a_frame                = 'default', 'default', 'default'
    texture_streaming_quality               = 'default', 'default', 'default'
    vehicle_lod_bias                        = 'default', 'default', 'default'
    # Light, shadows, ray tracing: the title's own everywhere (lower showed blobs and light through walls).
    lighting_quality                        = 'default', 'default', 'default'
    global_illumination_quality             = 'default', 'default', 'default'
    directional_shadow_quality              = 'default', 'default', 'default'
    local_shadow_quality                    = 'default', 'default', 'default'
    directional_screen_space_shadow_quality = 'default', 'default', 'default'
    world_height_shadow_quality             = 'default', 'default', 'default'
    shadow_soft_shadows                     = 'default', 'default', 'default'
    shadow_alpha_shadow_quality             = 'default', 'default', 'default'
    shadow_alpha_tinted_shadows             = 'default', 'default', 'default'
    shadow_grass_shadows                    = 'default', 'default', 'default'
    shadow_long_shadows                     = 'default', 'default', 'default'
    shadow_particle_shadows                 = 'default', 'default', 'default'
    timecycle_quality                       = 'default', 'default', 'default'
    rt_directional_shadows                  = 'default', 'default', 'default'
    rt_local_shadows                        = 'default', 'default', 'default'
    rt_lod_light_shadows                    = 'default', 'default', 'default'
    rt_dynamic_shadows                      = 'default', 'default', 'default'
    bvh_quality                             = 'default', 'default', 'default'
    reflection_quality                      = 'default', 'default', 'default'
    volumetrics_quality                     = 'default', 'default', 'default'
    volumetrics_lighting_quality            = 'default', 'default', 'default'
    volumetrics_raymarch_resolution_unclamped = 'default', 'default', 'default'
    ssro_sample_count                       = 'default', 'default', 'default'
    # Geometry, detail distance and culling: the title's own (lower showed low-poly and vanishing interiors).
    tessellation                            = 'default', 'default', 'default'
    tree_quality                            = 'default', 'default', 'default'
    tree_tessellation_enabled               = 'default', 'default', 'default'
    imposter_quality                        = 'default', 'default', 'default'
    object_detail_distance                  = 'default', 'default', 'default'
    small_cull_threshold                    = 'default', 'default', 'default'
    vehicle_hd_count                        = 'default', 'default', 'default'
    water_tessellation_quality              = 'default', 'default', 'default'
    texture_distance_all                    = 'default', 'default', 'default'
    texture_distance_high_mat               = 'default', 'default', 'default'
    texture_distance_medium_mat             = 'default', 'default', 'default'
    texture_distance_low_mat                = 'default', 'default', 'default'
    texture_distance_buildings              = 'default', 'default', 'default'
    texture_distance_objects                = 'default', 'default', 'default'
    texture_distance_hd_models              = 'default', 'default', 'default'
    texture_distance_lone_hd                = 'default', 'default', 'default'
    texture_distance_distant                = 'default', 'default', 'default'
    texture_distance_far_1                  = 'default', 'default', 'default'
    texture_distance_far_2                  = 'default', 'default', 'default'
    texture_distance_far_3                  = 'default', 'default', 'default'
    texture_distance_far_4                  = 'default', 'default', 'default'
    # A negative texture bias asks the streamer for sharper levels: more pressure on a full pool.
    texture_level_bias                      = 'default', 'default', 'default'
    # Effects that stand alone: cut on the smaller cards.
    particle_quality                        = 'low', 'low', 'default'
    lens_flares_screen_res_div_exponent     = '2', '2', 'default'
    fur_display_quality                     = 'low', 'low', 'default'
    hair_simulation_quality                 = 'low', 'low', 'default'
    hair_gpu_memory_budget                  = 'low', 'low', 'default'
    alpha_transmission                      = 'low', 'low', 'default'
    deepsurface_quality                     = 'low', 'low', 'default'
    mirror_quality                          = 'low', 'low', 'default'
    subsurface_scatter_quality              = 'low', 'default', 'default'
    pom_quality                             = 'low', 'default', 'default'
    decal_quality                           = 'low', 'default', 'default'
    map_msaa                                = 'off', 'default', 'default'
    grass_lod                               = '0.75', 'default', 'default'
    water_quality                           = 'low', 'low', 'default'
    # Fewer passers-by and cars: less of the processor's frame (larp_hle::population, vodka). New rows: set once.
    crowd_density                           = '50%', '50%', 'default'
    traffic_density                         = '50%', '50%', 'default'
    water_lighting_quality                  = 'low', 'low', 'default'
    water_simulation_quality                = 'low', 'low', 'default'
    water_surface_wave_sim_quality          = 'low', 'low', 'default'
    water_reflection_res_x                  = '256', '512', 'default'
    water_reflection_res_y                  = '128', '256', 'default'
    water_reflection_ssr                    = 'off', 'default', 'default'
    # Texture memory caps on the smallest cards only.
    decoration_texture_shift                = '1', 'default', 'default'
    people_texture_limit                    = 'low', 'default', 'default'
    people_props_texture_limit              = 'low', 'default', 'default'
    vehicle_texture_limit                   = 'low', 'default', 'default'
    weapon_texture_limit                    = 'medium', 'default', 'default'
    # Variable-rate shading shades parts of the picture coarser: off is sharper where there is room for it.
    vrs_enabled                             = 'default', 'off', 'off'
}

# The settings.ini values of a tier: the table's column, and the upscaler by card (DLSS needs an RTX card).
function Get-LarpTierSettings($tier, $hw) {
    $i = [array]::IndexOf(@('low', 'medium', 'high'), $tier)
    $s = [ordered]@{ upscaler = if ($hw.Gpu -match 'RTX') { 'dlss' } else { 'fsr' } }
    foreach ($k in $LarpPresetTable.Keys) {
        $v = $LarpPresetTable[$k][$i]
        if ($null -ne $v) { $s[$k] = $v }
    }
    if (-not $s.Contains('frame_generation') -and $hw.Gpu -notmatch 'RTX\s*(40|50)\d\d') { $s['frame_generation'] = 'off' }
    $s
}

# Render scale of each upscaler mode (crates/larp-game settings.rs). A mode that renders under 720 lines at this
# display's height (CLAUDE.md 2.3; at 1080p: balanced 626p, performance 540p, ultra performance 360p with shimmer
# and blue shoreline artifacts) is replaced by the tier's mode at each start, even after F10.
$LarpUpscalerScale = @{ 'native' = 1.0; 'ultra quality' = 0.77; 'quality' = 2 / 3; 'balanced' = 0.58; 'performance' = 0.5; 'ultra performance' = 1 / 3 }
function Test-LarpUpscalerTooSmall($mode, $hw) {
    $height = if ($hw.OutputHeight -gt 0) { $hw.OutputHeight } else { 1080 }
    $scale = $LarpUpscalerScale[$mode]
    [bool]($scale -and $height * $scale -lt 719.5)
}

# Writes the values over the keys settings.ini has, keeping its comments, line endings and encoding (no BOM).
# Keys this Larp version does not have are left out. Returns how many lines changed.
function Set-LarpSettings($path, $values) {
    $text = [IO.File]::ReadAllText($path)
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $changed = 0
    $lines = foreach ($line in $text -split "`r?`n") {
        if ($line -match '^(\w+) = (.*)$' -and $values.Contains($Matches[1]) -and $Matches[2] -ne $values[$Matches[1]]) {
            $changed++; "$($Matches[1]) = $($values[$Matches[1]])"
        } else { $line }
    }
    [IO.File]::WriteAllText($path, ($lines -join $nl), (New-Object Text.UTF8Encoding $false))
    $changed
}

# Rows a settings.ini from an older Larp lacks (Larp never adds them to an existing file; F10 puts a row it
# sets at the end of its section, larp-hle settings/file.rs File::set): added the same way, after the last
# entry of [picture]. Rows the file has are left alone. Returns the keys added.
$LarpPictureRows = @('film_grain')
function Add-LarpSettingsRows($path, $values) {
    $text = [IO.File]::ReadAllText($path)
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [Collections.Generic.List[string]]($text -split "`r?`n")
    $have = @($lines | ForEach-Object { if ($_ -match '^(\w+) = ') { $Matches[1] } })
    $add = @($LarpPictureRows | Where-Object { $values.Contains($_) -and $_ -notin $have })
    $start = $lines.IndexOf('[picture]')
    if (-not $add.Count -or $start -lt 0) { return @() }
    $end = $start + 1
    while ($end -lt $lines.Count -and -not $lines[$end].StartsWith('[')) { $end++ }
    $after = $start
    for ($i = $start + 1; $i -lt $end; $i++) { if ($lines[$i] -match '^\w+ = ') { $after = $i } }
    $lines.InsertRange($after + 1, [string[]]@($add | ForEach-Object { "$_ = $($values[$_])" }))
    [IO.File]::WriteAllText($path, ($lines -join $nl), (New-Object Text.UTF8Encoding $false))
    $add
}

# The keys of $values that settings.ini has: a newer Larp adds rows at its first start.
function Get-LarpSettingsKeys($path, $values) {
    @(foreach ($line in [IO.File]::ReadLines($path)) { if ($line -match '^(\w+) = ' -and $values.Contains($Matches[1])) { $Matches[1] } })
}

# --- Display refresh -------------------------------------------------------------------------------------
# Frames shown a second for each of the title's: 2 with frame generation on (the layer's most), else 1.
function Get-LarpFrameGenFactor($settingsPath) {
    if (-not (Test-Path -LiteralPath $settingsPath)) { return 1 }
    $fg = 'off'
    foreach ($line in [IO.File]::ReadLines($settingsPath)) {
        if ($line -match '^frame_generation = (\S+)') { $fg = $Matches[1] }
    }
    if ($fg -match '^[2-6]x$') { 2 } else { 1 }
}

# The refresh rate to show $presented frames a second evenly: the current one when it is a multiple, else the
# highest the display has at its size that is; $null when none is.
function Get-LarpTargetRate($presented, $current, $rates) {
    if ($presented -le 0 -or $current % $presented -eq 0) { return $current }
    $fit = @($rates | Where-Object { $_ % $presented -eq 0 } | Sort-Object -Descending)
    if ($fit.Count) { $fit[0] } else { $null }
}

# --- Stream budget ---------------------------------------------------------------------------------------
# The title's pool for streamed textures, models and animation. Too small and it pins full: flat textures,
# low-poly models, interiors and animations missing, and the title's own 0x80000003 at +0x2279daa when a
# scripted prestream finds it full (#3453: 4 crashes at 2200 MB on an 8 GB card, none in 2h27m at 3000).
# Too large and the card's memory overflows into shared memory (stutter). Larp's automatic value (a third of
# the card on cards under 10 GB) pins full on 6-8 GB cards, so the launcher starts higher and then calibrates.
$LarpBudgetMin = 1500
$LarpBudgetMax = 3977   # the title's own as a Series S
$LarpBudgetStep = 300

# Where calibration starts: by the card. null keeps Larp's automatic value (10 GB cards and more).
function Get-LarpStreamBudgetStart($hw) {
    # An unread card size (0) is no 4 GB card: Larp's own value comes from the adapter's real memory.
    if ($hw.VramGB -le 0) { $null } elseif ($hw.VramGB -lt 5) { 1800 } elseif ($hw.VramGB -lt 7) { 2400 } elseif ($hw.VramGB -lt 9.5) { 3000 } else { $null }
}

# What the last session's play.log says: its budget, the card's peak memory against its budget, the minutes
# the pool sat full while refusing, and whether the title stopped at the full-pool breakpoint.
function Read-LarpSession($log) {
    if (-not (Test-Path -LiteralPath $log)) { return $null }
    $budget = $null; $peak = 0; $cardBudget = 0; $cardLow = [int]::MaxValue; $pinned = 0; $minutes = 0; $world = 0; $crash = $false; $rebuilt = $false
    foreach ($x in [IO.File]::ReadLines($log)) {
        if ($null -eq $budget -and $x -match '^launch\s.*--stream-budget (\d+)') { $budget = [int]$Matches[1] }
        # An upscaler or resolution change in F10 mid-game: the title makes its renderer's resources again and
        # the card's use jumps (2026-12-10: +1.9 GB in a minute). What follows says nothing of the budget.
        elseif ($x -match "the settings' choice taken at the title's frame reset") { $rebuilt = $true }
        elseif ($rebuilt -and $x -notmatch '0x80000003') { continue }
        # rc.3+ say each minute whether it was in the world: menus and loads do not count against the pool.
        elseif ($x -match 'session watch .*minute \d+: in the world') { $world++ }
        elseif ($x -match "card's own in use (\d+) MB of a budget of (\d+) MB") {
            # One every 5 s: 12 make a minute (refusal lines come only when something was refused).
            # The session's highest budget: a drop mid-game is another program taking card memory (2026-12-10:
            # -483 MB at 02:47, 66 MB over for 6 min with 0.0 ms GPU wait), not a reason to shrink the pool.
            $peak = [math]::Max($peak, [int]$Matches[1]); $cardBudget = [math]::Max($cardBudget, [int]$Matches[2]); $cardLow = [math]::Min($cardLow, [int]$Matches[2]); $minutes++
        }
        elseif ($x -match 'streamed memory: (\d+) refusals .*in use ([\d.]+) MB of a ([\d.]+) MB budget') {
            # The in-use figure is read when the line is printed, after the title evicted (pager.rs ~1237); a
            # refusal itself means the pool total was full (pager.rs ~841), so the count alone decides.
            if ([int64]$Matches[1] -gt 100000) { $pinned++ }
        }
        elseif ($x -match '0x80000003 at larp-image-\w+\.dll\+0x2279daa') { $crash = $true }
    }
    if ($cardLow -eq [int]::MaxValue) { $cardLow = 0 }
    [pscustomobject]@{ Budget = $budget; PeakMB = $peak; CardBudgetMB = $cardBudget; CardBudgetLowMB = $cardLow;Minutes = $(if ($world) { $world } else { [math]::Floor($minutes / 12) }); PinnedMinutes = $pinned; PoolCrash = $crash; Rebuilt = $rebuilt }
}

# The next budget from the last one and what that session showed: down when the card came within 300 MB of
# its budget; up a step when the pool sat full (half the minutes or more) or the title stopped on it, while
# the card had 900 MB to spare (a step of pool is about a step of card memory); else unchanged.
# Down: by steps enough to win back the overflow, but never under Larp's own automatic value (a third of
# the card's budget, pager.rs auto_stream_budget), under which the title's prestream crashes (#3453).
function Get-LarpNextBudget($current, $s) {
    if (-not $s -or $s.Budget -ne $current -or $s.Minutes -lt 2 -or $s.CardBudgetMB -le 0) { return $current }
    $room = $s.CardBudgetMB - $s.PeakMB
    if ($room -lt 300) {
        $floor = [math]::Max($LarpBudgetMin, [math]::Ceiling($s.CardBudgetMB / 3 / 100) * 100)
        $steps = [math]::Max(1, [math]::Ceiling((300 - $room) / $LarpBudgetStep))
        return [math]::Min($current, [math]::Max($floor, $current - $steps * $LarpBudgetStep))
    }
    if (($s.PoolCrash -or $s.PinnedMinutes * 2 -ge $s.Minutes) -and $room -gt 900) { return [math]::Min($LarpBudgetMax, $current + $LarpBudgetStep) }
    $current
}
