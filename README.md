<div align="center">

<br>

# CineJoy

**Movies and series, on every screen you own.**

<br>

[![Latest release](https://img.shields.io/github/v/release/jewguard/cinejoy?style=for-the-badge&label=latest&color=e50914)](https://github.com/jewguard/cinejoy/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/jewguard/cinejoy/total?style=for-the-badge&color=1f1f1f)](https://github.com/jewguard/cinejoy/releases)
[![Stars](https://img.shields.io/github/stars/jewguard/cinejoy?style=for-the-badge)](https://github.com/jewguard/cinejoy/stargazers)
[![Support](https://img.shields.io/badge/support-website-e50914?style=for-the-badge)](https://beta.jewguard.dev/tickets)
[![License: GPL v3](https://img.shields.io/badge/license-GPLv3-1f1f1f?style=for-the-badge)](LICENSE)

<br>

</div>

## Download

Download the latest release for your device below, or build it yourself from source. After install, the app checks GitHub Releases automatically for updates (you can toggle Auto Update in Settings; iOS notifies you when a new release is out).

<table>
  <tr>
    <td align="center" width="20%"><b>Fire TV</b><br><sub>Fire Stick &amp; Fire TV</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-firestick.apk">cinejoy-firestick.apk</a></td>
    <td align="center" width="20%"><b>Android</b><br><sub>Phone &amp; tablet</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-android.apk">cinejoy-android.apk</a></td>
    <td align="center" width="20%"><b>iOS</b><br><sub>iPhone &amp; iPad</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-ios.ipa">cinejoy-ios.ipa</a></td>
    <td align="center" width="20%"><b>macOS</b><br><sub>Apple Silicon</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-macos-arm64.dmg">cinejoy-macos-arm64.dmg</a></td>
    <td align="center" width="20%"><b>Windows</b><br><sub>64-bit</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-windows.exe">cinejoy-windows.exe</a></td>
  </tr>
</table>

SHA-256 checksums for every binary are published on the [latest release page](https://github.com/jewguard/cinejoy/releases/latest).

## Installation

<details>
<summary><b>Fire TV</b></summary>
<br>

1. Enable installing unknown apps for your downloader app in Fire OS settings.
2. Download and install `cinejoy-firestick.apk`.
3. Browse with the remote D-pad. Press Back to close menus or exit playback.
4. On Fire OS 7, versions up to 1.0.128 can't update themselves. Install the newest file by hand once, after that updates work again.

</details>

<details>
<summary><b>Android</b></summary>
<br>

1. Open `cinejoy-android.apk` and allow app installs when prompted.
2. If you have an older build signed differently, uninstall it before installing the update.
3. On Android 9 and 10, versions up to 1.0.128 can't update themselves. Install the newest file by hand once, after that updates work again.

</details>

<details>
<summary><b>iPhone and iPad</b></summary>
<br>

`cinejoy-ios.ipa` is unsigned and needs iOS 16.4 or later. The easiest way to install it and get updates is the CineJoy source for AltStore or Feather:

```
https://github.com/jewguard/cinejoy/releases/latest/download/altstore.json
```

Every GitHub release has its own `altstore.json`, made from the IPA in that release with its exact version, size and SHA-256. The URL above always points to the newest release, so AltStore and Feather see each update.

**AltStore Classic**

1. Install AltStore Classic with AltServer on your computer from [altstore.io](https://altstore.io).
2. In AltStore, open the **Sources** tab and tap **+**.
3. Paste the source URL above and tap **Add**.
4. Open **CineJoy** from the source and tap **Free** to install it.
5. New versions show in the **My Apps** tab. Tap **Update** to install them.
6. With a free Apple ID, refresh CineJoy in **My Apps** at least every 7 days.

AltStore PAL in the EU only installs notarized apps, so it can't install CineJoy.

**Feather**

1. In Feather, import your signing certificate in **Settings** > **Certificates**.
2. Open the **Sources** tab, tap **+** or **Add Source**, paste the source URL above into **Enter Source URL** and tap **Save**.
3. Open **CineJoy** in the source and tap **Get**. It downloads to your **Library**.
4. In **Library**, tap CineJoy, tap **Sign**, then **Start Signing**, then **Install**.
5. When a new version is out, Feather shows **Update Available**. Tap it, then sign and install again.

**Other ways**

You can also download `cinejoy-ios.ipa` from the latest release and sideload it with SideStore or Sideloadly. Free Apple ID signatures expire every 7 days and need refreshing.

</details>

<details>
<summary><b>macOS</b></summary>
<br>

1. Open `cinejoy-macos-arm64.dmg` and drag **CineJoy** into **Applications**.
2. Try opening **CineJoy** once. If macOS blocks it because the app is not notarized, click **Done** or **OK**.
3. Open **System Settings > Privacy & Security**, scroll down to the **Security** section, and click **Open Anyway** next to CineJoy.
4. Confirm with your Mac password or Touch ID, then click **Open**.

</details>

<details>
<summary><b>Windows</b></summary>
<br>

1. Run `cinejoy-windows.exe`.
2. If Windows SmartScreen prompts, click **More info** and then **Run anyway**.

</details>

## Building from Source

Clone the repository:

```bash
git clone https://github.com/jewguard/cinejoy.git
cd cinejoy
```

<details>
<summary><b>Android and Fire TV</b></summary>
<br>

Requires JDK 21 and the Android SDK.

```bash
./gradlew assembleAndroidRelease assembleFirestickRelease
```

APKs are output to `app/build/outputs/apk/android/release/` and `app/build/outputs/apk/firestick/release/`.

</details>

<details>
<summary><b>macOS (Apple Silicon)</b></summary>
<br>

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate --spec macos/project.yml --project macos
xcodebuild build -project macos/CineJoy.xcodeproj -scheme CineJoy -configuration Release -destination "platform=macOS,arch=arm64" -derivedDataPath macos/DerivedData ARCHS=arm64 EXCLUDED_ARCHS=x86_64
```

The built app bundle is output to `macos/DerivedData/Build/Products/Release/CineJoy.app`.

</details>

<details>
<summary><b>iPhone and iPad</b></summary>
<br>

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate --spec ios/project.yml --project ios
open ios/CineJoy.xcodeproj
```

Select your signing team and target device in Xcode, then build and run. For an unsigned release build from the command line:

```bash
xcodebuild build -project ios/CineJoy.xcodeproj -scheme CineJoy -sdk iphoneos -configuration Release -destination "generic/platform=iOS" -derivedDataPath ios/DerivedData CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
```

</details>

<details>
<summary><b>Windows</b></summary>
<br>

Requires Visual Studio (Desktop development with C++), CMake, and NuGet. From PowerShell:

```powershell
nuget install Microsoft.Web.WebView2 -Version 1.0.4370.26 -OutputDirectory packages -NonInteractive
cmake -S windows -B win-build -A x64 "-DWEBVIEW2_DIR=$PWD\packages\Microsoft.Web.WebView2.1.0.4370.26"
cmake --build win-build --config Release --target cinejoy-windows
```

The compiled binary is output to `win-build\Release\cinejoy-windows.exe`.

</details>

## Features

- Hardware-accelerated video playback across all platforms
- Picture-in-Picture on Android, iOS, macOS and Windows, and AirPlay on iOS
- Full remote D-pad navigation on Fire TV
- Auto-hiding playback controls after 3 seconds of inactivity
- Automatic reconnection on dropped or unstable networks
- Built-in GitHub Releases updater with automatic fallback to the official `git.jewguard.dev` backup mirror and an Auto Update toggle in Settings (download CineJoy only from GitHub Releases or the official `git.jewguard.dev` backup mirror)

## Community

This is an unofficial open-source project. Updates are on [GitHub Releases](https://github.com/jewguard/cinejoy/releases). Support is on the [Website](https://beta.jewguard.dev/tickets), not in chat. Open a ticket for install help, updates, and troubleshooting.

## License

© 2026 CineJoy

Released under the [GNU General Public License v3.0](LICENSE), with no warranty.

Here CineJoy means this project, `jewguard/cinejoy`, and the notice covers the app code. It does not cover the `cinejoy.pk` website, its logos or its content. The libraries in the apps keep their own notices, listed in [THIRD_PARTY_NOTICES.txt](notices/THIRD_PARTY_NOTICES.txt).

## Disclaimer

This is an unofficial, independent open-source project and is not affiliated with, endorsed by, or connected to CineJoy (`cinejoy.pk`).

This client is a native WebView wrapper around a public website. It does not host, store, index, or distribute any media files or copyrighted content. As stated on CineJoy itself: *"Cinejoy does not host, store, or distribute any media files. All content is sourced from third-party providers."*

All trademarks, product names, and logos belong to their respective owners. Any copyright or DMCA inquiries should be directed to the third-party providers hosting the underlying content.

Users are responsible for complying with the laws in their country and the terms of any website they access through this app.

<div align="center">
<br>
<sub>All releases and checksums are published on <a href="https://github.com/jewguard/cinejoy/releases">GitHub Releases</a>.</sub>
</div>
