<img width="1728" height="1117" alt="Screenshot 2026-12-16 at 20 24 58" src="https://github.com/user-attachments/assets/1eb9756f-3655-4b83-8325-4f6c44cfb960" />
# MetalHorizon X
<img width="1351" height="898" alt="Capture d’écran 2026-11-24 à 21 32 01" src="https://github.com/user-attachments/assets/187382e9-b001-401e-8cb9-d68d7468cd88" />
*GAMEPLAY on the M5 Max 64Gb MacBook Pro at Max settings on next version Snow Leopard engine in S-MODE .

**The most complete way to play Forza Horizon 6 on a Mac: your own copy from the Xbox / Microsoft Store, PC Game
Pass or Steam And your own exe., on Apple silicon. One app, one button, 60 frames a second on an M5 Pro.**

## REDEFINING THE FUTURE OF MAC GAMING WITH INDUSTRY-LEADING SOFTWARE.

**[⬇ Download the latest version](../../releases/latest)** · **[☕ Support it on Buy Me a Coffee](https://buymeacoffee.com/zaidalexandre)** · **[Report a problem](../../issues)**


## [⬇ Download the latest version](../../releases/latest)

<img width="1728" height="1117" alt="Screenshot 2026-12-16 at 20 24 58" src="https://github.com/user-attachments/assets/ea2f919a-c0e5-4fe3-82d5-c5ec39a38a3b" />

> ## 🎄 MetalHorizon X 4.0, the last update of 2026
> **I am taking a break until next year.** Thank you for playing with MetalHorizon, and for your reports, your coffees and
> your stars: they brought it this far. **If it made your Mac a gaming machine, [leave a star ⭐](../../stargazers)**: that is
> how other players find the project, and what takes it further. Merry Christmas, happy new year 2027, and beautiful roads
> to all of you.
>
> Reports still arrive during the break (Help › Report a Problem in the app): they will be read when I am back.
# Credits

**This engine stands on the work of these people and projects. Without them it would not exist. Thank you.**

| | By | What it brings | Licence |
|---|---|---|---|
| **[Highball](https://github.com/gauthierpiarrette/highball-engine)** | **Gauthier Piarrette** and contributors | The native Apple silicon route this engine follows: 35 patches to Wine, 34 to FEX, 14 to vkd3d-proton and DXVK, 8 to KosmicKrisp, the host libraries, and the signed Wine loader | LGPL-2.1-or-later for Wine, each component's own for the rest |
| **[Wine](https://www.winehq.org)** | **The Wine project** and its contributors | Windows' side of everything | LGPL-2.1-or-later |
| **[CodeWeavers](https://www.codeweavers.com)** | **CodeWeavers** | A large part of Wine's development, and CrossOver's published sources, from which the D3DMetal window support and msync come | LGPL-2.1-or-later |
| **D3DMetal and MetalFX** | **Apple** | Direct3D 12 on Metal. A separate download, as Apple made it, under Apple's own licence | Apple's |
| **[FEX](https://fex-emu.com)** | **The FEX-Emu team** | Runs the game's Intel code on Apple silicon | MIT |
| **[vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton)**, dxil-spirv | **Hans-Kristian Arntzen** and contributors | Direct3D 12 on Vulkan | LGPL-2.1, MIT |
| **[DXVK](https://github.com/doitsujin/dxvk)**, dxbc-spirv | **Philip Rebohle** and contributors | Direct3D 11 on Vulkan | zlib, MIT |
| **[Mesa](https://www.mesa3d.org)**, KosmicKrisp | **LunarG**, **Google** and the Mesa project | Vulkan on Metal | MIT |
| **[steamac](https://github.com/fxgl/steamac)** | **FX GAMES FZ LLC**, Willie Abrams, Junmin Lee, Brian Misiak, Matthew Periut and others | 49 patches to KosmicKrisp | Apache-2.0, MIT for the Mesa patches |
| **[xodus](https://github.com/xodus-gaming)** | **The xodus project**, **Olivia Ryan** | The Xbox Gaming Runtime on Wine, Xbox packages and sign-in | LGPL-2.1 for the runtime, GPL-3.0 for xodus |
| **[Ferestre](https://github.com/icex/ferestre)** | **icex** | The Xbox edition of Forza on Wine | MIT |
| **[msync](https://github.com/marzent/wine-msync)** | **Marc-Aurel Zent**, after **Zebediah Figura**'s esync | Fast synchronization on macOS | LGPL-2.1-or-later |

### The people behind single fixes

- **[prsloan](https://github.com/prsloan)** wrote the fix that lets Forza Horizon 6 join online races ([highball-engine #40](https://github.com/gauthierpiarrette/highball-engine/pull/40)). It is used here as written.
- **[Inesh Dey](https://github.com/ineshd)** tracked down the Metal bug behind the black buildings ([highball-engine #35](https://github.com/gauthierpiarrette/highball-engine/pull/35)), and wrote one of the FEX patches.
- **Tarik Caramanico** wrote another of the FEX patches.
- **[Mathias Kowoll](https://github.com/MathiasKowoll/MacGameFix)** (MacGameFix) found the Rosetta freeze that the earlier Blackwell engines worked around.


## What 4.0 brings

| | |
|---|---|
| **Snow Leopard Engine 3.0** | Built around **D3DMetal 4**, Apple's own Direct3D 12, running natively on Apple silicon: no Rosetta anywhere. Drawing is handed to the graphics chip **5 times faster** than with the engine before, and the game's calls into Windows cost 3 to 7 times less. |
| **MetalFX** | Choose DLSS in the game's own video settings: Apple's MetalFX draws it. |
| **The Paddock** | A whole window around the race: controllers, telemetry, captures, picture, performance, online, extensions, files and saves, Doctor. |
| **A Doctor for your own copy** | You have the game on a disk already? It is examined to its last file: 16,746 files in about a second, and every byte of its 171 GB in under a minute on an M5 Pro's own disk. |
| **Forza Horizon 5** | Joins Forza Horizon 6, from Xbox, Steam or a local copy. New, and not yet played from start to finish by this project: tell us how it goes. |
| **Text 20 % larger** | The window is read from a chair, with a controller in the hands. |

## Everything inside

**🎮 Play**
- **Your own copy, wherever it comes from**: Xbox / Microsoft Store, PC Game Pass, Steam, or a copy already on your disk. One
  button always does the next step.
- **It downloads the Xbox copy itself**, from Xbox's servers with your own licence: percent, speed, time left, a download that
  survives network cuts, and one that can wait for the night, between two hours you choose.
- **Your Xbox account, all of it**: online races, cloud saves, add-ons, VIP and Car Pass.
- **D3DMetal 4 installs by itself** once you accept Apple's licence. **Vulkan** (vkd3d-proton and KosmicKrisp, on Metal 4) stays
  one click away, for the day the game needs it, and takes over by itself, saying so, after repeated failures.
- **HDR** and the game's **surround sound**, mixed for the Mac's speakers and headphones.
- **Steam for Mac**: if you have CrossOver, NotProton runs both games from the Mac's own Steam. MetalHorizon fetches it, checks
  it and sets it up.

**🕹 Controllers and wheels**
- **627 controller models known by name**, on USB or Bluetooth: Xbox, PlayStation, Switch Pro, 8BitDo and the others.
- Every button, stick curve, trigger and paddle can be set, for each game and each controller. A change is in the race at once.
- **The road in your hands**: DualSense triggers that harden as the brakes bite, gears you feel, the game's sound in the motors.
- **Steer by leaning the controller**, one-handed and worn-stick profiles, sequences, a second layer of buttons.
- **A ring of shortcuts over the race**: a photo, the music, the sound, the last moments saved.
- **The Mac from the sofa**: the controller moves the pointer, a keyboard appears on screen, and you can dictate.
- **Racing wheels**: force feedback and pedals for Logitech G29, G27 and G25, and for bases that speak standard force feedback
  (MOZA, Simucube, Asetek, Cammus…). Every other wheel steers, with all its axes and buttons.

**📊 Telemetry**
- Speed, revs, G forces and tyres, in the window, over the race, or **on your phone**: scan a code and it is a dashboard. The same
  page goes over your picture in OBS.
- **Every lap kept and compared metre by metre** on the map; sprints time themselves.
- **A race engineer in your ear**: lap times, gaps, places, tyres that overheat, said aloud while you drive.
- **A tune page** that says what to change from the way you drive.

**📸 Captures and picture**
- Up to the last five minutes are always ready: one button saves them, with the sound, after the jump you did not expect to land.
- **Sharpness, light and colour** over the game's image, for a tenth of a millisecond a frame (with Vulkan), tried on the game by
  night and by day, at full size.

**🌍 Online**
- Five seconds say how your network looks to the other players, why the convoy does not form, and what to change. It can open the
  game's port on your router while MetalHorizon is open. The season's countdown and Xbox's own state are beside it.

**🧩 Extensions, files and saves**
- Every car pack, pass and expansion of both games in one place, with its price in its own store.
- **Your progress is copied** before each game when it changed: thirty copies kept, one click puts one back.
- **160 GB moved once**: to another disk without downloading again, each file read back and compared.

**📈 Performance**
- After each game: its frames, its worst moments, its hitches, and **what a setting really costs on your Mac**, two games side by
  side. What the rest of the Mac does to the game, program by program.
- **S-MODE**, which spends the Mac's free memory on speed, is being finished: greyed in 4.0, it comes in a future version.

**🩺 It looks after itself**
- **The Doctor knows 626 problems**: this Mac, its applications, the engine, the game's settings, the network, and the codes the
  game shows. It looks before and after each game, mends what it can and explains the rest. Type a code, it says what it means.
- **The Autopilot** checks before every Play, starts a failed game again once, and shows all it did.
- **It updates itself**, the engine and D3DMetal included, and keeps your settings, your sign-in and your game.
- **An MCP server** with 30 tools (Help › Connect an AI Assistant): an assistant such as Claude can diagnose your last games and
  change settings with your agreement.

**🍎 Made for the Mac**
- A black-glass window, snow behind it in winter, a menu bar, links and shortcuts, an icon of its own for each game.
- 34 languages; the newest pages are in English and French.

## Your own copy: what MetalHorizon does, and does not do

The **Local** tab starts a copy of the game you already have. Its Doctor checks the program, the libraries it needs, every file of
the game, the disk and the Windows folder around it; it repairs a damaged or incomplete copy from your original, file by file; and
it can hand the files to Steam, so that they need not be downloaded again.

- **You are responsible for that copy.** MetalHorizon and its author take no responsibility for its licence, for what its files
  contain, for its saves, or for what it does on your Mac.
- **No help with copies altered to run without their store.** MetalHorizon bypasses no protection, and says so when it meets one.
- **Recommended: the game from Steam, the Microsoft Store or Game Pass.** It is the one that stays up to date, plays online and
  keeps your progress.

## Why MetalHorizon X

|  | **MetalHorizon X** | Highball | fh6-mac-fix |
|---|---|---|---|
| Xbox / Microsoft Store copy | ✅ | – | – |
| PC Game Pass | ✅ | – | – |
| Steam copy | ✅ | ✅ | ✅ |
| A copy already on your disk | ✅ with a Doctor of its own | – | – |
| Downloads the game for you | ✅ from Xbox's servers, resumes after a cut | through Steam | through Steam |
| Your add-ons, VIP and Car Pass in the Xbox copy | ✅ | – | – |
| Setting up | one button: the app installs the engine, D3DMetal and Steam | an app, with a recipe for the game | a step-by-step guide in the Terminal |

Highball and fh6-mac-fix as their own pages described them on 22 November 2026. They are fine projects, and MetalHorizon owes a lot
to Highball's work (see [Credits](#credits)).

## Get started

**You need**
- An Apple silicon Mac (M1 or later) with **macOS 27**. 16 GB of memory is a start, 24 GB and more is comfortable.
- About **175 GB** free for the Xbox copy, on an SSD, outside iCloud Drive.
- Your own Forza Horizon 6 (or 5).

Nothing else: MetalHorizon downloads Snow Leopard Engine and Apple's D3DMetal 4 by itself. No CrossOver, nothing to download by hand.

**First start**: download **[MetalHorizon-4.0.1.dmg](../../releases/download/v4.0.1/MetalHorizon-4.0.1.dmg)**, open it, drag **MetalHorizon** onto Applications, then open it. It is not notarized yet: the first time, macOS asks you
to confirm in System Settings › Privacy & Security › **Open Anyway**. Then follow the button:
- **Xbox / Microsoft Store or Game Pass**: Install the Engine, Sign In with Microsoft (on Microsoft's own page), Download the Game,
  **Play**.
- **Steam**: Install the Engine, Install Steam, sign in to Steam, then **Play**: Steam starts the game, as on Windows.
- **Local**: choose the game's program in its folder, then **Play**.

The first race is the slowest: the game prepares its shaders. Let its bar finish once.

## How it works

```
forzahorizon6.exe          Xbox: unlocked in memory with your licence, never written to disk. Steam: started by Steam.
 └─ Snow Leopard Engine 3  everything below is Apple silicon code: no Rosetta
     ├─ Wine 12.0-rc1      Windows' side, with more than a hundred patches for this game
     ├─ FEX                translates the game's Intel code
     ├─ D3DMetal 4         Apple's Direct3D 12 on Metal, with MetalFX (the default)
     ├─ Vulkan             vkd3d-proton on KosmicKrisp, on Metal 4 (the backup)
     ├─ xgameruntime       Xbox sign-in, store and cloud saves, through xodus-service
     └─ GameInput          controllers and wheels as on Windows
```

## Good to know

- **The game's files are never altered or redistributed.** The copy protection, the licence check and the anti-cheat are not
  bypassed: the game accepts its own licence, and every fix lives in the compatibility layer.
- **Your Microsoft password never goes through MetalHorizon.** You sign in on Microsoft's own page; the account stays in the macOS
  Keychain.
- The game is shown an NVIDIA RTX 4070 (with D3DMetal) or an Intel Arc A750 (with Vulkan), so that its hardware check passes.
- Apple's D3DMetal is used as Apple made it, only after you accept Apple's licence. Nothing from CrossOver.app is used.
- This is unofficial software. Nobody can promise that Microsoft will never act on an account used this way, especially online. Use it
  at your own risk.

**Known limits in 4.0**
- D3DMetal 4 is a beta of Apple's. If the game stops with it, MetalHorizon offers Vulkan, and Settings › Graphics has the choice.
- Leave the game's ray tracing off.
- Wheels whose force feedback goes through their makers' own Windows drivers (Thrustmaster, Fanatec, Logitech G920, G923, PRO) steer
  without it.
- Part of the Doctor's older explanations are in English only.

## Support the project

Every build is free and public, the same day, for everyone. Your support pays for the time spent finding why a picture stops for half a
second, and for an Apple Developer account, so that macOS opens the app without a warning.

**[☕ Support it on Buy Me a Coffee](https://buymeacoffee.com/zaidalexandre)** (also the cup at the top of the app's window) ·
**[⭐ Star the project](../../stargazers)** · details in [SPONSORS.md](SPONSORS.md).


## Docs

- [`docs/XODUS-ROBUSTNESS.md`](docs/XODUS-ROBUSTNESS.md): the 50 changes that make the download and the Xbox sign-in sturdy
- [`docs/ANALYSE-FH6-STORE-MACOS.md`](docs/ANALYSE-FH6-STORE-MACOS.md): technical analysis of the Store edition (French)
- [`engine/README.md`](engine/README.md) and [`docs/PASSATION-IA.md`](docs/PASSATION-IA.md): the first engines and their history

Unofficial. Not affiliated with or endorsed by Microsoft, Xbox, Valve, Playground Games, Apple, CodeWeavers or NVIDIA. Forza Horizon and
Xbox are trademarks of Microsoft.

## License

GPL-3.0: this repository includes GPL-3.0 code from Highball and patches to xodus. The patches to Wine follow
Wine's license, LGPL-2.1-or-later.
