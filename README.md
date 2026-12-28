<div align="center">

<br/>

<img src="altstore/waveon-icon.png" alt="Waveon app icon" width="150" />

# Waveon

### A fast, ad-free music player for iPhone and iPad — by HX Media

<br/>

[![Version](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2F222769%2FBitChord-iOS%2Fhxmedia%2Faltstore%2Fhx-repo.json&query=%24.apps%5B0%5D.versions%5B0%5D.version&label=version&style=for-the-badge&labelColor=0d1117&color=FA2D48)](#install)
[![License](https://img.shields.io/badge/license-GPL--3.0-0d1117?style=for-the-badge)](LICENSE)
[![Platform](https://img.shields.io/badge/iOS-17%2B-0d1117?style=for-the-badge)](#requirements)

<br/>

[**waveon.hxali.com**](https://waveon.hxali.com) · [Install](#install) · [Features](#features) · [Building](#building-from-source) · [Credits](#credits) · [Legal](#disclaimer-and-legal-notice)

</div>

> [!IMPORTANT]
> Waveon is not affiliated with, endorsed by, or connected to YouTube, Google, Spotify, Discord or Apple in any way. Use it at your own discretion.

---

## What this is

**Waveon** is a native SwiftUI music player for iPhone and iPad. It streams the YouTube Music catalogue, plays music videos, syncs lyrics, downloads for offline, and lets you listen together with friends — no App Store, no account, and no tracking.

Waveon is a rebranded, independently distributed build of the open-source **BitChord iOS** app, which is itself a port of [BitChord for Android](https://github.com/kushagrasinghx/BitChord) by [Kushagra Singh](https://github.com/kushagrasinghx). It stays faithful to that project's design and behaviour; the [porting notes](docs/PORTING.md) map each module to its upstream source. See [Credits](#credits).

The quickest way to install is the home page: **[waveon.hxali.com](https://waveon.hxali.com)**.

## Features

### Playback & audio

- Search, browse and play the YouTube Music catalogue: Home, Explore, moods and genres, artist, album and playlist pages.
- Hi-Res Lossless, Lossless and Dolby Atmos where the source offers it, with separate quality for Wi-Fi and mobile data.
- Optional add-on sources for lossless and Atmos streams, with YouTube Music as the fallback. Sources can be added, tested and reordered.
- Crossfade and Automix, which plans each transition from the beat grid and vocal activity of both tracks.
- Loudness normalization, skip silence, stereo widening and a built-in equalizer.
- A sleep timer, an adjustable on-device song cache, and "stats for nerds" (codec, bitrate and the audio pipeline).
- AirPlay, Bluetooth and steering-wheel controls.

### Music videos

- Watch the music video inline on the player, locked to the audio engine so the transport drives it.
- Full-screen and landscape playback.

### Lyrics & karaoke

- Time-synced lyrics with line and word highlighting, from several providers, with a timing offset and inline translation.
- Share selected lines as an image card. Lyrics are kept on the device per track.
- Karaoke mode.

### Library, sources & offline

- Sign in with a Google account for your YouTube Music library, playlists and history; add several accounts and switch profiles.
- Import Spotify playlists and browse your Spotify library (matched on YouTube Music).
- Download tracks for offline play — including FLAC where available — with metadata and lyrics written into the file, and back downloads up to Google Drive.
- Import your own files, and play music from SMB and WebDAV shares on your network.
- Export and import settings and listening history as JSON.

### Social & integrations

- **Listen Together**: host a listening party and invite others with a 6-character code, a link, or a QR code.
- **Replay**: listening statistics by period, with a shareable poster.
- Scrobbling to Last.fm and ListenBrainz.
- **Discord Rich Presence** with in-app Discord sign-in — track, artist, progress and audio quality.

### Look, feel & system

- Animated cover art on the player and Lock Screen, player colours taken from the artwork, a landscape layout and iPad support.
- Alternate app icons, and the interface in 17 languages.
- Lock Screen and Control Center controls, Home Screen widgets, Live Activities and the Dynamic Island.
- Siri / App Intents for playback, a Share extension that opens YouTube/YouTube Music links in Waveon, and a web remote to control playback from any browser on your network.
- A CarPlay interface (needs Apple's CarPlay audio entitlement, which the project does not carry).

## Requirements

- iPhone or iPad running **iOS 17 or later**.
- A sideloading app such as **FlareStore**, **AltStore** or **SideStore**. Waveon is not on the App Store.

## Install

Waveon is distributed as an IPA through a sideloading source. The easiest route is **[waveon.hxali.com](https://waveon.hxali.com)**, which has one-tap buttons and a direct IPA download.

To add it manually:

1. Install **FlareStore**, **AltStore**, **SideStore**, or another app that reads AltStore-format sources.
2. Add this source / repo URL:

   ```
   https://raw.githubusercontent.com/222769/BitChord-iOS/hxmedia/altstore/hx-repo.json
   ```

3. Install **Waveon** from the source.

Or grab the IPA directly from [Releases](https://github.com/222769/BitChord-iOS/releases/latest) and install it with your sideloader.

To update, install the new version over the old one from your source — downloads, library and settings carry over. The in-app updater also checks this same source.

## Building from source

A Mac is only needed to **build** Waveon locally; to **install** it, use the source above. Release builds are produced by CI and published to the source automatically.

### What you need

- A Mac with Xcode 27 (the Simulator needs no signing; a device needs an Apple ID).

### Open the project

```sh
git clone https://github.com/222769/BitChord-iOS.git waveon
cd waveon
open BitChord.xcworkspace
```

Open the workspace (not the `.xcodeproj`) — it contains the app project and the `BitChordKit` package. Pick the `BitChord` scheme; Xcode resolves the Swift package dependencies on first open.

### Signing for a device

Automatic signing is used with no team set. To run on your own device, set your team under Signing & Capabilities for the `BitChord`, `BitChordWidgetExtension` and `BitChordShareExtension` targets, change the bundle identifiers to a prefix you own (the extensions must keep the app's identifier as their prefix), and update the app group `group.com.music.bitchord` in `App/Config/*.entitlements` and `App/Shared/SharedConstants.swift`. Do not commit these changes.

### Optional keys

`LASTFM_API_KEY` and `LASTFM_API_SECRET` enable Last.fm sign-in, scrobbling, and the genre chart in Replay. Without them the app still builds and runs. Get a key from [Last.fm](https://www.last.fm/api/account/create) and pass both as build settings, or add them as user-defined settings on the `BitChord` target (keep them out of commits).

### Command-line scripts

The scripts in `scripts/` wrap the common builds — for example `scripts/kit-test.sh` (BitChordKit tests, no simulator), `scripts/sim-test.sh` (the test plan on a simulator), and `scripts/make-ipa.sh` (an unsigned Release IPA). Live-service tests are skipped unless `BITCHORD_LIVE_TESTS=1` is set.

## Project layout

The Xcode project, workspace and Swift package keep their original `BitChord` names internally (bundle id `com.music.bitchord`); only the product is branded Waveon.

```
BitChord.xcworkspace      open this
App/
  BitChord.xcodeproj      app, widget, Share extension and test targets
  BitChord/               the SwiftUI app: screens, navigation, CarPlay, App Intents
  BitChordWidget/         Home Screen widgets
  BitChordShare/          Share extension
  Shared/                 code compiled into the app and both extensions
  Config/                 Info.plists and entitlements
BitChordKit/              Swift package with all non-UI logic, one module per subsystem
  Sources/                InnerTube, StreamResolution, Playback, Lyrics, Downloads,
                          ListenTogether, Integrations, Replay, Canvas, and more
scripts/                  build, test and packaging scripts
altstore/                 the HX-Repo sideloading source (hx-repo.json) and icons
docs/PORTING.md           feature checklist and porting decisions
```

`BitChordKit/Package.swift` lists the Android source each module ports; Android paths in code comments are relative to `app/src/main/java/com/music/bitchord/` in the [upstream repository](https://github.com/kushagrasinghx/BitChord).

## Contributing

Issues and pull requests are welcome — please open an issue first for anything larger than a bug fix, and read the [code of conduct](CODE_OF_CONDUCT.md). If your change concerns the app's core behaviour rather than this distribution, consider contributing it [upstream](https://github.com/kushagrasinghx/BitChord) too, so the whole community benefits.

## Credits

### BitChord

Waveon is built on **[BitChord](https://github.com/kushagrasinghx/BitChord)** by **[Kushagra Singh](https://github.com/kushagrasinghx)**, licensed under GPL-3.0. The design, the features and most of the behaviour come from that project, and the Android source is the reference for every module here. **If you like Waveon, please support the [upstream project](https://github.com/kushagrasinghx/BitChord).** Thanks also to the [contributors to BitChord for Android](https://github.com/kushagrasinghx/BitChord/graphs/contributors).

### Credited by the BitChord project

- [binimum](https://github.com/binimum/am-lyrics) for the Apple-style lyrics animation, which the lyrics view ports. binimum also runs the BiniLyrics and LyricsPlus services the app reads lyrics from.

### Third-party code and models

[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) lists every third-party work in this repository or linked into the app, with its licence. In short:

- [AMSMB2](https://github.com/amosavian/AMSMB2), which wraps libsmb2 (LGPL-2.1), for SMB shares.
- [ONNX Runtime](https://onnxruntime.ai) (MIT) to run the Automix models.
- [Orchard](https://github.com/SFG5453/Orchard) by SFG545 — the Automix analyzer and several Automix files are ported from Orchard through BitChord and stay under AGPL-3.0.
- The Beat This! beat model by CPJKU and the Open-Unmix vocals model by Inria and SigSep.
- Stream resolution follows NewPipe Extractor, InnerTubeX and zemer-cipher; the Discord integration ports Kizzy; artwork colours port AndroidX Palette and ColorUtils.

### Services

Lyrics come from lrc.red, LRCLIB, Genius, KuGou, BetterLyrics, BetterLyrics Portato, BiniLyrics, LyricsPlus, Unison, YouTube Music and YouTube captions. Animated covers come from Apple Music, Tidal, Spotify and a community canvas index. Thanks to the people who run these services.

## Disclaimer and legal notice

Waveon is an independent, community-driven third-party audio player and client. It is not associated with Google LLC, YouTube, YouTube Music, Spotify, Discord, Apple Inc. or any of their parent companies.

- **No media hosting.** Waveon does not host, upload or store copyrighted music. It plays files you import, files on your own network shares, and streams from public or user-authenticated APIs.
- **Fair use and API usage.** This software is made for personal research, education and fair use. You are responsible for making sure your use complies with your local copyright laws and the relevant Terms of Service.
- **No guarantee of service.** Waveon does not guarantee that any third-party platform will keep working with it.
- **Copyleft.** Waveon is free software under GPL-3.0. Anyone may sell or redistribute copies, but every distribution must come with the corresponding source under the same license.

## License

Waveon is licensed under the [GNU General Public License v3.0](LICENSE). It is a build of the BitChord iOS app, a port of BitChord for Android, which is GPL-3.0 — so this project carries the same license. Files ported from Orchard remain under the [GNU Affero General Public License v3.0](LICENSES/AGPL-3.0.txt), as their headers state. See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for the full list.
