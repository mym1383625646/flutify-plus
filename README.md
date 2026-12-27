<div align="center">

<img src="assets/brand/flutify_logo_1024.png" width="108" alt="Flutify+" />

# Flutify+ (Android & Windows)

**Side-by-side Android & Windows mod of [Flutify](https://github.com/is-hp-is-mad/Flutify) with Offline Cache Play, Permanent In-App Downloads, and Smart Shuffle ✨**

[Download Latest Pre-release](https://github.com/mym1383625646/flutify-plus/releases) · [راهنمای فارسی (Persian Guide)](README_FA.md)

[![Pre-release](https://img.shields.io/github/v/release/mym1383625646/flutify-plus?include_prereleases&label=Pre-release&color=1db954)](https://github.com/mym1383625646/flutify-plus/releases)
![Android](https://img.shields.io/badge/Android-arm64--v8a-3DDC84)
![Windows](https://img.shields.io/badge/Windows-x64-0078D6)
![Theme](https://img.shields.io/badge/Theme-MD3E%20%26%20Hyper%20Glass-6750A4)

</div>

---

## ✨ What's New in Flutify+

Built directly on top of [`is-hp-is-mad/Flutify`](https://github.com/is-hp-is-mad/Flutify) while strictly preserving its **Material 3 Expressive (MD3E)** and **Hyper Glass** themes:

- **📦 Side-by-Side Install**
  - **Android**: uses its own package ID (`com.flutify.music.flutify_plus`), launcher name (**Flutify+**), notification channel, `taskAffinity`, and dedicated release signing so it installs cleanly alongside official Flutify without conflict.
  - **Windows**: uses its own executable (`FlutifyPlus.exe`), window/AUMID/protocol handler (`Flutify+` / `FlutifyPlus`), installer AppId, and isolated data folder (`%APPDATA%\FlutifyPlus\FlutifyPlus`).
- **🎧 True Offline Cache Play**
  - Tracks played via **Desktop API (PlayPlay v5)** are automatically indexed (`playplay_cache_index.json`) with full metadata buffered before disk write.
  - Replay cached or downloaded `.ogg` tracks **instantly with no internet** — memoized index lookups avoid disk I/O during UI builds, album covers prefetch once on index, and offline playback bypasses Connect/preload delays.
  - Delete individual tracks from **Play cache** (trash button, swipe-to-delete, or `⋮` menu) or clear all cached tracks without touching permanent downloads.
- **⬇️ Permanent In-App Downloads (`Downloads & Cache`)**
  - Stored separately in `offline_downloads/` so LRU cache eviction or clearing the audio cache **never deletes your downloads**.
  - Download individual tracks from the track `⋮` menu or long-press sheet, or download entire playlists from the playlist header (`⬇`).
  - Concurrent download queue (2 at a time), inline circular progress & downloaded badges on track rows, dedicated **Library → Downloads & Cache** screen (`Downloaded` and `Play cache` tabs), and usage/clear controls in **Settings → Storage**.
- **🔀 Smart Shuffle ✨**
  - 3-state shuffle button: **`Off → Normal Shuffle → Smart Shuffle ✨`**.
  - Queries Spotify song radios (`getSongRadio`) across up to 3 seeds from the current playlist/album, deduplicates existing tracks, and interleaves fresh recommendations at your chosen interval (**2–5 tracks**, configurable in **Settings → Playback → Smart Shuffle interval**).
  - Recommended tracks show a **✨ Recommended** badge in the **Queue** and can be swiped left to dismiss.
- **🔧 Android PlayPlay v5 Reliability Fixes**
  - Uses a clean `http.Client` for Desktop DPoP token exchange (prevents accidental session invalidation on initial `401` DPoP nonce challenges).
  - Enables consent auto-approve during the OAuth `preparing` phase and adds a dedicated **1-tap `Authorize Desktop PlayPlay`** screen in **Settings → Playback** with live status & last-error diagnostics.
  - Streaming fallback (`fallback.open`) when PlayPlay falls back to Widevine.
- **📋 Add-to-Playlist Fix**
  - Fixed Android `⋮` menu only listing local device playlists: it now shows your **Spotify account playlists** immediately and falls back to `spclient` `playlist/v2/.../changes` when Pathfinder mutations fail.
- **⏹️ Stop Playback on App Close (Android)**
  - Swiping Flutify+ away from Recents now cleanly pauses playback, saves your position, and dismisses the media notification (configurable under **Settings → Playback → Stop playback when app is closed**; minimizing with Home still plays in the background).
- **🌐 English Default UI**
  - Defaults to **English (`en`)** out of the box (including Android app/widget strings), while keeping Chinese and Japanese available in Settings.

---

## 📥 Download & Install

Every push to `main` automatically builds and publishes a public **Pre-release** containing:

- **Android (`arm64-v8a`)**: `FlutifyPlus-android-arm64-v8a.apk`
- **Windows (`x64` Installer)**: `FlutifyPlus-windows-x64-setup.exe`
- **Windows (`x64` Portable ZIP)**: `FlutifyPlus-windows-x64-portable.zip`

1. Open the [**Releases**](https://github.com/mym1383625646/flutify-plus/releases) page and download the package for your platform from the latest Pre-release.
2. Install it alongside official Flutify.
   > On Android, if you don't configure fixed signing secrets in your fork, each CI build generates a fresh signing key — uninstall the previous `Flutify+` test APK before installing a newer build (official `Flutify` stays untouched).
3. To enable offline cache play and permanent downloads inside the app, go to **Settings → Playback → Use Desktop API (PlayPlay v5) playback** and complete the 1-tap **Authorize Desktop PlayPlay** step if prompted.

---

## ⚠️ Disclaimer

- This is an unofficial third-party client **not affiliated with Spotify AB**.
- Using unofficial Desktop API (PlayPlay v5) calls — especially for bulk downloading — may violate Spotify's Terms of Service and carries a risk of account restriction. **Using a secondary account is strongly recommended.**
- All upstream credit goes to [`is-hp-is-mad/Flutify`](https://github.com/is-hp-is-mad/Flutify) (MIT License).
