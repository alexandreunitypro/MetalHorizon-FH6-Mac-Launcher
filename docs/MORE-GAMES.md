# Forza Horizon 4, 3 and 2 in MetalHorizon: what exists, what MetalHorizon takes, the plan

Written 22 November 2026, without the games: nothing below has been run in Forza Horizon 4, 3 or 2 yet.

MetalHorizon's rules apply to every game:
- no DRM, licence, anti-tamper or anti-cheat bypass;
- the game's files are never modified, on disk or in memory;
- the player's own copy only;
- nothing from CrossOver.app;
- source code only from projects whose licence allows it, credited.

## Forza Horizon 4

### What whyAm-i/Forza-Horizon-4-patches-for-mac does (Steam edition, CrossOver 26.3)

The repository has **no licence**: its code cannot be copied into MetalHorizon (GPL-3.0). What it found can be
used, with credit.

| Its fix | What it is | In MetalHorizon |
|---|---|---|
| Launch loop: a code cave in CrossOver's `kernelbase.dll` answering `GetPackagesByPackageFamily` with `Microsoft.VCLibs.140.00_14.0.30704.0_x64__8wekyb3d8bbwe` | CrossOver's function is a stub. | **Already there.** Blackwell Engine's patch 0002 implements the function from the package repository in the registry, where `wine.inf` lists `Microsoft.VCLibs.140.00_14.0.29231.0_x64__8wekyb3d8bbwe`, as Windows answers. No code cave. To check in the game: whether it requires 14.0.30704 or later. |
| Stretched polygons: `D3D12_APPEND_ALIGNED_ELEMENT` offsets written out in a D3D12 proxy | A D3DMetal bug. | **Already there.** Blackwell Engine's tsshim has done it for every pipeline since 20 October 2026 (FH6 liveries). `HB_TSSHIM_APPEND_OFFSETS=0` turns it off. |
| `d3d12.dll` exporting ordinals 100 and 101 | The game imports them by number. | **Already there** (`tools/tsshim/d3d12.def`, the same ordinals as D3DMetal's). |
| Timestamps, shader model fallback, depth resolve | D3DMetal gaps. | **Already there** (tsshim). |
| `TargetHardwareProfiler.dll` renamed | Modifies the game's files. | **Not taken.** If the game needs it off, a DLL override (`TargetHardwareProfiler=d`) does the same without touching the game folder. To check in the game. |
| Free roam crash at `ForzaHorizon4.exe+0xD05DA0`: a vectored exception handler that skips the function and returns to its caller | Its own write-up says Arxan Anti-Tamper writes 17 bytes over the function at start-up. Skipping it works around the anti-tamper's response. | **Not taken: a bypass of an anti-tamper protection.** The way MetalHorizon can go: find what in the environment makes the protection react (Wine or Rosetta behaving unlike Windows) and fix that in the engine, as Proton does for Windows games. That needs the game. The native route (FEX) may also behave differently. |
| Drift zones: one byte of the game's code changed in memory (RVA `0x895250`, `0x5C` → `0xC3`) | Modifies the game in memory. | **Not taken.** |
| Memory leak: two pointers of the game's import table rewritten | Modifies the game in memory. | **Not taken.** If the cause is in Wine's C runtime (an aligned allocation freed by another allocator), the fix belongs in the engine. |
| Online: CrossOver's Xbox credential lookup when the Keychain search is empty | A bug in CrossOver's own code. | **To redo in the engine**, from the same sources (Blackwell Engine is built from CrossOver 26.3's), once the code is located. |
| `05-game-support/`: `OnlineFix64.dll`, a replacement `steam_api64.dll`, `steam_settings/DLC.txt`, `achievements.json` | Files that replace Steam's DRM and unlock the DLC. | **Never.** |

### The plan
1. **MetalHorizon learns several games.** Each game has its title, Steam app (FH4: 1293830), Microsoft Store
   product, executable (`ForzaHorizon4.exe`), settings folder, and its own environment and DLL overrides. The scripts
   take them from the app (`MH_GAME_EXE`, `MH_STEAM_APPID`, which exists already) instead of `forzahorizon6.exe`
   written in them.
2. **FH4 Steam**: the game installs through the player's own Steam, in MetalHorizon's Steam prefix, and plays on
   Rosetta (Blackwell Engine 1.4) or the native route.
3. **FH4 Microsoft Store / Xbox**: through xodus, if xodus handles FH4's package (a UWP package from 2018, unlike
   FH6's GDK one). To check in xodus' code first.
4. **Marked experimental**, with the after-game survey and the reports (MetalHorizon 2.2.0). The free-roam crash
   is then seen from the players' logs, without the developer owning the game.

## Forza Horizon 3, Forza Horizon 2 (and Forza Motorsport 6)

[fladnaG86/FH2-Port-AppleSilicon](https://github.com/fladnaG86/FH2-Port-AppleSilicon) is under the **MIT licence**:
MetalHorizon can use its code with the copyright notice.

It runs **Azimuth**, Almost There Games' compatibility wrapper, on CrossOver and D3DMetal. Azimuth runs these Xbox One
versions:
- Forza Horizon 2 (1.0.0.64);
- Forza Horizon 3 (1.0.125.0);
- Forza Motorsport 6 (1.0.0.44).

The port adds three things:
- a D3D12 layer;
- a `Windows.Gaming.Input` gamepad provider;
- a launcher.

The port ships no game files, no Azimuth files and no keys. The player brings Azimuth, from its official page, and
their own copy of the game.

What the port solved, now known:
- Azimuth's two GPU queues, one fence each.
- `VirtualAlloc2` with an address range: searching from the top of the range, 40–170 ms per call less.
- FH3: Azimuth's private VC14 runtime kept native (`vcruntime140`, `vcruntime140_1`, `msvcp140`, `concrt140`).
- FH3 on macOS 26: AVX advertised to Rosetta on macOS 27 and later only.
- 8x MSAA targets made 4x.
- Retina mode with an FSR 1-style upscale.

The `d3d12.dll` from archive.org named in a Reddit post for FH3 is **not used**: a binary of unknown origin, and the
port's own layer runs FH3.

### The plan
1. Bring the port's layer and gamepad provider into MetalHorizon with their MIT notice. Build them like the tsshim,
   for Blackwell Engine instead of CrossOver, and install them into a prefix of MetalHorizon's own.
2. The app asks for Azimuth's folder and the game's. It never downloads either.
3. FH3 first, as asked, then FH2. FM6 comes nearly free.
