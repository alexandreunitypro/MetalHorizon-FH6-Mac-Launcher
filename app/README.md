# MetalHorizon app

The macOS launcher: sign in with your Microsoft account, download Forza Horizon 6 (Xbox / Microsoft Store edition)
from the official Xbox servers, press Play. SwiftUI, macOS 14+, Apple silicon. GPL-3.0, like the rest of the repository.

## What it does

| Button | What runs |
|---|---|
| **Sign in with Microsoft** | `xodus-cli login` inside the bundled *Xodus Login.app*, on Microsoft's own page. The session goes to the macOS Keychain (`Xodus Service` items); the app never sees the password. |
| **Download from Xbox** | `xodus-cli streaming 9nr1r1xwlcnb <game folder>`. xodus only gets a licence, and so the files, for a game your account owns. |
| **Play** | [`Resources/metalhorizon-play.sh`](Resources/metalhorizon-play.sh): exactly what `tools/jouer.sh` does (same environment, same command, checked with `MH_DRY_RUN=1`), with the folders chosen in the app. It starts `xodus-service` if it is not running. |

Logs: `~/Library/Logs/MetalHorizon/` (button *Open logs*).

## What it still needs (prototype 0.1)

- **The Wine engine** built from [`engine/`](../engine/). It is not downloadable yet.
- **CrossOver.app** installed: its d3d12 bridge and x86_64 libraries are still used, as in `jouer.sh`.
- **D3DMetal 4** from Apple's Game Porting Toolkit 4: pick the mounted toolkit or its `redist/lib/external` folder.
  It is Apple's and is never shipped with MetalHorizon.
- A game folder with a short path, such as `~/FH6`, that is a real folder (not a link) and is not in iCloud Drive.

## Build

```sh
bash app/build-app.sh 0.1.0
```

Output in `app/dist/`: `MetalHorizon.app`, `MetalHorizon-0.1.0.zip`, `xodus-source-0.1.0.tar.gz` (the GPL-3.0 source of the
two bundled xodus binaries) and `SHA256SUMS`. The script stops if a D3DMetal, d3d12 or CrossOver file ends up in the app.
The app is signed ad hoc, not notarized: macOS asks for confirmation the first time.

`MH_SNAPSHOT=<file.png> app/dist/MetalHorizon.app/Contents/MacOS/MetalHorizon` draws the window into an image and quits.
