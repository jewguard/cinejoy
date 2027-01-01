<div align="center">

<br>

# GuruStream

**Movies and series, in a native shell for Android, Windows and macOS.**

<br>

[![Latest release](https://img.shields.io/github/v/release/Antisocialdude/GuruStreamm?style=for-the-badge&label=latest&color=95ff50)](https://github.com/Antisocialdude/GuruStreamm/releases/latest)
[![License: GPL v3](https://img.shields.io/badge/license-GPLv3-1f1f1f?style=for-the-badge)](LICENSE)

<br>

</div>

GuruStream wraps [gurustreams.vercel.app](https://gurustreams.vercel.app/) in a native app. The site is shown exactly as it appears in a browser: the phone layout on Android and the desktop layout on Windows and macOS. The app only adds ad, popup and redirect blocking, playback conveniences and update checks.

## Download

| Platform | File |
|---|---|
| Android phone | [`gurustreams-android.apk`](https://github.com/Antisocialdude/GuruStreamm/releases/latest/download/gurustreams-android.apk) |
| Windows (64-bit) | [`gurustreams-windows.exe`](https://github.com/Antisocialdude/GuruStreamm/releases/latest/download/gurustreams-windows.exe) |
| macOS (Apple Silicon) | [`gurustreams-macos-arm64.dmg`](https://github.com/Antisocialdude/GuruStreamm/releases/latest/download/gurustreams-macos-arm64.dmg) |

## Features

- **Ad-free playback:** network-level blocking of ad and tracker domains, and cancellation of external redirects, popunders, `intent://` and `market://` links. Embed players load normally.
- **No popups:** `window.open` is neutralised and new windows are cancelled.
- **Android playback:** the screen rotates to landscape and hides the system bars on `/watch` and during fullscreen video. Leaving playback restores normal rotation. Pressing Home during playback enters Picture-in-Picture. Back leaves fullscreen or goes back in the site's history instead of closing the app.
- **Updates:** the app checks GitHub Releases and asks before it opens a download.

## Building from source

### Android

```sh
./gradlew :app:assembleDebug
```

Release builds sign with the `KEYSTORE_FILE`, `KEYSTORE_PASSWORD`, `KEY_ALIAS` and `KEY_PASSWORD` environment variables. Without them, the committed fallback keystore in `signing/` is used so the APK still installs.

### Windows

Requires Visual Studio 2022 with C++ tools, CMake, and the extracted `Microsoft.Web.WebView2` NuGet package.

```powershell
cmake -S windows -B build -A x64 -DWEBVIEW2_DIR=C:\path\to\Microsoft.Web.WebView2.1.0.4370.26
cmake --build build --config Release
```

The executable is `build\Release\gurustreams-windows.exe`.

### macOS

```sh
APP_VERSION=1.0.0 VERSION_NUM=10000 ./macos/build.sh
```

This builds an arm64 `GuruStream.app` and `gurustreams-macos-arm64.dmg` in `macos/build/`.

## Licence

GuruStream is licensed under the GNU General Public License v3.0. See [LICENSE](LICENSE). Third-party notices are in [notices/THIRD_PARTY_NOTICES.txt](notices/THIRD_PARTY_NOTICES.txt).
