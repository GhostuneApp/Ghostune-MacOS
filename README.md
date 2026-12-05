<p align="center"><img width="96" src="assets/icon-mac.png" alt="Ghostune icon"></p>
<h1 align="center">Ghostune for Mac</h1>

<p align="center">
  <a href="#install">Install</a> •
  <a href="#features">Features</a> •
  <a href="#usage">Usage</a> •
  <a href="#build-from-source">Build from source</a> •
  <a href="#faq">FAQ</a>
</p>

<p align="center">
  Your TikTok sounds, kept like your music, now on the Mac.<br>
  Turn a public TikTok collection into an offline library, watched over by Spooky the ghost.
</p>

<p align="center">
  <a href="https://github.com/GhostuneApp/Ghostune-MacOS/releases/latest"><img src="https://img.shields.io/github/v/release/GhostuneApp/Ghostune-MacOS?style=flat-square&color=B38BFF&label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-B38BFF?style=flat-square" alt="macOS 15+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20SwiftData-7373FA?style=flat-square" alt="SwiftUI and SwiftData">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/GhostuneApp/Ghostune-MacOS?style=flat-square&color=7373FA" alt="License"></a>
  <a href="https://ko-fi.com/ghostune"><img src="https://img.shields.io/badge/Ko--fi-support-B38BFF?style=flat-square&logo=ko-fi&logoColor=white" alt="Support Ghostune on Ko-fi"></a>
</p>

## Overview

Ghostune takes the link of a public TikTok collection, downloads the sound of every video onto your Mac, and plays it back like a music app.

Everything happens on your Mac. There is no server and no account: [yt-dlp](https://github.com/yt-dlp/yt-dlp) runs inside the app on an embedded Python 3.14. Your collections stay in sync, so a sound you save in TikTok shows up in Ghostune the next time it checks.

This is the Mac version of [Ghostune for iPhone](https://github.com/GhostuneApp/Ghostune-IOS). The interface is in French.

## Screenshots

<p align="center">
  <img src="assets/screenshots/stage.png" alt="The stage: the TikTok clip of the sound playing, and the list beneath it">
</p>
<p align="center">
  <img src="assets/screenshots/queue.png" alt="The queue panel, with the sounds up next">
</p>
<p align="center">
  <img src="assets/screenshots/settings.png" alt="Settings, shown inside the window">
</p>

## Install

1. Download `Ghostune-<version>.dmg` from the [latest release](https://github.com/GhostuneApp/Ghostune-MacOS/releases/latest).
2. Open it and drag **Ghostune** into **Applications**.
3. Open Ghostune from Applications.

Requires macOS 15 Sequoia or later, on an Apple silicon or Intel Mac. The app is signed with a Developer ID and notarized by Apple, so it opens without a warning.

## Features

| Feature | What you can do |
|---|---|
| **Import a collection** | Paste a collection link with **+** (⌘N), or share it from Safari with **Partager → Ghostune**. A single video link works too. |
| **Offline library** | Every sound is stored on your Mac. Liked sounds, all sounds, recently played, collections and playlists live in the library panel on the left. |
| **Auto sync** | Collections refresh at launch and then regularly (at most every 30 minutes). Your own order and removed sounds are kept. |
| **Player** | Player bar at the bottom, shuffle, repeat, a queue you can reorder, sleep timer, speed with a "slowed / sped up" effect. Media keys and Control Center work. |
| **Sound** | Crossfade between tracks, volume levelling across sounds, and a 10-band equalizer with 12 presets. |
| **Video** | The original TikTok clip loops on the now-playing page, in sync with the sound. |
| **Lists** | Sort by title, creator, date added or duration. Double-click to play, right-click for actions, drag a sound onto a playlist to add it. |
| **Edit lists** | Rename a collection or playlist, pick a cover image, reorder or remove sounds. |
| **Search** | Find sounds by title, artist or @creator (⌘F). |
| **Stays up to date** | Update yt-dlp from **Réglages → Moteur** when TikTok changes, without reinstalling the app. |

## Usage

1. In TikTok, open **Profile → Favorites → Collections**, pick a collection and make sure it is **public**.
2. Copy its link, then in Ghostune press **+** (⌘N) and paste it. From Safari, you can also use **Share → Ghostune**.
3. Spooky reads the collection and downloads the sounds. Right-click a collection to sync it again.

Shortcuts and automations can open `ghostune://add?url=<encoded link>` (`tiktokplayer://` works too).

### Keyboard

| Key | Action |
|---|---|
| Space | Play / pause |
| ⌘→ / ⌘← | Next / previous |
| ⌥⌘→ / ⌥⌘← | Forward / back 10 seconds |
| ⌘↑ / ⌘↓ | Volume |
| ⌘L | Show the sound playing |
| ⌥⌘U | Queue |
| ⌥⌘E | Equalizer |
| ⌘N / ⇧⌘N | Add a collection / new playlist |
| ⌘R | Sync every collection |
| ⌘F | Search |

If downloads start failing, go to **Réglages → Moteur → Mettre à jour yt-dlp**, then quit and reopen the app.

## Build from source

You need a Mac with Xcode 16 or later (macOS 15 SDK), Python 3 with pip, and optionally [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
git clone https://github.com/GhostuneApp/Ghostune-MacOS.git
cd Ghostune-MacOS
./scripts/bootstrap.sh
open Ghostune.xcodeproj
```

`bootstrap.sh` downloads Python for macOS into `Vendor/python` and installs yt-dlp and certifi into `Python/app_packages`.

The project signs with a **Developer ID Application** certificate (team `8MM5MR5TJ9`). To build with your own account, change `DEVELOPMENT_TEAM` and the bundle identifiers in `project.yml`, then run `xcodegen generate`. A build phase (`scripts/embed-python.sh`) trims the embedded Python and signs every library inside it.

### Releasing

Store your notarization credentials once (an app-specific password from appleid.apple.com):

```sh
xcrun notarytool store-credentials ghostune --apple-id <your Apple ID> --team-id 8MM5MR5TJ9
```

Then build, sign, notarize and staple the DMG:

```sh
./scripts/release.sh
```

The DMG lands in `Release/`. `NOTARIZE=0 ./scripts/release.sh` makes a signed DMG without notarizing, for local tests.

## FAQ

**Does Ghostune send my data anywhere?**
No. Ghostune talks only to TikTok (to read collections and download sounds) and to GitHub (when you update yt-dlp). Your library stays in `~/Library/Application Support/Ghostune`.

**Can I import a private collection?**
No. The collection must be public in TikTok.

**Where are my sounds?**
In `~/Library/Application Support/Ghostune/Media`. **Réglages → Stockage → Afficher dans le Finder** opens the folder.

## Support Ghostune

Ghostune is free, open source and has no ads or tracking. If it found a home on your Mac, you can support its development on Ko-fi: it helps pay for the Apple developer fee and keeps new features coming.

<p align="center"><a href="https://ko-fi.com/ghostune"><img src="https://ko-fi.com/img/githubbutton_sm.svg" alt="Support Ghostune on Ko-fi"></a></p>

## Credits

- [yt-dlp](https://github.com/yt-dlp/yt-dlp) (Unlicense) downloads the sounds.
- [Python-Apple-support](https://github.com/beeware/Python-Apple-support) by BeeWare provides the embedded Python.
- Icons from [Lucide](https://lucide.dev) (ISC, see [LICENSES/lucide.txt](LICENSES/lucide.txt)).

## License

[GPL-3.0](LICENSE)
