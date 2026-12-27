# CONTEXT.md — Living Project State

Read this before searching the repository. Update concisely after any significant change, feature, or bugfix.

## Snapshot
- **Branch:** `fork/custom` (pushed to `origin/fork/custom` at `git@github.com:khudanychs/saber.git`)
- **Upstream base:** `saber-notes/saber` `main` at `4f965d62` (Saber `1.38.0+138000`)
- **Head commits:** `ad4000cb` (side-by-side build config) → `d48d70ba` (all fork features & fixes)
- **Bundled SDK:** Flutter `3.50.2` / Dart `3.14.2` in `submodules/flutter`
- **APK:** `build/app/outputs/flutter-apk/app-release.apk` — **66.1 MB** (`android-arm64`, signed with `android/fallback-key.jks`)
- **On-device status:** Installed & verified side-by-side (`com.adilhanney.saber.fork` alongside official `com.adilhanney.saber`) on Xiaomi Pad 7 (`56f2ca03`, Android 17 / API 37). `dart analyze` passing with **0 issues** on all modified files.

## Hot File Map (Skip Blind Searching)
| Area | File(s) | Notes |
|---|---|---|
| Side-by-side Android identity | `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml` | `applicationId = "com.adilhanney.saber.fork"`, `android:label="Saber Fork"`, `android:authorities="${applicationId}.SuperClipboardDataProvider"`. `namespace` stays `com.adilhanney.saber`. |
| Native Android bridge (stylus + images) | `android/app/src/main/kotlin/com/adilhanney/saber/MainActivity.kt` | Two MethodChannels: (1) `com.adilhanney.saber/stylus_buttons` — intercepts `KEYCODE_PAGE_DOWN` (`"lower"`) and `KEYCODE_PAGE_UP` (`"upper"`) in `dispatchKeyEvent` when `editorActive && stylusButtonsEnabled && isXiaomiStylusDevice(device)`; (2) `com.adilhanney.saber/image_processing` — background `FixedThreadPool(2)` using Android `ImageDecoder` (API 28+, auto EXIF rotation, `ALLOCATOR_SOFTWARE`) / legacy `BitmapFactory` + `Bitmap.compress`. |
| Dart stylus bridge | `lib/data/stylus_button_service.dart` | Singleton bridging `com.adilhanney.saber/stylus_buttons`, handler stack for active `EditorState`, syncs `stows.xiaomiStylusButtons` + `editorActive` to Kotlin. |
| Dart native image bridge | `lib/data/native_image_processor.dart` | Wraps `com.adilhanney.saber/image_processing` with `Isolate.run` + `package:image` fallback for non-Android/tests; includes `detectFormatLabel(Uint8List)` (magic-byte PNG/JPEG/WebP/GIF detection). |
| Editor core (buttons, drop, lasso, images) | `lib/pages/editor/editor.dart` | Registers `StylusButtonService` (`_onXiaomiStylusLowerButton` toggles Eraser ↔ `_lastDrawingTool` preserving `_lastNonEraserTool = _lastDrawingTool`; `_onXiaomiStylusUpperButton` toggles Select ↔ `_lastDrawingTool`). Wraps canvas in `DropRegion` (`super_drag_and_drop`, direct image streams + HTML `<img>` / URI / `data:image` / HTTP fallback → `_pickPhotos`). Sets `invertible: false` on imported images. Handles lasso resize handle hit-test, diagonal-projection scaling (`0.2x..5.0x`), `HistoricScale` undo/redo, strict `bounds.contains(position)` drag check, and tap-outside dismiss. |
| Lasso model & bounds | `lib/data/tools/select.dart` | `SelectResult.contentBounds` (tight bounds of strokes/images + 12px padding), `scaleRect`, `scalePath`, zoom-compensated `resizeHandleRadius` / `resizeHandleHitRadius`. `onDragEnd` skips images whenever `strokes.isNotEmpty` so annotating over photos never grabs the photo. |
| Stroke scaling | `lib/components/canvas/_stroke.dart`, `_circle_stroke.dart`, `_rectangle_stroke.dart` | Added `scale(double factor, Offset pivot)` scaling points/geometry AND `options.size` (clamped `0.5..100.0`) proportionally. |
| Selection rendering | `lib/components/canvas/_canvas_painter.dart` | `_drawSelection` draws freehand dashed path while drawing lasso, then clean rounded dashed `contentBounds` box + zoom-compensated circular bottom-right resize handle with vector `↖↘` icon once selected. |
| Undo / Redo history | `lib/data/editor/editor_history.dart` | Added `HistoricScale(pageIndex, strokes, images, pivot, scale)` with `1 / scale` reverse. |
| Image loading & recompression | `lib/components/canvas/image/editor_image.dart`, `png_editor_image.dart` | `EditorImage.extension` is mutable; `PngEditorImage` respects `maxImageSize <= 0` (no resize), uses `NativeImageProcessor` (JPEG q=88 for `.jpg`/`.jpeg`, PNG otherwise), exposes `readBytes()` + `recompress(maxDimension, jpegQuality)` (proportionally rescales `srcRect`, updates `extension`, tracks `hasCustomCompression` & `lastAppliedJpegQuality`). |
| Image canvas & Quality dialog | `lib/components/canvas/canvas_image.dart`, `canvas_image_dialog.dart`, `inner_canvas.dart` | Fixed upstream `_CanvasImageResizeHandle` bug by measuring drag deltas in ancestor page `RenderStack` space (anchored to `panStartRect`), added `clipBehavior: Clip.none`, `onPanCancel`, and 56×56 hit targets. `inner_canvas.dart` sets `CanvasImage.readOnly` while an active lasso selection exists so underlying images don't steal handle drags. `CanvasImageDialog` adds `Quality` tile opening `_ImageQualityDialog` (magic-byte format display, remembered compression selection, background recompress). |
| Prefs & Settings UI | `lib/data/prefs.dart`, `lib/pages/home/settings.dart` | `stows.maxImageSize` default raised `1000 → 3000`, options expanded to `1000 / 2000 / 3000 / 4000 / Max (-1)`. Added `stows.xiaomiStylusButtons` (default `true`, Android-only switch under Input). |
| Dependencies | `pubspec.yaml`, `pubspec.lock` | Added `super_drag_and_drop: ^0.10.0-dev.2` (matches existing `super_clipboard` / `super_native_extensions` `0.10.0-dev.2`). |

## Deferred / Planned Future Work
- **Automatic coordinate axes / math helpers:** Planned next feature (can extend `ShapePen` / `$1 Unistroke Recognizer` in `lib/data/tools/shape_pen.dart` to recognize `L` / `+` axes with arrowheads and tick marks).
- **Private release keystore:** Currently signing with repo's `android/fallback-key.jks`. Before migrating primary notes from official Saber, optionally generate a private `.jks` + `android/key.properties` (outside git).
- **Git author cleanup (optional):** Global `~/.gitconfig` still has `user.name = sergioGyarab`; update to `khudanychs` if desired for future commits.

## Change Log (Append New Entries at Top)
- **2026-12-27 (docs):** Added `AGENTS.md` (static environment, invariants, build commands, context workflow) and `CONTEXT.md` (living architecture map & changelog).
- **2026-12-16 (`d48d70ba`):** Implemented core fork feature set & fixes, verified on Xiaomi Pad 7 (`app-release.apk`, 66.1 MB):
  - **Xiaomi Focus Pen side buttons:** Verified live via ADB (`getevent` + `logcat`), intercepted in `MainActivity.dispatchKeyEvent` (`PageDown` → Eraser toggle, `PageUp` → Lasso toggle) with Android settings toggle.
  - **Fast high-res image pipeline + Quality dialog:** Raised default `maxImageSize` to `3000` (options up to `Max`), replaced slow pure-Dart resize with native Android `ImageDecoder` + `Bitmap.compress` channel (JPEG 88% for JPEGs to save Nextcloud space), defaulted imported images to `invertible: false`, added per-image `Quality` dialog with magic-byte format detection and remembered selection.
  - **Split-screen Drag & Drop:** Added `super_drag_and_drop` `DropRegion` around canvas supporting direct image streams and Chrome HTML `<img>`/URL/`data:image` fallback.
  - **Lasso resize & CanvasImage handle fix:** Added clean selection bounding box with bottom-right `↖↘` uniform scale handle (diagonal projection, `0.2x..5.0x`, proportional stroke width, `HistoricScale` undo/redo), prevented lasso text selection over images from grabbing underlying images, fixed strict outside-box tap dismissal, and fixed upstream `CanvasImage` white resize handle `localPosition` bug.
- **2026-12-16 (`ad4000cb`):** Configured side-by-side Android build (`com.adilhanney.saber.fork`, label `Saber Fork`, `${applicationId}.SuperClipboardDataProvider`).
