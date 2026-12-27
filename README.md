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
- **🪟 Windows Window Resize & Move Fix**
  - Added native Win32 DPI-aware edge/corner resize hit-testing (`WM_NCHITTEST`) plus `DragToResizeArea` fallback, lowered the drag threshold (`4px`), and enabled `WindowDragArea` across all auth and setup screens (Login, Web Login, PlayPlay Auth, Manual Login, Main Shell).
- **⚡ Android Page & Tab Switching Smoothness**
  - Replaced full-screen `ColorFiltered` `saveLayer` in page transitions with `RepaintBoundary` + lightweight scrim, enabled Material 3 `FadeForwards` transitions on Android, grouped bottom-bar `BackdropFilter`s under `BackdropGroup` (single GPU readback per frame), restricted floating-bar `RawMagnifier` to active drags, and isolated offscreen tabs with `TickerMode` + `RepaintBoundary`.
- **🔄 In-App Updater for Flutify+**
  - Points directly to `mym1383625646/flutify-plus` releases instead of upstream `is-hp-is-mad/Flutify`, supports `plus-pre` / `plus` tags and `FlutifyPlus-*` assets (including `windows-x64-portable.zip`), passes `FLUTIFY_RELEASE_TAG` during CI builds, and verifies downloads against published `SHA256SUMS.txt`.
- **🌐 English Default UI**
  - Defaults to **English (`en`)** out of the box (including Android app/widget strings), while keeping Chinese and Japanese available in Settings.

---

## 🛠️ Technical & Code Overview

| Area | Key Files Changed | Summary of Changes |
| --- | --- | --- |
| **Android Side-by-Side Identity** | `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/res/values*/strings.xml` | Unique `applicationId` (`com.flutify.music.flutify_plus`), `Flutify+` name, separate notification channel, `taskAffinity`, and dedicated release signing. |
| **Windows Side-by-Side Identity** | `windows/CMakeLists.txt`, `windows/runner/{Runner.rc,main.cpp,media_identity.h,media_identity.cpp,protocol_handler.cpp}`, `windows/installer/flutify.iss`, `tool/package_windows.ps1`, `assets/updates/windows_update.ps1` | Separate executable (`FlutifyPlus.exe`), window/AUMID/protocol handler (`Flutify+` / `FlutifyPlus`), Inno Setup `AppId`, and isolated AppData directory. |
| **Offline Cache Play & Downloads** | `lib/services/offline/offline_audio_store.dart`, `lib/providers/downloads_provider.dart`, `lib/ui/screens/library/downloads_screen.dart`, `lib/ui/widgets/{track_tile,track_menu,track_options_sheet}.dart`, `lib/services/audio/routed_audio_engine.dart`, `lib/services/audio_player_service.dart`, `lib/app/wiring/connect_wiring.dart` | Persistent `offline_downloads/` folder, memoized `playplay_cache_index.json` lookups (zero disk I/O in UI builds), single-track & clear-all Play cache deletion, cover prefetch, and instant offline start bypassing Connect/preload delays. |
| **Smart Shuffle ✨** | `lib/providers/playback_provider.dart`, `lib/ui/screens/settings/widgets/shortcuts_dialog.dart`, `lib/l10n/app_*.arb` | 3-state shuffle (`Off → Normal → Smart ✨`), multi-seed radio recommendation interleaving (`2–5` tracks), and ✨ queue badges with swipe-to-dismiss. |
| **PlayPlay v5 & Add-to-Playlist** | `lib/ui/screens/auth/playplay_auth_screen.dart`, `lib/bootstrap/app_bootstrap.dart` | Clean `http.Client` for DPoP auth, consent auto-approve fix, 1-tap `Authorize Desktop PlayPlay`, and Spotify account playlist display with `spclient` fallback. |
| **Stop Playback on Close (Android)** | `lib/models/app_preferences.dart`, `lib/app/flutify_app.dart`, `lib/bootstrap/app_bootstrap.dart` | `stopPlaybackOnAppClose` preference (ON by default) and clean `onTaskRemoved()` pause/position save/notification dismissal. |
| **Windows Resize & Move Fix** | `windows/runner/{snap_layout.h,snap_layout.cpp}`, `lib/ui/shell/desktop/{desktop_window.dart,window_frame.dart}`, `lib/ui/flutify_material_app.dart`, `lib/ui/screens/auth/{login_screen,web_login_screen,playplay_auth_screen,manual_login_screen}.dart` | DPI-aware Win32 `WM_NCHITTEST` edge/corner resizing, `DragToResizeArea` fallback, `4px` drag threshold, and `WindowDragArea` on all desktop screens. |
| **Android Transition Smoothness** | `lib/theme/md3e_theme.dart`, `lib/ui/screens/main_shell.dart`, `lib/ui/shell/mobile/{mobile_bottom_bar.dart,android_floating_bar.dart}` | `FadeForwards` transitions, `RepaintBoundary` + scrim replacing `ColorFiltered` `saveLayer`, `BackdropGroup` GPU readback batching, drag-only `RawMagnifier`, and `TickerMode` offscreen tab isolation. |
| **In-App Updater & CI** | `lib/services/updates/update_service.dart`, `lib/models/update_release.dart`, `lib/ui/widgets/update_prompt.dart`, `.github/workflows/build-android-plus.yml`, `test/updates/{update_service_test,update_version_test}.dart` | Switched updater repo to `mym1383625646/flutify-plus`, added `plus-pre`/`plus` stage parsing & `FlutifyPlus-*` asset matching, passed `FLUTIFY_RELEASE_TAG`, published `SHA256SUMS.txt`, and ran updater tests in CI. |

---

## 📥 Download & Install

Every push to `main` automatically builds and publishes a public **Pre-release** containing:

- **Android (`arm64-v8a`)**: `FlutifyPlus-android-arm64-v8a.apk`
- **Windows (`x64` Installer)**: `FlutifyPlus-windows-x64-setup.exe`
- **Windows (`x64` Portable ZIP)**: `FlutifyPlus-windows-x64-portable.zip`
- **Checksum Manifest**: `SHA256SUMS.txt` (used by the in-app updater to verify downloads)

1. Open the [**Releases**](https://github.com/mym1383625646/flutify-plus/releases) page and download the package for your platform from the latest Pre-release.
2. Install it alongside official Flutify.
   > On Android, if you don't configure fixed signing secrets in your fork, each CI build generates a fresh signing key — uninstall the previous `Flutify+` test APK before installing a newer build (official `Flutify` stays untouched).
3. To enable offline cache play and permanent downloads inside the app, go to **Settings → Playback → Use Desktop API (PlayPlay v5) playback** and complete the 1-tap **Authorize Desktop PlayPlay** step if prompted.

---

## ⚠️ Disclaimer

- This is an unofficial third-party client **not affiliated with Spotify AB**.
- Using unofficial Desktop API (PlayPlay v5) calls — especially for bulk downloading — may violate Spotify's Terms of Service and carries a risk of account restriction. **Using a secondary account is strongly recommended.**
- All upstream credit goes to [`is-hp-is-mad/Flutify`](https://github.com/is-hp-is-mad/Flutify) (MIT License).
