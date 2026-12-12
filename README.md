# OurPort

A fork of [LarpCity](https://github.com/larpcity/larp) tuned for one thing: a steady 30 fps with a sharp picture on
8 GB graphics cards. LarpCity is a compatibility layer that runs an Xbox Series title on Windows from files you supply.

**No game files, code or assets are in here.** You need your own copy of the game. This project is not affiliated
with or endorsed by the game's developer or publisher.

## What is different from LarpCity

| Change | What it does | Where |
|---|---|---|
| Frame rate held by detail | When the card is too slow for a busy street, objects stop being drawn a little nearer. The distance grows back when there is room. Resolution is never lowered. | `source/crates/larp-gpu/src/detail.rs` |
| Frames in step with the monitor | Each picture stays up for a whole number of refreshes, so there is no tearing and no uneven motion. | `source/crates/larp-gpu/src/refresh.rs` |
| Assets in RAM | The game's disk reads are noted in one session and loaded into free RAM at the next start. It always leaves 11 GB free. | `source/crates/larp-hle/src/modules/dstorage/ram.rs` |
| Frame generation, 2x at most | Off until you turn it on. It turns itself off for the session if the game's own frames are too slow for it. | `source/crates/larp-gpu/src/dlssfg.rs` |
| Fewer people and cars | Crowd and traffic density settings, at 50% on cards up to 8 GB. | `source/crates/larp-hle/src/population.rs` |
| Launcher presets | Settings, texture pool and display rate are picked from your card, memory and monitor. | `bin/tune.ps1`, `user.ps1` |

Every setting is in the game's F10 menu.

## Folders

| Path | What |
|---|---|
| `series-s.cmd` | Starts the game. `series-s-controller.cmd` is the same with a gamepad only, `series-x.cmd` is for 16 GB cards |
| `bin/` | Launcher scripts. The program and its libraries go here too; they are not in this repository |
| `user.ps1`, `options.ini` | Your own options |
| `source/` | The program's source. Its [README](source/README.md) and [guides](source/docs/setup-and-quickstart.md) are LarpCity's |
| `tools/` | Benchmark and log tools |

The game makes `cache/`, `data/` (your saves) and `logs/` beside them.

## Build and start

You need Windows 10 or 11, [Rust](https://rustup.rs), the Visual Studio C++ build tools and the Windows SDK.

1. Build it:

   ```powershell
   cd source
   cargo build --release -p larp
   ```

2. Copy `source\target\release\larp.exe` and the folder `source\target\shader-replace` into `bin\`.
3. Copy `D3D12`, `dlss`, `fsr`, `msvcp140.dll`, `vcruntime140.dll` and `vcruntime140_1.dll` from the `bin` folder of a
   [LarpCity release](https://github.com/larpcity/larp/releases) into `bin\`.
4. Run `configure.cmd` once and name your game folder.
5. Run `series-s.cmd`. The first start builds the shader cache and can take up to an hour. Later starts are quick.

The assets are loaded into RAM from the second session on, so judge smoothness from that one.

## Frame generation on RTX 20 and 30 cards

NVIDIA's generator is made for RTX 40 and up. Two things make it run on older cards. Neither is included, and the
game starts normally without them:

- **[MFG-Unlocker](https://github.com/dashdogy/MFG-Unlocker):** put its `winmm.dll` in a folder named `mfg` beside
  `series-s.cmd`, and NVIDIA's Streamline files (the five `sl.*.dll` and `nvngx_dlssg.dll`) in `bin\streamline`.
- **FSR frame generation:** built in, works on any card. Pick it in F10.

## Measure it

```powershell
powershell -File tools\bench-run.ps1 -Name test -Seconds 300   # plays the last save for five minutes, then reports
powershell -File tools\session-check.ps1                       # reads the log of your last session
```

## Credits and licence

GPL-3.0-or-later, see [LICENSE.txt](LICENSE.txt). Based on LarpCity v1.3.1-rc.4 (commit `dd35cab6`) and changed since
2026-12-10. Parts come from:

- [LarpCity](https://github.com/larpcity/larp) and the projects it credits in its [README](source/README.md)
- [vodka](https://github.com/skuza-oss/vodka), GPL-3.0: density settings, streaming and lock-free paths
- [LarpCeption](https://github.com/larpalpatin/LarpCeption), GPL-3.0: texture unpacking
