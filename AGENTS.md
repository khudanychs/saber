# AGENTS.md — Saber Fork

Personal Android fork of [`saber-notes/saber`](https://github.com/saber-notes/saber) tailored for daily note-taking on a Xiaomi tablet with Focus Pen.

## Target Environment (Static)
- **Device:** Xiaomi Pad 7 (`2410CRP4CG` / `uke_eea`, `arm64-v8a`), Android 17 (API 37) / HyperOS
- **Stylus:** **Xiaomi Focus Pen** (BT HID `vendor=0x0022, product=0x4d80`, `/dev/input/event18` `"Xiaomi Focus Pen Keyboard"`):
  - Lower button (near tip) → `KEYCODE_PAGE_DOWN` (`93`) → toggles **Eraser**
  - Upper/middle button → `KEYCODE_PAGE_UP` (`92`) → toggles **Lasso (`Select`)**
  - Third (Focus) button → `KEY_F19` (`193`), consumed system-wide by HyperOS `LaserPointerController` (never reaches app)
- **App identity:** `Saber Fork` — `applicationId = "com.adilhanney.saber.fork"`, `namespace = "com.adilhanney.saber"` (installed side-by-side next to official `com.adilhanney.saber`)
- **Toolchain:**
  - Bundled Flutter SDK in git submodule: `./submodules/flutter/bin/flutter` and `./submodules/flutter/bin/dart` (Flutter `3.50.2`, Dart `3.14.2` — **do not** expect global `flutter` in `PATH`)
  - JDK for Gradle: **`JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64`** (system default Java 25 can break Gradle)
  - Android SDK: `/home/sergio/Android/Sdk` (`compileSdk = 37`, `minSdk = 26`, NDK `28.2.13676358`, Gradle `9.5.0`)
- **Git remotes & branch:** `origin` = `git@github.com:khudanychs/saber.git` (active branch `fork/custom`), `upstream` = `git@github.com:saber-notes/saber.git` (`main` tracks upstream). **Never blind-merge/rebase upstream** after the Android-only debloat — cherry-pick targeted bugfixes/features instead.

## Non-Negotiable Invariants
- **Android-only (`arm64-v8a`), debloated scope:** Keep `ndk { abiFilters += "arm64-v8a" }`, keep `en` + `cs` locales only (via `slang`), and do **not** re-introduce `onyxsdk_pen`, `sentry_*`, `yaru`/`dynamic_yaru`, `window_manager`, or non-Android platform folders.
- **Side-by-side identity:** Keep `applicationId = "com.adilhanney.saber.fork"`, `android:label="Saber Fork"`, and `android:authorities="${applicationId}.SuperClipboardDataProvider"` in `AndroidManifest.xml` (hardcoding `com.adilhanney.saber.*` causes `INSTALL_FAILED_CONFLICTING_PROVIDER` next to official Saber).
- **100% `.sbn2` compatibility:** Never introduce breaking changes to Saber's `.sbn2` note format; notes must remain readable and syncable with official Saber and Nextcloud.
- **Native stylus interception:** Keep Xiaomi Focus Pen button handling in `MainActivity.dispatchKeyEvent(...)` (ahead of `FlutterView` focus handling so split-screen / app-switch focus bugs never break buttons).
- **No dark-mode image inversion by default:** Newly imported raster/SVG images must default to `invertible: false` (manual toggle in `CanvasImageDialog` remains available).
- **Native Android image pipeline:** Keep image downscaling/recompression on Android backed by `ImageDecoder` + `Bitmap.compress` (`com.adilhanney.saber/image_processing` MethodChannel) rather than pure-Dart `package:image` on the hot path.
- **Lasso & image ergonomics:** Lasso selecting handwritten strokes over an image must not grab the underlying image; `CanvasImage` resize handles must measure drag deltas in the fixed page `RenderStack` coordinate space (never `details.localPosition` of the moving handle).
- **Code style:** Saber uses Dart 3.14 shorthand syntax (`new()`, dot-shorthands `.zero` / `.android`, `var` for obvious property types) and `AdaptiveAlertDialog` expects `CupertinoDialogAction` items. Run `dart analyze` with **0 issues** on touched files before building.
- **NEVER run `adb uninstall`** against the user's tablet — it wipes local notes and prefs. Always update in-place via `adb install -r`.

## Build & Verification
```bash
# Static analysis (run on all modified Dart files)
./submodules/flutter/bin/dart analyze lib/ test/

# Unit tests (NDK clang in PATH is required by pdfium_dart native hook on Linux host)
PATH="$PATH:/home/sergio/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin" \
  ./submodules/flutter/bin/flutter test --exclude-tags=golden

# Release arm64 APK (~60s incremental, ~40 MB)
JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64 ./submodules/flutter/bin/flutter build apk --release --target-platform android-arm64

# Deploy in-place & launch on connected Xiaomi Pad 7
adb install -r build/app/outputs/flutter-apk/app-release.apk
adb shell am start -n com.adilhanney.saber.fork/com.adilhanney.saber.MainActivity
```

## Context Workflow (Mandatory)
1. **Before exploring the codebase**, read [`CONTEXT.md`](CONTEXT.md) first to locate files, invariants, and recent changes without wasting tokens on blind searches.
2. **After every significant change, feature, bugfix, or breaking change**, concisely update [`CONTEXT.md`](CONTEXT.md) (Snapshot, Hot File Map, and Change Log at top) so future sessions and post-`/compact` continuations stay accurate.
3. Keep this file (`AGENTS.md`) minimal and static; put evolving state, file pointers, and change history in [`CONTEXT.md`](CONTEXT.md).
