<div align="center">

<br>

# CineJoy

**Movies and series, on every screen you own. (UNOFFICIAL)**

<br>

[![Latest release](https://img.shields.io/github/v/release/jewguard/cinejoy?style=for-the-badge&label=latest&color=e50914)](https://github.com/jewguard/cinejoy/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/jewguard/cinejoy/total?style=for-the-badge&color=1f1f1f)](https://github.com/jewguard/cinejoy/releases)
[![Website](https://img.shields.io/badge/cinejoy.pk-open-1f1f1f?style=for-the-badge)](https://cinejoy.pk)

<br>

</div>

## Download

CineJoy is open source. Grab a release below or build it yourself from this repo. After the first install, it checks GitHub Releases for updates on its own (on iOS it lets you know when a new one is out).

<table>
  <tr>
    <td align="center" width="20%"><b>Fire TV</b><br><sub>Fire Stick and Fire TV</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-firestick.apk">cinejoy-firestick.apk</a></td>
    <td align="center" width="20%"><b>Android</b><br><sub>Phone and tablet</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-android.apk">cinejoy-android.apk</a></td>
    <td align="center" width="20%"><b>iOS</b><br><sub>iPhone and iPad</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-ios.ipa">cinejoy-ios.ipa</a></td>
    <td align="center" width="20%"><b>macOS</b><br><sub>Apple Silicon</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-macos-arm64.dmg">cinejoy-macos-arm64.dmg</a></td>
    <td align="center" width="20%"><b>Windows</b><br><sub>64-bit</sub><br><br><a href="https://github.com/jewguard/cinejoy/releases/latest/download/cinejoy-windows.exe">cinejoy-windows.exe</a></td>
  </tr>
</table>

Checksums are on the [release page](https://github.com/jewguard/cinejoy/releases/latest).

## Install

<details>
<summary><b>Fire TV</b></summary>
<br>

1. Allow unknown apps for your downloader app.
2. Download the APK and install it.
3. Use the remote D-pad to browse. Back closes dialogs and leaves playback.

</details>

<details>
<summary><b>Android</b></summary>
<br>

1. Open the APK and allow installs when asked.
2. If an older CineJoy is installed, uninstall it first.

</details>

<details>
<summary><b>iPhone and iPad</b></summary>
<br>

1. The IPA is unsigned. Install it with AltStore or Sideloadly.
2. A free Apple ID signature lasts 7 days and needs refreshing.

</details>

<details>
<summary><b>Mac</b></summary>
<br>

1. Open the DMG and drag CineJoy to Applications.
2. On first launch, right-click the app and choose Open.

</details>

<details>
<summary><b>Windows</b></summary>
<br>

1. Run the exe.
2. If SmartScreen warns, choose More info, then Run anyway.

</details>

## Build it yourself

Clone the repo first:

```bash
git clone https://github.com/jewguard/cinejoy.git
cd cinejoy
```

<details>
<summary><b>Android and Fire TV</b></summary>
<br>

You need JDK 21 and the Android SDK.

```bash
./gradlew assembleAndroidRelease assembleFirestickRelease
```

Your APKs will be in `app/build/outputs/apk/android/release/` and `app/build/outputs/apk/firestick/release/`.

</details>

<details>
<summary><b>Mac (Apple Silicon)</b></summary>
<br>

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate --spec macos/project.yml --project macos
xcodebuild build -project macos/CineJoy.xcodeproj -scheme CineJoy -configuration Release -destination "platform=macOS,arch=arm64" -derivedDataPath macos/DerivedData ARCHS=arm64 EXCLUDED_ARCHS=x86_64
```

The built app is at `macos/DerivedData/Build/Products/Release/CineJoy.app`.

</details>

<details>
<summary><b>iPhone and iPad</b></summary>
<br>

You need Xcode and XcodeGen (`brew install xcodegen`).

```bash
xcodegen generate --spec ios/project.yml --project ios
open ios/CineJoy.xcodeproj
```

Pick your signing team and device in Xcode and hit Run. If you just want an unsigned build from the terminal:

```bash
xcodebuild build -project ios/CineJoy.xcodeproj -scheme CineJoy -sdk iphoneos -configuration Release -destination "generic/platform=iOS" -derivedDataPath ios/DerivedData CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
```

</details>

<details>
<summary><b>Windows</b></summary>
<br>

You need Visual Studio with the C++ desktop workload, CMake, and NuGet. Run these in PowerShell:

```powershell
nuget install Microsoft.Web.WebView2 -Version 1.0.4370.26 -OutputDirectory packages -NonInteractive
cmake -S windows -B win-build -A x64 "-DWEBVIEW2_DIR=$PWD\packages\Microsoft.Web.WebView2.1.0.4370.26"
cmake --build win-build --config Release --target cinejoy-windows
```

The built exe is at `win-build\Release\cinejoy-windows.exe`.

</details>

## Highlights

- Hardware-accelerated playback on every platform
- Picture-in-Picture and AirPlay on iOS
- Full D-pad navigation on Fire TV
- Controls hide automatically after 3 seconds
- Automatic retry on slow or unstable connections
- Automatic GitHub updater that checks for new releases

<div align="center">
<br>
<sub>Every build is published on <a href="https://github.com/jewguard/cinejoy/releases">GitHub Releases</a>.</sub>
</div>
