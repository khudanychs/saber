import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:collapsible/collapsible.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as flutter_quill;
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:keybinder/keybinder.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/save_indicator.dart';
import 'package:saber/components/editor/read_only_banner.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/components/theming/adaptive_icon.dart';
import 'package:saber/components/theming/dynamic_material_app.dart';
import 'package:saber/components/theming/saber_theme.dart';
import 'package:saber/components/toolbar/color_bar.dart';
import 'package:saber/components/toolbar/editor_bottom_sheet.dart';
import 'package:saber/components/toolbar/editor_page_manager.dart';
import 'package:saber/components/toolbar/math_axes_dialog.dart';
import 'package:saber/components/toolbar/move_to_folder_dialog.dart';
import 'package:saber/components/toolbar/toolbar.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/editor/editor_history.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/change_notifier_extensions.dart';
import 'package:saber/data/extensions/color_extensions.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/nextcloud/saber_syncer.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/data/stylus_button_service.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/coordinate_axes.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/laser_pointer.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/pencil.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/data/tools/shape_pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/whiteboard.dart';
import 'package:sbn/change.dart';
import 'package:super_clipboard/super_clipboard.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

class const _PhotoInfo(final Uint8List bytes, final String extension);

class Editor extends StatefulWidget {
  new({super.key, String? path, this.customTitle, this.pdfPath})
    : initialPath = path != null
          ? Future.value(path)
          : FileManager.newFilePath('/'),
      needsNaming = path == null;

  final Future<String> initialPath;
  final bool needsNaming;

  final String? customTitle;
  final String? pdfPath;

  /// The file extension used by the app.
  /// Files with this extension are
  /// encoded in BSON format.
  static const extension = '.sbn2';

  /// The old file extension used by the app.
  /// Files with this extension are
  /// encoded in JSON format.
  static const extensionOldJson = '.sbn';

  static const double gapBetweenPages = 16;

  /// Returns true if [path] belongs to a hidden file
  /// used by other functions of the app
  static bool isReservedPath(String path) {
    return _reservedFilePaths.any((regex) => regex.hasMatch(path));
  }

  static final _reservedFilePaths = <RegExp>[
    RegExp(RegExp.escape(Whiteboard.filePath)),
  ];

  /// Whether the platform can rasterize a pdf
  static var canRasterPdf = true;

  @override
  State<Editor> createState() => EditorState();
}

class EditorState extends State<Editor> {
  final log = Logger('EditorState');

  late var coreInfo = EditorCoreInfo.placeholder;

  final _canvasGestureDetectorKey = GlobalKey<CanvasGestureDetectorState>();
  final _transformationController = TransformationController();
  double get scrollY {
    final transformation = _transformationController.value;
    final scale = transformation.approxScale;
    final translation = transformation.getTranslation();
    final gestureDetector = _canvasGestureDetectorKey.currentState;

    if (gestureDetector == null) {
      log.warning('scrollY: Could not find CanvasGestureDetectorState');
      return translation.y / scale;
    } else {
      final middle = gestureDetector.containerBounds.maxHeight / 2;
      return (translation.y - middle) / scale + middle;
    }
  }

  var history = EditorHistory();

  late bool needsNaming = widget.needsNaming && stows.editorPromptRename.value;

  late Tool _currentTool = () {
    switch (stows.lastTool.value) {
      case .fountainPen:
        if (Pen.currentPen.toolId != stows.lastTool.value) {
          Pen.currentPen = Pen.fountainPen();
        }
        return Pen.currentPen;
      case .ballpointPen:
        if (Pen.currentPen.toolId != stows.lastTool.value) {
          Pen.currentPen = Pen.ballpointPen();
        }
        return Pen.currentPen;
      case .shapePen:
        if (Pen.currentPen.toolId != stows.lastTool.value) {
          Pen.currentPen = ShapePen();
        }
        return Pen.currentPen;
      case .highlighter:
        return Highlighter.currentHighlighter;
      case .pencil:
        return Pencil.currentPencil;
      case .eraser:
        return Eraser();
      case .select:
        return Select.currentSelect;
      case .textEditing:
        return Tool.textEditing;
      case .laserPointer:
        return LaserPointer.currentLaserPointer;
    }
  }();
  Tool get currentTool => _currentTool;
  set currentTool(Tool tool) {
    _currentTool = tool;
    if (tool is! Eraser) _lastNonEraserTool = tool;
    if (tool is! Eraser && tool is! Select) _lastDrawingTool = tool;
    stows.lastTool.value = tool.toolId;
  }

  ValueNotifier<SavingState> savingState = ValueNotifier(SavingState.saved);
  Timer? _delayedSaveTimer;
  Timer? _watchServerTimer;

  // used to prevent accidentally drawing when pinch zooming
  var lastSeenPointerCount = 0;
  Timer? _lastSeenPointerCountTimer;

  ValueNotifier<QuillStruct?> quillFocus = ValueNotifier(null);

  /// The last non-Eraser [currentTool] value.
  late Tool _lastNonEraserTool = Pen.currentPen;

  /// The last drawing tool (neither Eraser nor Select) for stylus button toggles.
  late Tool _lastDrawingTool =
      (_currentTool is! Eraser && _currentTool is! Select)
      ? _currentTool
      : Pen.currentPen;

  Object? _stylusButtonToken;
  var _isDraggingOver = false;

  var _isResizingSelection = false;
  Offset _resizePivot = .zero;
  var _resizeStartDir = const Offset(1, 0);
  var _resizeStartDist = 1.0;
  var _resizeAccumulatedScale = 1.0;

  /// If the stylus button is pressed, or was pressed, during the current draw gesture.
  ///
  /// For now, this also includes when an [PointerDeviceKind.inverseStylus] is
  /// used since the stylus rear-end and stylus button currently act the same.
  /// If we add customized button bindings, we may have to separate this again.
  var stylusButtonWasPressed = false;

  @override
  void initState() {
    DynamicMaterialApp.addFullscreenListener(_setState);

    _initAsync();
    _assignKeybindings();
    _stylusButtonToken = StylusButtonService.instance.registerEditor(
      onLowerButton: _onXiaomiStylusLowerButton,
      onUpperButton: _onXiaomiStylusUpperButton,
    );

    super.initState();
  }

  void _initAsync() async {
    final filePath = await widget.initialPath;
    filenameTextEditingController.text = p.basename(filePath);

    if (needsNaming) {
      filenameTextEditingController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: filenameTextEditingController.text.length,
      );
    }

    await _loadCoreInfo(filePath);

    if (widget.pdfPath != null) {
      await importPdfFromFilePath(widget.pdfPath!);
    }
  }

  Future _loadCoreInfo(String filePath) async {
    coreInfo = await EditorCoreInfo.loadFromFilePath(filePath);
    if (coreInfo.readOnly) {
      log.info('Loaded file as read-only: ${coreInfo.readOnlyReason}');
    }

    for (int pageIndex = 0; pageIndex < coreInfo.pages.length; pageIndex++) {
      listenToQuillChanges(coreInfo.pages[pageIndex].quill, pageIndex);
    }

    if (coreInfo.isEmpty) {
      createPage(-1);
    } else {
      for (final page in coreInfo.pages) {
        page.backgroundImage?.onMoveImage = onMoveImage;
        page.backgroundImage?.onDeleteImage = onDeleteImage;
        page.backgroundImage?.onMiscChange = autosaveAfterDelay;
        for (final image in page.images) {
          image.onMoveImage = onMoveImage;
          image.onDeleteImage = onDeleteImage;
          image.onMiscChange = autosaveAfterDelay;
        }
      }
    }

    if (currentTool == Tool.textEditing) {
      int pageIndex;
      if (coreInfo.initialPageIndex != null) {
        pageIndex = coreInfo.initialPageIndex!;
      } else {
        pageIndex = 0;
      }
      assert(pageIndex < coreInfo.pages.length);

      quillFocus.value = coreInfo.pages[pageIndex].quill
        ..focusNode.requestFocus();
    }

    if (coreInfo.filePath == Whiteboard.filePath &&
        stows.autoClearWhiteboardOnExit.value &&
        Whiteboard.needsToAutoClearWhiteboard) {
      // clear whiteboard (and add to history)
      clearAllPages();

      // save cleared whiteboard
      await saveToFile();
      Whiteboard.needsToAutoClearWhiteboard = false;
    } else {
      setState(() {});
    }
  }

  void _setState() => setState(() {});

  Keybinding? _ctrlZ, _ctrlY, _ctrlShiftZ;
  void _assignKeybindings() {
    _ctrlZ = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyZ),
    ], inclusive: true);
    _ctrlY = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyY),
    ], inclusive: true);
    _ctrlShiftZ = Keybinding([
      KeyCode.ctrl,
      KeyCode.shift,
      KeyCode.from(LogicalKeyboardKey.keyZ),
    ], inclusive: true);
    Keybinder.bind(_ctrlZ!, undo);
    Keybinder.bind(_ctrlY!, redo);
    Keybinder.bind(_ctrlShiftZ!, redo);
  }

  void _removeKeybindings() {
    if (_ctrlZ != null) Keybinder.remove(_ctrlZ!);
    if (_ctrlY != null) Keybinder.remove(_ctrlY!);
    if (_ctrlShiftZ != null) Keybinder.remove(_ctrlShiftZ!);
  }

  /// Creates pages until the given page index exists,
  /// plus an extra blank page
  void createPage(int pageIndex) {
    while (pageIndex >= coreInfo.pages.length - 1) {
      final page = EditorPage();
      coreInfo.pages.add(page);
      listenToQuillChanges(page.quill, coreInfo.pages.length - 1);
    }
  }

  void removeExcessPages() {
    bool removedAPage = false;

    // remove excess pages if all pages >= this one are empty
    for (int i = coreInfo.pages.length - 1; i >= 1; --i) {
      final thisPage = coreInfo.pages[i];
      final prevPage = coreInfo.pages[i - 1];
      if (thisPage.isEmpty && prevPage.isEmpty) {
        final page = coreInfo.pages.removeAt(i);
        page.dispose();
        removedAPage = true;
      } else {
        break;
      }
    }

    if (removedAPage) {
      // scroll to the last page (only if we're below the last page)

      final scrollY = this.scrollY;
      late final topOfLastPage = -CanvasGestureDetector.getTopOfPage(
        pageIndex: coreInfo.pages.length - 1,
        pages: coreInfo.pages,
        screenWidth: MediaQuery.sizeOf(context).width,
      );
      final bottomOfLastPage = -CanvasGestureDetector.getTopOfPage(
        pageIndex: coreInfo.pages.length,
        pages: coreInfo.pages,
        screenWidth: MediaQuery.sizeOf(context).width,
      );

      if (scrollY < bottomOfLastPage) {
        _transformationController.value = Matrix4.translationValues(
          0,
          // Slight upwards offset so that the page is not flush with the top of the screen
          topOfLastPage + 50,
          0,
        );
      }
    }
  }

  void undo([Historic? historic]) {
    if (historic == null) {
      if (!history.canUndo) return;

      // if we disabled redo, re-enable it
      if (!history.canRedo) {
        // no redo is possible, so clear the redo stack
        history.clearRedo();
        // don't disable redoing anymore
        history.canRedo = true;
      }

      historic = history.undo();
    }

    switch (historic) {
      case (final HistoricAdd historic):
        for (final stroke in historic.strokes) {
          coreInfo.pages[stroke.pageIndex].strokes.remove(stroke);
        }
        for (final image in historic.images) {
          coreInfo.pages[image.pageIndex].images.remove(image);
        }
        removeExcessPages();

      case (final HistoricDelete historic):
        for (final stroke in historic.strokes) {
          createPage(stroke.pageIndex);
          coreInfo.pages[stroke.pageIndex].insertStroke(stroke);
        }
        for (final image in historic.images) {
          createPage(image.pageIndex);
          coreInfo.pages[image.pageIndex].images.add(image);
          image.newImage = true;
        }

      case (final HistoricPageDelete historic):
        // make sure we already have a (blank/otherwise) page at this index
        createPage(historic.pageIndex - 1);

        // insert the page at the correct index
        coreInfo.pages.insert(historic.pageIndex, historic.page);

        // fix the page indices of all following pages
        for (int i = historic.pageIndex + 1; i < coreInfo.pages.length; ++i) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricMultiplePageDelete historic):
        // make sure we already have a (blank/otherwise) page at this index
        createPage(historic.pageIndex - 1);

        // insert the pages at the correct index
        coreInfo.pages.insertAll(historic.pageIndex, historic.pages);

        // fix the page indices of all following pages
        for (
          var i = historic.pageIndex + historic.pages.length;
          i < coreInfo.pages.length;
          ++i
        ) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricPageInsert historic):
        // remove the page at the given index
        coreInfo.pages.removeAt(historic.pageIndex);

        // fix the page indices of all following pages
        for (int i = historic.pageIndex; i < coreInfo.pages.length; ++i) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricMultiplePageInsert historic):
        // remove the page at the given index
        coreInfo.pages.removeRange(
          historic.pageIndex,
          historic.pageIndex + historic.pages.length,
        );

        // fix the page indices of all following pages
        for (var i = historic.pageIndex; i < coreInfo.pages.length; ++i) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricMove historic):
        for (final stroke in historic.strokes) {
          stroke.shift(Offset(-historic.offset.left, -historic.offset.top));
          if (historic.pageIndex != historic.prevPageIndex) {
            moveStrokeToPage(
              stroke,
              historic.pageIndex,
              historic.prevPageIndex,
            );
          }
        }
        final select = Select.currentSelect;
        if (select.doneSelecting) {
          select.selectResult.path = select.selectResult.path.shift(
            Offset(-historic.offset.left, -historic.offset.top),
          );
          if (historic.pageIndex != historic.prevPageIndex) {
            select.selectResult.pageIndexStart = historic.prevPageIndex;
            select.selectResult.pageIndex = historic.prevPageIndex;
          }
        }
        for (final image in historic.images) {
          image.dstRect = .fromLTRB(
            image.dstRect.left - historic.offset.left,
            image.dstRect.top - historic.offset.top,
            image.dstRect.right - historic.offset.right,
            image.dstRect.bottom - historic.offset.bottom,
          );
          if (historic.pageIndex != historic.prevPageIndex) {
            moveImageToPage(image, historic.pageIndex, historic.prevPageIndex);
          }
        }

      case (final HistoricScale historic):
        final invScale = 1 / historic.scale;
        for (final stroke in historic.strokes) {
          stroke.scale(invScale, historic.pivot);
        }
        for (final image in historic.images) {
          image.dstRect = SelectResult.scaleRect(
            image.dstRect,
            invScale,
            historic.pivot,
          );
        }
        final select = Select.currentSelect;
        if (select.doneSelecting) {
          select.selectResult.path = SelectResult.scalePath(
            select.selectResult.path,
            invScale,
            historic.pivot,
          );
        }
        if (historic.pageIndex >= 0 &&
            historic.pageIndex < coreInfo.pages.length) {
          coreInfo.pages[historic.pageIndex].redrawStrokes();
        }

      case (final HistoricQuillChange historic):
        final quill = coreInfo.pages[historic.pageIndex].quill;
        quill.controller.undo();

      case (final HistoricQuillReverseChange historic):
        final quill = coreInfo.pages[historic.pageIndex].quill;
        quill.controller.redo();

      case (final HistoricColorChange historic):
        for (final entry in historic.colorChanges.entries) {
          entry.key.color = entry.value.previous;
        }

      case (final HistoricBackgroundPatternChange historic):
        coreInfo.backgroundPattern = historic.change.previous;
    }

    if (historic is! HistoricMove && historic is! HistoricScale) {
      Select.currentSelect.unselect();
    }

    if (mounted) setState(() {});

    autosaveAfterDelay();
  }

  void redo() {
    if (!history.canRedo) return;
    final historic = history.redo();
    undo(historic.reverse());
  }

  int? onWhichPageIsFocalPoint(Offset focalPoint) {
    for (int i = 0; i < coreInfo.pages.length; ++i) {
      if (coreInfo.pages[i].renderBox == null) continue;
      final pageBounds = Offset.zero & coreInfo.pages[i].size;
      if (pageBounds.contains(
        coreInfo.pages[i].renderBox!.globalToLocal(focalPoint),
      ))
        return i;
    }
    return null;
  }

  /// The position of the previous draw gesture event.
  /// Used to move a selection.
  Offset previousPosition = .zero;

  /// The total offset of the current move gesture.
  /// Used to record a move in the history.
  Offset moveOffset = .zero;

  var isHovering = true;
  int? dragPageIndex;
  PointerDeviceKind? currentPointerKind;
  double? currentPressure;
  bool isDrawGesture(ScaleStartDetails details) {
    if (coreInfo.readOnly) return false;

    CanvasImage.activeListener
        .notifyListenersPlease(); // un-select active image

    _lastSeenPointerCountTimer?.cancel();
    if (lastSeenPointerCount >= 2) {
      // was a zoom gesture, ignore
      lastSeenPointerCount = lastSeenPointerCount;
      return false;
    } else if (details.pointerCount >= 2) {
      // is a zoom gesture, remove accidental stroke
      if (lastSeenPointerCount == 1 &&
          stows.editorFingerDrawing.value &&
          (currentTool is Pen || currentTool is Eraser)) {
        final item = history.removeAccidentalStroke();
        if (item != null) undo(item);
      }
      lastSeenPointerCount = details.pointerCount;
      return false;
    } else {
      // is a stroke
      lastSeenPointerCount = details.pointerCount;
    }

    if (currentTool == Tool.textEditing) return false;

    if (!stows.editorFingerDrawing.value &&
        currentPointerKind != .stylus &&
        currentPointerKind != .invertedStylus &&
        currentPressure == null) {
      log.fine('Non-stylus found, rejected stroke');
      return false;
    }

    // If a lasso selection is active, allow grabbing its resize handle or body
    // even when parts of the selection extend outside the page bounds.
    if (currentTool is Select) {
      final select = currentTool as Select;
      final selPageIndex = select.selectResult.pageIndex;
      if (select.doneSelecting &&
          selPageIndex >= 0 &&
          selPageIndex < coreInfo.pages.length) {
        final selPage = coreInfo.pages[selPageIndex];
        final bounds = select.selectResult.contentBounds;
        if (bounds != null && selPage.renderBox != null) {
          final localPos = selPage.renderBox!.globalToLocal(details.focalPoint);
          final canvasScale = _transformationController.value.approxScale;
          final hitRadius = SelectResult.resizeHandleHitRadius(canvasScale);
          if ((localPos - bounds.bottomRight).distance <= hitRadius ||
              bounds.contains(localPos)) {
            dragPageIndex = selPageIndex;
            return true;
          }
        }
      }
    }

    dragPageIndex = onWhichPageIsFocalPoint(details.focalPoint);
    return dragPageIndex != null;
  }

  static const changePageThreshold = 50.0;

  void onDrawStart(ScaleStartDetails details) {
    final page = coreInfo.pages[dragPageIndex!];
    final position = page.renderBox!.globalToLocal(details.focalPoint);
    history.canRedo = false;

    if (currentTool is Pen) {
      (currentTool as Pen).onDragStart(
        position,
        page,
        dragPageIndex!,
        currentPressure,
      );
    } else if (currentTool is Eraser) {
      for (final stroke in (currentTool as Eraser).checkForOverlappingStrokes(
        position,
        page.strokes,
      )) {
        page.strokes.remove(stroke);
      }
      removeExcessPages();
    } else if (currentTool is Select) {
      final select = currentTool as Select;
      _isResizingSelection = false;
      final bounds =
          (select.doneSelecting &&
              select.selectResult.pageIndex == dragPageIndex!)
          ? select.selectResult.contentBounds
          : null;
      final canvasScale = _transformationController.value.approxScale;
      final hitRadius = SelectResult.resizeHandleHitRadius(canvasScale);

      if (bounds != null &&
          (position - bounds.bottomRight).distance <= hitRadius) {
        _isResizingSelection = true;
        _resizePivot = bounds.topLeft;
        final startVec = position - _resizePivot;
        final dist = startVec.distance;
        _resizeStartDist = dist < 24.0 ? 24.0 : dist;
        _resizeStartDir = dist > 0
            ? startVec / dist
            : const Offset(0.70710678, 0.70710678);
        _resizeAccumulatedScale = 1.0;
      } else if (select.doneSelecting &&
          select.selectResult.pageIndex == dragPageIndex! &&
          bounds != null &&
          bounds.contains(position)) {
        // drag selection in onDrawUpdate (strictly inside the visible bounds box)
      } else {
        select.onDragStart(position, dragPageIndex!);
        history.canRedo = true; // selection doesn't affect history
      }
    } else if (currentTool is LaserPointer) {
      (currentTool as LaserPointer).onDragStart(position, page, dragPageIndex!);
    }

    previousPosition = position;
    moveOffset = .zero;

    if (currentTool is! Select) {
      Select.currentSelect.unselect();
    }

    // setState to let canvas know about currentStroke
    setState(() {});
  }

  void onDrawUpdate(ScaleUpdateDetails details) {
    if (dragPageIndex == null) {
      return;
    }
    final page = coreInfo.pages[dragPageIndex!];
    Offset position = page.renderBox!.globalToLocal(details.focalPoint);
    Offset offset = position - previousPosition;

    if (currentTool is Pen) {
      (currentTool as Pen).onDragUpdate(position, currentPressure);
      page.redrawStrokes();
    } else if (currentTool is Eraser) {
      for (final stroke in (currentTool as Eraser).checkForOverlappingStrokes(
        position,
        page.strokes,
      )) {
        page.strokes.remove(stroke);
      }
      page.redrawStrokes();
      removeExcessPages();
    } else if (currentTool is Select) {
      final select = currentTool as Select;
      if (select.doneSelecting && _isResizingSelection) {
        final curVec = position - _resizePivot;
        final projected =
            curVec.dx * _resizeStartDir.dx + curVec.dy * _resizeStartDir.dy;
        final targetScale = (projected / _resizeStartDist).clamp(0.2, 5.0);
        final deltaScale = targetScale / _resizeAccumulatedScale;
        if ((deltaScale - 1.0).abs() > 1e-4) {
          for (final stroke in select.selectResult.strokes) {
            stroke.scale(deltaScale, _resizePivot);
          }
          for (final image in select.selectResult.images) {
            image.dstRect = SelectResult.scaleRect(
              image.dstRect,
              deltaScale,
              _resizePivot,
            );
          }
          select.selectResult.path = SelectResult.scalePath(
            select.selectResult.path,
            deltaScale,
            _resizePivot,
          );
          _resizeAccumulatedScale = targetScale;
        }
      } else if (select.doneSelecting) {
        // Between -1 and 1
        int pageOffset = 0;
        if (position.dy > page.size.height + changePageThreshold) {
          // Selection is dragged past the bottom of the original page
          if (coreInfo.pages.length > select.selectResult.pageIndex + 1) {
            offset = Offset(
              offset.dx,
              offset.dy - (page.size.height + changePageThreshold),
            );
            pageOffset = 1;
          }
        } else if (position.dy < -changePageThreshold) {
          // Selection is dragged past the top of the original page
          if (select.selectResult.pageIndex > 0) {
            offset = Offset(
              offset.dx,
              offset.dy + (page.size.height + changePageThreshold),
            );
            pageOffset = -1;
          }
        }
        for (final stroke in select.selectResult.strokes) {
          stroke.shift(offset);
        }
        for (final image in select.selectResult.images) {
          image.dstRect = image.dstRect.shift(offset);
        }
        select.selectResult.path = select.selectResult.path.shift(offset);

        if (pageOffset != 0) {
          offset = position - previousPosition;
          selectionOffsetPage(select, pageOffset);
          dragPageIndex = onWhichPageIsFocalPoint(details.focalPoint);

          if (dragPageIndex == null) {
            return;
          }
          final pageNew = coreInfo.pages[dragPageIndex!];
          // Recalculate position according new drag page
          position = pageNew.renderBox!.globalToLocal(details.focalPoint);
          // Recalculate the offset as if the selection were always moving to one page. Important for undo/redo
          offset = Offset(
            offset.dx,
            offset.dy - pageOffset * (page.size.height + changePageThreshold),
          );
          pageNew.redrawStrokes();
        }
      } else {
        select.onDragUpdate(position);
      }
      page.redrawStrokes();
    } else if (currentTool is LaserPointer) {
      (currentTool as LaserPointer).onDragUpdate(position);
      page.redrawStrokes();
    }
    previousPosition = position;
    moveOffset += offset;
  }

  bool moveStrokeToPage(Stroke stroke, int pageIndexOrig, int pageIndexDest) {
    if (pageIndexOrig == pageIndexDest ||
        pageIndexOrig == -1 ||
        pageIndexDest == -1) {
      return false;
    }
    if (pageIndexOrig < 0 || pageIndexOrig > coreInfo.pages.length - 1) {
      return false;
    }
    if (pageIndexDest < 0 || pageIndexDest > coreInfo.pages.length - 1) {
      return false;
    }
    final pageOrig = coreInfo.pages[pageIndexOrig];
    final pageDest = coreInfo.pages[pageIndexDest];

    pageOrig.strokes.remove(stroke);
    stroke.pageIndex = pageIndexDest;
    stroke.page = pageDest;
    pageDest.insertStroke(stroke);
    return true;
  }

  bool moveImageToPage(
    EditorImage image,
    int pageIndexOrig,
    int pageIndexDest,
  ) {
    if (pageIndexOrig == pageIndexDest ||
        pageIndexOrig == -1 ||
        pageIndexDest == -1) {
      return false;
    }
    if (pageIndexOrig < 0 || pageIndexOrig > coreInfo.pages.length - 1) {
      return false;
    }
    if (pageIndexDest < 0 || pageIndexDest > coreInfo.pages.length - 1) {
      return false;
    }
    final pageOrig = coreInfo.pages[pageIndexOrig];
    final pageDest = coreInfo.pages[pageIndexDest];

    pageOrig.images.remove(image);
    image.pageIndex = pageIndexDest;
    pageDest.images.add(image);
    return true;
  }

  void selectionOffsetPage(Select select, int pageOffset) {
    final int oldPage = select.selectResult.pageIndex;
    final int newPage = select.selectResult.pageIndex + pageOffset;
    if (oldPage < 0 || oldPage > coreInfo.pages.length - 1) {
      return;
    }
    if (newPage < 0 || newPage > coreInfo.pages.length - 1) {
      return;
    }
    final strokes = select.selectResult.strokes;
    final images = select.selectResult.images;

    setState(() {
      for (final stroke in strokes) {
        moveStrokeToPage(stroke, oldPage, newPage);
      }
      for (final image in images) {
        moveImageToPage(image, oldPage, newPage);
      }
      select.selectResult.pageIndex += pageOffset;
    });
  }

  void onDrawEnd(ScaleEndDetails details) {
    if (dragPageIndex == null) {
      return;
    }
    final page = coreInfo.pages[dragPageIndex!];
    bool shouldSave = true;
    setState(() {
      if (currentTool is Pen) {
        final newStroke = (currentTool as Pen).onDragEnd();
        if (newStroke == null) return;
        if (newStroke.isEmpty) return;

        if (stows.autoStraightenLines.value &&
            currentTool is! ShapePen &&
            newStroke.isStraightLine()) {
          newStroke.convertToLine();
        }

        createPage(newStroke.pageIndex);
        page.insertStroke(newStroke);
        history.recordChange(HistoricAdd(strokes: [newStroke], images: []));
      } else if (currentTool is Eraser) {
        final erased = (currentTool as Eraser).onDragEnd();
        if (stylusButtonWasPressed || stows.disableEraserAfterUse.value) {
          // restore previous tool
          stylusButtonWasPressed = false;
          currentTool = _lastNonEraserTool;
        }
        if (erased.isEmpty) return;
        history.recordChange(HistoricDelete(strokes: erased, images: []));
      } else if (currentTool is Select) {
        final select = currentTool as Select;
        if (_isResizingSelection) {
          _isResizingSelection = false;
          if ((_resizeAccumulatedScale - 1.0).abs() > 0.001) {
            history.recordChange(
              HistoricScale(
                pageIndex: select.selectResult.pageIndex,
                strokes: List.of(select.selectResult.strokes),
                images: List.of(select.selectResult.images),
                pivot: _resizePivot,
                scale: _resizeAccumulatedScale,
              ),
            );
          } else {
            shouldSave = false;
          }
        } else if (moveOffset == .zero) {
          // A tap outside the selection starts a new empty lasso; cleanly
          // unselect so tapping beside the box always dismisses it.
          if (!select.doneSelecting) {
            select.unselect();
            page.redrawStrokes();
          }
          shouldSave = false;
        } else if (select.doneSelecting) {
          history.recordChange(
            HistoricMove(
              pageIndex: select.selectResult.pageIndex,
              prevPageIndex: select.selectResult.pageIndexStart!,
              strokes: select.selectResult.strokes,
              images: select.selectResult.images,
              offset: .fromLTRB(
                moveOffset.dx,
                moveOffset.dy,
                moveOffset.dx,
                moveOffset.dy,
              ),
            ),
          );
          select.selectResult.pageIndexStart = select.selectResult.pageIndex;
        } else {
          shouldSave = false;
          select.onDragEnd(page.strokes, page.images);

          if (select.selectResult.isEmpty) {
            Select.currentSelect.unselect();
          }
        }
      } else if (currentTool is LaserPointer) {
        shouldSave = false;
        final newStroke = (currentTool as LaserPointer).onDragEnd(
          page.redrawStrokes,
          (Stroke stroke) {
            page.laserStrokes.remove(stroke);
          },
        );
        if (newStroke != null) page.laserStrokes.add(newStroke);
      }
    });

    if (shouldSave) autosaveAfterDelay();
  }

  void onInteractionEnd(ScaleEndDetails details) {
    // reset after 1ms to keep track of the same gesture only
    _lastSeenPointerCountTimer?.cancel();
    _lastSeenPointerCountTimer = Timer(const Duration(milliseconds: 10), () {
      lastSeenPointerCount = 0;
    });
  }

  void updatePointerData(PointerDeviceKind kind, double? pressure) {
    currentPointerKind = kind;
    currentPressure = pressure;
  }

  void onHovering() {
    isHovering = true;
  }

  void onHoveringEnd() {
    isHovering = false;
  }

  void _onXiaomiStylusLowerButton() {
    if (!mounted || coreInfo.readOnly) return;
    if (currentTool is Eraser) {
      currentTool = _lastDrawingTool;
    } else {
      if (currentTool is Select) {
        Select.currentSelect.unselect();
      }
      currentTool = Eraser();
      // Keep _lastNonEraserTool pointing to the drawing tool so
      // disableEraserAfterUse returns to the pen rather than Lasso.
      _lastNonEraserTool = _lastDrawingTool;
    }
    setState(() {});
  }

  void _onXiaomiStylusUpperButton() {
    if (!mounted || coreInfo.readOnly) return;
    if (currentTool is Select) {
      Select.currentSelect.unselect();
      currentTool = _lastDrawingTool;
    } else {
      currentTool = Select.currentSelect;
    }
    setState(() {});
  }

  void onStylusButtonChanged(bool buttonIsPressed) {
    stylusButtonWasPressed |= buttonIsPressed;

    if (!isHovering) return;
    if (buttonIsPressed) {
      // button pressed while hovering, switch to Eraser
      if (currentTool is! Eraser) {
        currentTool = Eraser();
      }
    } else {
      // button was released while hovering, switch back to non-Eraser
      if (currentTool is Eraser) {
        currentTool = _lastNonEraserTool;
      }
    }

    if (mounted) setState(() {});
  }

  void onMoveImage(EditorImage image, Rect offset) {
    history.recordChange(
      HistoricMove(
        pageIndex: image.pageIndex,
        prevPageIndex: image.pageIndex,
        strokes: [],
        images: [image],
        offset: offset,
      ),
    );
    // setState to update undo button
    setState(() {});
    autosaveAfterDelay();
  }

  void onDeleteImage(EditorImage image) {
    history.recordChange(HistoricDelete(strokes: [], images: [image]));
    setState(() {
      coreInfo.pages[image.pageIndex].images.remove(image);
    });
    autosaveAfterDelay();
  }

  void listenToQuillChanges(QuillStruct quill, int pageIndex) {
    quill.changeSubscription?.cancel();
    quill.changeSubscription = quill.controller.changes.listen((event) {
      final undoRedoButtonsNeedUpdating = !history.canUndo || history.canRedo;
      _addQuillChangeToHistory(
        quill: quill,
        pageIndex: pageIndex,
        event: event,
      );
      createPage(pageIndex); // create empty last page
      if (undoRedoButtonsNeedUpdating) {
        setState(() {});
      }
      autosaveAfterDelay();
    });
    quill.focusNode.addListener(_onQuillFocusChange);
  }

  void _onQuillFocusChange() {
    for (final page in coreInfo.pages) {
      if (!page.quill.focusNode.hasFocus) continue;
      quillFocus.value = page.quill;
    }
  }

  void _addQuillChangeToHistory({
    required QuillStruct quill,
    required int pageIndex,
    required flutter_quill.DocChange event,
  }) {
    final eventWasUndo = quill.controller.hasRedo;
    if (eventWasUndo) return;

    // the change subscription sometimes fires multiple times for the same change
    // so compare the "before" of each change to merge them
    if (history.canUndo && !history.canRedo) {
      final lastChange = history.peekUndo();
      if (lastChange is HistoricQuillChange &&
          lastChange.pageIndex == pageIndex &&
          lastChange.quillChange.before == event.before) {
        // Remove the last change, to be replaced.
        // This only pops it from the list; [this.undo] is not called.
        history.undo();
      }
    }

    history.recordChange(
      HistoricQuillChange(pageIndex: pageIndex, quillChange: event),
    );
  }

  void _refreshCurrentNote() async {
    if (coreInfo.readOnlyReason != .watchingServer) return;
    if (!stows.loggedIn) return;

    final relativeFilePath = coreInfo.filePath;
    assert(relativeFilePath.isNotEmpty, 'Cannot refresh unnamed file');
    final syncFile = await SaberSyncFile.relative(
      relativeFilePath + Editor.extension,
    );

    final bestFile = await SaberSyncInterface.getBestFile(
      syncFile,
      onLocalFileNotFound: .local,
      onEqualFiles: .local,
      preferCache: false,
    );
    if (bestFile != .remote) return;

    late final StreamSubscription<SaberSyncFile> subscription;
    void listener(SaberSyncFile transferred) {
      if (transferred != syncFile) return;
      subscription.cancel();
      _loadCoreInfo(relativeFilePath)
          .then((_) => coreInfo.readOnlyReason = .watchingServer);
    }

    subscription = syncer.downloader.transferStream.listen(listener);

    await syncer.downloader.enqueue(syncFile: syncFile);
    syncer.downloader.bringToFront(syncFile);
  }

  void autosaveAfterDelay() {
    if (history.isCurrentStateSaved) return cancelAutosaveAndMarkSaved();

    late final void Function() callback;

    void startTimer() {
      _delayedSaveTimer?.cancel();
      if (stows.autosaveDelay.value < 0) return;
      _delayedSaveTimer = Timer(
        Duration(milliseconds: stows.autosaveDelay.value),
        callback,
      );
    }

    callback = () {
      if (Pen.currentStroke != null) {
        // don't save yet if the pen is currently drawing
        startTimer();
        return;
      }
      saveToFile();
    };

    savingState.value = .waitingToSave;
    startTimer();
  }

  void cancelAutosaveAndMarkSaved() {
    _delayedSaveTimer?.cancel();
    savingState.value = .saved;
    history.markLastChangeAsSaved();
  }

  Future<void> saveToFile() async {
    if (coreInfo.readOnly) return;

    switch (savingState.value) {
      case .saved:
        // avoid saving if nothing has changed
        return;
      case .saving:
        // avoid saving if already saving
        log.warning('saveToFile() called while already saving');
        return;
      case .waitingToSave:
        // continue
        _delayedSaveTimer?.cancel();
        savingState.value = .saving;
    }
    if (history.isCurrentStateSaved) return cancelAutosaveAndMarkSaved();

    await _renameFileNow();

    final filePath = coreInfo.filePath + Editor.extension;
    final Uint8List bson;
    final OrderedAssetCache assets;
    coreInfo.assetCache.allowRemovingAssets = false;
    try {
      (bson, assets) = coreInfo.saveToBinary(
        currentPageIndex: currentPageIndex,
      );
    } finally {
      coreInfo.assetCache.allowRemovingAssets = true;
    }
    try {
      await Future.wait([
        FileManager.writeFile(filePath, bson, awaitWrite: true),
        for (int i = 0; i < assets.length; ++i)
          assets
              .getBytes(i)
              .then(
                (bytes) => FileManager.writeFile(
                  '$filePath.$i',
                  bytes,
                  awaitWrite: true,
                ),
              ),
        FileManager.removeUnusedAssets(filePath, numAssets: assets.length),
      ]);
      savingState.value = .saved;
      history.markLastChangeAsSaved();
    } catch (e, st) {
      log.severe('Failed to save file: $e', e, st);
      savingState.value = .waitingToSave;
      if (kDebugMode) rethrow;
      return;
    }

    if (!mounted) return;
    final page = coreInfo.pages.first;
    final previewHeight = page.previewHeight(lineHeight: coreInfo.lineHeight);
    final thumbnailSize = Size(720, 720 * previewHeight / page.size.width);
    final thumbnail = await EditorExporter.screenshotPage(
      coreInfo: coreInfo,
      pageIndex: 0,
      rasterizeAllStrokes: true,
      targetSize: thumbnailSize,
      cropHeight: previewHeight,
      pixelRatio: 1,
    );
    final thumbnailPng = await thumbnail.toByteData(format: .png);
    thumbnail.dispose();
    await FileManager.writeFile(
      // Note that this ends with .sbn2.p
      '$filePath.p',
      thumbnailPng!.buffer.asUint8List(),
      awaitWrite: true,
    );
  }

  late final _filenameFormKey = GlobalKey<FormState>();
  late final filenameTextEditingController = TextEditingController();
  Timer? _renameTimer;
  void renameFile([String? _]) {
    _renameTimer?.cancel();
    _renameTimer = Timer(const Duration(seconds: 5), _renameFileNow);
  }

  Future<void> _renameFileNow() async {
    final newName = filenameTextEditingController.text.trim();
    if (newName == coreInfo.fileName) return;

    if (_filenameFormKey.currentState?.validate() ??
        _validateFilenameTextField(newName) == null) {
      coreInfo.filePath = await FileManager.moveFile(
        coreInfo.filePath + Editor.extension,
        newName.trim() + Editor.extension,
      );
      coreInfo.filePath = coreInfo.filePath.substring(
        0,
        coreInfo.filePath.lastIndexOf(Editor.extension),
      );
      needsNaming = false;
    }

    final actualName = coreInfo.fileName;
    if (actualName != newName) {
      // update text field if renamed differently
      filenameTextEditingController.value = filenameTextEditingController.value
          .copyWith(
            text: actualName,
            selection: TextSelection.fromPosition(
              TextPosition(offset: actualName.length),
            ),
            composing: TextRange.empty,
          );
    }
  }

  String? _validateFilenameTextField(String? newName) {
    if (newName == null) return null;
    return FileManager.validateFilename(newName);
  }

  void updateColorBar(Color color) {
    if (stows.recentColorsDontSavePresets.value) {
      if (ColorBar.colorPresets.any(
        (colorPreset) => colorPreset.color == color,
      )) {
        return;
      }
    }

    final newColorString = color.toARGB32().toString();

    // migrate from old pref format
    if (stows.recentColorsChronological.value.length !=
        stows.recentColorsPositioned.value.length) {
      log.info(
        'MIGRATING recentColors: ${stows.recentColorsChronological.value.length} vs ${stows.recentColorsPositioned.value.length}',
      );
      stows.recentColorsChronological.value = List.of(
        stows.recentColorsPositioned.value,
      );
    }

    if (stows.pinnedColors.value.contains(newColorString)) {
      // do nothing, color is already pinned
    } else if (stows.recentColorsPositioned.value.contains(newColorString)) {
      // if it's already a recent color, move it to the top
      stows.recentColorsChronological.value.remove(newColorString);
      stows.recentColorsChronological.value.add(newColorString);
      stows.recentColorsChronological.notifyListeners();
    } else {
      if (stows.recentColorsPositioned.value.length >=
          stows.recentColorsLength.value) {
        // if full, replace the oldest color with the new one
        final removedColorString = stows.recentColorsChronological.value
            .removeAt(0);
        stows.recentColorsChronological.value.add(newColorString);
        final int removedColorPosition = stows.recentColorsPositioned.value
            .indexOf(removedColorString);
        stows.recentColorsPositioned.value[removedColorPosition] =
            newColorString;
      } else {
        // if not full, add the new color to the end
        stows.recentColorsChronological.value.add(newColorString);
        stows.recentColorsPositioned.value.insert(0, newColorString);
      }
      stows.recentColorsChronological.notifyListeners();
      stows.recentColorsPositioned.notifyListeners();
    }
  }

  /// Prompts the user to pick photos from their device.
  /// Returns the number of photos picked.
  ///
  /// If [photoInfos] is provided, it will be used instead of the file picker.
  Future<int> _pickPhotos([List<_PhotoInfo>? photoInfos]) async {
    if (coreInfo.readOnly) return 0;

    final currentPageIndex = this.currentPageIndex;

    photoInfos ??= await _pickPhotosWithFilePicker();
    if (photoInfos.isEmpty) return 0;

    /// Some Android platforms allow selecting a pdf here.
    /// Tell user to use the Import PDF function instead.
    var triedToPickPdf = false;

    final images = <EditorImage>[];
    for (final _PhotoInfo photoInfo in photoInfos) {
      if (photoInfo.extension.toLowerCase() == '.pdf') {
        triedToPickPdf = true;
        continue;
      } else if (photoInfo.extension.toLowerCase() == '.svg') {
        images.add(
          SvgEditorImage(
            id: coreInfo.nextImageId++,
            svgString: utf8.decode(photoInfo.bytes),
            svgFile: null,
            pageIndex: currentPageIndex,
            pageSize: coreInfo.pages[currentPageIndex].size,
            invertible: false,
            onMoveImage: onMoveImage,
            onDeleteImage: onDeleteImage,
            onMiscChange: autosaveAfterDelay,
            onLoad: () => setState(() {}),
            assetCache: coreInfo.assetCache,
          ),
        );
      } else {
        images.add(
          PngEditorImage(
            id: coreInfo.nextImageId++,
            extension: photoInfo.extension,
            imageProvider: MemoryImage(photoInfo.bytes),
            pageIndex: currentPageIndex,
            pageSize: coreInfo.pages[currentPageIndex].size,
            invertible: false,
            onMoveImage: onMoveImage,
            onDeleteImage: onDeleteImage,
            onMiscChange: autosaveAfterDelay,
            onLoad: () => setState(() {}),
            assetCache: coreInfo.assetCache,
          ),
        );
      }
    }

    if (images.isNotEmpty) {
      // use the Select tool so that the user can move the new image
      currentTool = Select.currentSelect;

      history.recordChange(HistoricAdd(strokes: const [], images: images));
      createPage(currentPageIndex);
      coreInfo.pages[currentPageIndex].images.addAll(images);
      autosaveAfterDelay();
    }

    if (triedToPickPdf && mounted) {
      await showDialog(
        context: context,
        builder: (context) => AdaptiveAlertDialog(
          title: Text(t.editor.photoPdfError.title),
          content: Text(t.editor.photoPdfError.message),
          actions: [
            CupertinoDialogAction(
              child: Text(t.common.done),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
    }

    return images.length;
  }

  Future<List<_PhotoInfo>> _pickPhotosWithFilePicker() async {
    final List<PlatformFile> files = await FilePicker.pickFiles(
      type: FileType.custom,
      // Taken from
      // https://github.com/brendan-duncan/image/blob/main/doc/formats.md
      // (plus .svg)
      allowedExtensions: [
        'jpg',
        'jpeg',
        'png',
        'gif',
        'tiff',
        'bmp',
        'tga',
        'ico',
        'pvrtc',
        'svg',
        'webp',
        'psd',
        'exr',
      ],
    );
    if (files.isEmpty) return const [];

    return Future.wait([
      for (final file in files)
        () async {
          final extension = p.extension(file.path ?? file.name);
          if (extension.isEmpty) return null;
          final bytes = await file.readAsBytes();
          return _PhotoInfo(bytes, extension);
        }(),
    ]).then((list) => list.nonNulls.toList());
  }

  /// Prompts the user to pick a PDF to import.
  /// Returns whether a PDF was picked.
  Future<bool> importPdf() async {
    if (coreInfo.readOnly) return false;
    if (!Editor.canRasterPdf) return false;

    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (file == null) return false;

    return importPdfFromFilePath(file.path!);
  }

  Future<bool> importPdfFromFilePath(String path) async {
    final pdfDocument = await coreInfo.assetCache.pdfDocumentCache.load(path);
    if (pdfDocument.pages.isEmpty) {
      return false;
    }

    // insert before the empty page
    final startPageIndex = coreInfo.pages.length - 1;
    final newPages = <EditorPage>[];

    for (final pdfPage in pdfDocument.pages) {
      assert(pdfPage.pageNumber >= 1, 'pdfrx page numbers start at 1');

      // Resize to a similar size to other pages
      final pageSize = EditorPage.normalizePageSize(
        pdfPage.width,
        pdfPage.height,
      );

      final pageIndex = coreInfo.pages.length - 1;
      final page = EditorPage(
        size: pageSize,
        backgroundImage: PdfEditorImage(
          id: coreInfo.nextImageId++,
          pdfBytes: null,
          pdfFile: File(path),
          pdfPage: pdfPage.pageNumber - 1,
          pageIndex: pageIndex,
          pageSize: pageSize,
          naturalSize: pdfPage.size,
          onMoveImage: onMoveImage,
          onDeleteImage: onDeleteImage,
          onMiscChange: autosaveAfterDelay,
          onLoad: () => setState(() {}),
          assetCache: coreInfo.assetCache,
        ),
      );
      coreInfo.pages.insert(pageIndex, page);
      listenToQuillChanges(page.quill, pageIndex);
      newPages.add(page);
    }

    history.recordChange(
      HistoricMultiplePageInsert(pageIndex: startPageIndex, pages: newPages),
    );

    if (mounted) setState(() {});

    autosaveAfterDelay();

    return true;
  }

  /// Maps supported raster/vector image formats to their file extensions.
  static const Map<SimpleFileFormat, String> _supportedImageFormats = {
    Formats.png: '.png',
    Formats.jpeg: '.jpeg',
    Formats.webp: '.webp',
    Formats.gif: '.gif',
    Formats.tiff: '.tiff',
    Formats.bmp: '.bmp',
    Formats.ico: '.ico',
    Formats.svg: '.svg',
  };

  static final List<DataFormat> _acceptedDropFormats = [
    ..._supportedImageFormats.keys,
    Formats.htmlText,
    Formats.uri,
    Formats.plainText,
  ];

  Future<_PhotoInfo?> _readDirectImageFromReader(DataReader reader) async {
    for (final entry in _supportedImageFormats.entries) {
      final format = entry.key;
      if (!reader.canProvide(format)) continue;

      final completer = Completer<_PhotoInfo?>();
      final progress = reader.getFile(
        format,
        (file) async {
          try {
            final builder = BytesBuilder(copy: false);
            await for (final chunk in file.getStream()) {
              builder.add(chunk);
            }
            final bytes = builder.takeBytes();
            if (bytes.isEmpty) {
              log.warning('Dropped/pasted empty file: $file (${entry.value})');
              if (!completer.isCompleted) completer.complete(null);
              return;
            }
            final String extension;
            final fileName = file.fileName;
            if (fileName != null && fileName.contains('.')) {
              extension = fileName.substring(fileName.lastIndexOf('.'));
            } else {
              extension = entry.value;
            }
            if (!completer.isCompleted) {
              completer.complete(_PhotoInfo(bytes, extension));
            }
          } catch (e, st) {
            log.warning('Failed to read image stream', e, st);
            if (!completer.isCompleted) completer.complete(null);
          }
        },
        onError: (Object error) {
          log.warning('DataReader file error: $error');
          if (!completer.isCompleted) completer.complete(null);
        },
      );
      if (progress == null) continue;
      final photo = await completer.future;
      if (photo != null) return photo;
    }
    return null;
  }

  Future<T?> _readValueFromReader<T extends Object>(
    DataReader reader,
    ValueFormat<T> format,
  ) async {
    if (!reader.canProvide(format)) return null;
    final completer = Completer<T?>();
    final progress = reader.getValue<T>(
      format,
      (value) {
        if (!completer.isCompleted) completer.complete(value);
      },
      onError: (Object error) {
        log.warning('DataReader value error: $error');
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    if (progress == null) return null;
    return completer.future;
  }

  String? _extensionFromMimeOrUrl(String? contentType, Uri? uri) {
    final mime = contentType?.split(';').first.trim().toLowerCase();
    switch (mime) {
      case 'image/jpeg':
      case 'image/jpg':
        return '.jpg';
      case 'image/png':
        return '.png';
      case 'image/webp':
        return '.webp';
      case 'image/gif':
        return '.gif';
      case 'image/bmp':
        return '.bmp';
      case 'image/tiff':
        return '.tiff';
      case 'image/svg+xml':
        return '.svg';
      case 'image/x-icon':
      case 'image/vnd.microsoft.icon':
        return '.ico';
    }
    final pathExt = uri != null ? p.extension(uri.path).toLowerCase() : '';
    const allowed = {
      '.jpg',
      '.jpeg',
      '.png',
      '.webp',
      '.gif',
      '.bmp',
      '.tiff',
      '.svg',
      '.ico',
    };
    return allowed.contains(pathExt) ? pathExt : null;
  }

  Future<_PhotoInfo?> _photoFromUrlOrDataUri(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('data:image/')) {
      final commaIdx = trimmed.indexOf(',');
      if (commaIdx == -1) return null;
      final header = trimmed.substring(5, commaIdx);
      final isBase64 = header.contains(';base64');
      final mime = header.split(';').first;
      final ext = _extensionFromMimeOrUrl(mime, null) ?? '.png';
      final payload = trimmed.substring(commaIdx + 1);
      try {
        final bytes = isBase64
            ? base64Decode(payload)
            : Uint8List.fromList(Uri.decodeComponent(payload).codeUnits);
        if (bytes.isEmpty) return null;
        return _PhotoInfo(bytes, ext);
      } catch (e) {
        log.warning('Failed to decode dropped data URI: $e');
        return null;
      }
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }

    try {
      final response = await http
          .get(uri, headers: const {'Accept': 'image/*,*/*;q=0.8'})
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        return null;
      }
      final ext = _extensionFromMimeOrUrl(response.headers['content-type'], uri);
      if (ext == null) return null;
      return _PhotoInfo(response.bodyBytes, ext);
    } catch (e, st) {
      log.warning('Failed to download dropped image URL $uri', e, st);
      return null;
    }
  }

  String? _extractImgSrcFromHtml(String html) {
    final match = RegExp(
      r'''<img[^>]+src=["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    return match?.group(1);
  }

  DropOperation _onDropOver(DropOverEvent event) {
    if (coreInfo.readOnly) return DropOperation.none;
    if (!event.session.allowedOperations.contains(DropOperation.copy)) {
      return DropOperation.none;
    }
    if (!_isDraggingOver && mounted) {
      setState(() => _isDraggingOver = true);
    }
    return DropOperation.copy;
  }

  void _clearDragHighlight(DropEvent _) {
    if (_isDraggingOver && mounted) {
      setState(() => _isDraggingOver = false);
    }
  }

  Future<void> _onPerformDrop(PerformDropEvent event) async {
    if (_isDraggingOver && mounted) {
      setState(() => _isDraggingOver = false);
    }
    if (coreInfo.readOnly) return;

    final photoInfos = <_PhotoInfo>[];
    for (final item in event.session.items) {
      final reader = item.dataReader;
      if (reader == null) continue;

      // 1. Prefer direct image bytes (Gallery, Files, Chrome content:// image drops)
      final direct = await _readDirectImageFromReader(reader);
      if (direct != null) {
        photoInfos.add(direct);
        continue;
      }

      // 2. Fallback for Chrome/browser drags that provide HTML <img> or image URL
      final candidateUrls = <String>[];
      final html = await _readValueFromReader(reader, Formats.htmlText);
      if (html != null) {
        final src = _extractImgSrcFromHtml(html);
        if (src != null) candidateUrls.add(src);
      }
      final namedUri = await _readValueFromReader(reader, Formats.uri);
      if (namedUri != null) {
        candidateUrls.add(namedUri.uri.toString());
      }
      final plainText = await _readValueFromReader(reader, Formats.plainText);
      if (plainText != null) {
        candidateUrls.add(plainText);
      }

      for (final url in candidateUrls) {
        final downloaded = await _photoFromUrlOrDataUri(url);
        if (downloaded != null) {
          photoInfos.add(downloaded);
          break;
        }
      }
    }

    if (photoInfos.isNotEmpty) {
      await _pickPhotos(photoInfos);
    } else if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('No supported image found in drop')),
      );
    }
  }

  Future<void> moveToFolder() async {
    if (coreInfo.readOnly || !mounted) return;
    final isWhiteboard = coreInfo.filePath == Whiteboard.filePath;
    if (isWhiteboard && coreInfo.isEmpty) return;

    // Wait for any in-flight save, flush pending rename, and save latest edits.
    while (savingState.value == .saving) {
      await Future.delayed(const Duration(milliseconds: 50));
      if (!mounted) return;
    }
    if (!isWhiteboard && (_renameTimer?.isActive ?? false)) {
      _renameTimer!.cancel();
      await _renameFileNow();
    }
    await saveToFile();
    if (!mounted) return;

    final currentFolder = coreInfo.filePath.substring(
      0,
      coreInfo.filePath.lastIndexOf('/') + 1,
    );
    final now = DateTime.now();
    final dateSuffix =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final initialName = isWhiteboard
        ? 'Whiteboard $dateSuffix'
        : coreInfo.fileName;

    final result = await MoveToFolderDialog.show(
      context,
      initialFolder: isWhiteboard ? '/' : currentFolder,
      initialFileName: initialName,
      currentFullPathWithExt: coreInfo.filePath + Editor.extension,
      isWhiteboard: isWhiteboard,
    );
    if (result == null || !mounted) return;

    final oldPathWithExt = coreInfo.filePath + Editor.extension;
    final targetWithExt = result.fullPathWithoutExtension + Editor.extension;

    final String movedWithoutExt;
    if (FileManager.doesFileExist(oldPathWithExt)) {
      final movedWithExt = await FileManager.moveFile(
        oldPathWithExt,
        targetWithExt,
      );
      movedWithoutExt = movedWithExt.endsWith(Editor.extension)
          ? movedWithExt.substring(
              0,
              movedWithExt.length - Editor.extension.length,
            )
          : movedWithExt;
    } else {
      // Unsaved brand-new note: reserve a unique destination path without
      // moving a non-existent file.
      final uniqueWithExt = await FileManager.suffixFilePathToMakeItUnique(
        targetWithExt,
      );
      movedWithoutExt = uniqueWithExt.endsWith(Editor.extension)
          ? uniqueWithExt.substring(
              0,
              uniqueWithExt.length - Editor.extension.length,
            )
          : uniqueWithExt;
    }

    if (!mounted) return;

    final isCzech = LocaleSettings.currentLocale == AppLocale.cs;
    final messenger = ScaffoldMessenger.maybeOf(context);

    if (isWhiteboard) {
      // Reset the Whiteboard tab cleanly so it stays bound to /_whiteboard
      // while the moved note now lives in its chosen folder.
      _delayedSaveTimer?.cancel();
      Select.currentSelect.unselect();
      coreInfo.dispose();
      await _loadCoreInfo(Whiteboard.filePath);
      history = EditorHistory();
      savingState.value = .saved;
      if (!mounted) return;
      setState(() {});

      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            isCzech
                ? 'Přesunuto do $movedWithoutExt'
                : 'Moved to $movedWithoutExt',
          ),
          action: SnackBarAction(
            label: isCzech ? 'Otevřít' : 'Open',
            onPressed: () {
              if (!mounted) return;
              context.push(RoutePaths.editFilePath(movedWithoutExt));
            },
          ),
        ),
      );
    } else {
      _delayedSaveTimer?.cancel();
      Select.currentSelect.unselect();
      if (FileManager.doesFileExist(movedWithoutExt + Editor.extension)) {
        // Reload so FileImage/PDF asset paths point to the moved location.
        coreInfo.dispose();
        await _loadCoreInfo(movedWithoutExt);
      } else {
        coreInfo.filePath = movedWithoutExt;
      }
      needsNaming = false;
      filenameTextEditingController.text = coreInfo.fileName;
      if (!mounted) return;
      setState(() {});

      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            isCzech
                ? 'Přesunuto do $movedWithoutExt'
                : 'Moved to $movedWithoutExt',
          ),
        ),
      );
    }
  }

  Future<void> insertMathAxes() async {
    if (coreInfo.readOnly || !mounted) return;

    final axisColor = currentTool is Pen
        ? (currentTool as Pen).color
        : Pen.currentPen.color;
    final invert =
        stows.editorAutoInvert.value && Theme.brightnessOf(context) == .dark;

    final config = await MathAxesDialog.show(
      context,
      previewColor: axisColor.withInversion(invert),
    );
    if (config == null || !mounted || coreInfo.readOnly) return;

    final pageIndex = currentPageIndex;
    createPage(pageIndex);
    final page = coreInfo.pages[pageIndex];
    final screenWidth = MediaQuery.sizeOf(context).width;
    final topOfPage = CanvasGestureDetector.getTopOfPage(
      pageIndex: pageIndex,
      pages: coreInfo.pages,
      screenWidth: screenWidth,
    );
    final viewCenterY = scrollY - topOfPage;
    final step = CoordinateAxesGenerator.computeFittedStep(
      config: config,
      pageSize: page.size,
      lineHeight: coreInfo.lineHeight.toDouble(),
    );
    final origin = CoordinateAxesGenerator.computeSnappedOrigin(
      config: config,
      pageSize: page.size,
      viewCenterY: viewCenterY,
      lineHeight: step,
    );

    final strokes = CoordinateAxesGenerator.generate(
      config: config,
      origin: origin,
      step: step,
      color: axisColor,
      pageIndex: pageIndex,
      page: page,
    );
    if (strokes.isEmpty) return;

    setState(() {
      for (final stroke in strokes) {
        page.insertStroke(stroke);
      }
      history.recordChange(HistoricAdd(strokes: strokes, images: const []));

      // Immediately select the inserted axes with Lasso so the user can move,
      // resize via the bottom-right handle, or recolor them right away.
      final select = Select.currentSelect;
      select.selectResult = SelectResult(
        pageIndex: pageIndex,
        strokes: List.of(strokes),
        images: [],
        path: Path(),
        pageIndexStart: pageIndex,
      );
      final bounds = select.selectResult.contentBounds;
      if (bounds != null) {
        select.selectResult.path.addRect(bounds);
      }
      select.doneSelecting = true;
      currentTool = select;
      page.redrawStrokes();
    });

    autosaveAfterDelay();
  }

  Future paste() async {
    final reader = await SystemClipboard.instance?.read();
    if (reader == null) return;

    final photo = await _readDirectImageFromReader(reader);
    if (photo != null) {
      await _pickPhotos([photo]);
    }
  }

  Future exportAsPdf(BuildContext context) async {
    final pdf = await EditorExporter.generatePdf(coreInfo, context);
    final bytes = await pdf.save();
    if (!context.mounted) return;
    await FileManager.exportFile(
      '${coreInfo.fileName}.pdf',
      bytes,
      context: context,
    );
  }

  /// Exports the current note as an SBA (Saber Archive) file.
  Future exportAsSba(BuildContext context) async {
    final sba = await coreInfo.saveToSba(currentPageIndex: currentPageIndex);
    if (!context.mounted) return;
    await FileManager.exportFile(
      '${coreInfo.fileName}.sba',
      Uint8List.fromList(sba),
      context: context,
    );
  }

  /// Exports the current page as a PNG image file.
  ///
  /// This captures the canvas natively via [EditorExporter.screenshotPage],
  /// which guarantees the correct background color and omits UI elements
  /// like selection bounds or the text cursor. It computes a dynamic [pixelRatio]
  /// to ensure high quality while averting Out-Of-Memory exceptions on large canvases.
  Future exportAsPng(BuildContext context) async {
    final page = coreInfo.pages[currentPageIndex];

    const maxRasterizableSize = 3000.0;
    var targetPixelRatio = maxRasterizableSize / page.size.longestSide;
    if (targetPixelRatio > 1) targetPixelRatio = 1;

    try {
      final image = await EditorExporter.screenshotPage(
        coreInfo: coreInfo,
        pageIndex: currentPageIndex,
        rasterizeAllStrokes: true,
        pixelRatio: targetPixelRatio,
      );
      final pngBytes = await image.toByteData(format: .png);
      image.dispose();

      if (!context.mounted) return;
      await FileManager.exportFile(
        '${coreInfo.fileName}_page_${currentPageIndex + 1}.png',
        pngBytes!.buffer.asUint8List(),
        isImage: true,
        context: context,
      );
    } catch (e, st) {
      log.severe('Failed to export PNG', e, st);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final platform = Theme.of(context).platform;
    final isToolbarVertical =
        stows.editorToolbarAlignment.value == .left ||
        stows.editorToolbarAlignment.value == .right;

    final Widget canvas = DropRegion(
      formats: _acceptedDropFormats,
      hitTestBehavior: HitTestBehavior.opaque,
      onDropOver: _onDropOver,
      onDropLeave: _clearDragHighlight,
      onDropEnded: _clearDragHighlight,
      onPerformDrop: _onPerformDrop,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CanvasGestureDetector(
            key: _canvasGestureDetectorKey,
            filePath: coreInfo.filePath,
            isDrawGesture: isDrawGesture,
            onInteractionEnd: onInteractionEnd,
            onDrawStart: onDrawStart,
            onDrawUpdate: onDrawUpdate,
            onDrawEnd: onDrawEnd,
            onHovering: onHovering,
            onHoveringEnd: onHoveringEnd,
            onStylusButtonChanged: onStylusButtonChanged,
            updatePointerData: updatePointerData,
            undo: undo,
            redo: redo,
            pages: coreInfo.pages,
            initialPageIndex: coreInfo.initialPageIndex,
            pageBuilder: pageBuilder,
            isTextEditing: () => currentTool == Tool.textEditing,
            placeholderPageBuilder: (BuildContext context, int pageIndex) {
              return Canvas(
                path: coreInfo.filePath,
                page: coreInfo.pages[pageIndex],
                pageIndex: 0,
                textEditing: false,
                coreInfo: EditorCoreInfo.placeholder,
                currentStroke: null,
                currentStrokeDetectedShape: null,
                currentSelection: null,
                placeholder: true,
                setAsBackground: null,
                currentTool: currentTool,
                currentScale: double.minPositive,
              );
            },
            transformationController: _transformationController,
          ),
          if (_isDraggingOver)
            IgnorePointer(
              child: Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.12),
                  border: Border.all(color: colorScheme.primary, width: 3),
                  borderRadius: const BorderRadius.all(Radius.circular(16)),
                ),
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.surface.withValues(alpha: 0.92),
                      borderRadius: const BorderRadius.all(Radius.circular(12)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_photo_alternate_outlined,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'Drop image to insert',
                            style: TextStyle(
                              color: colorScheme.primary,
                              fontWeight: FontWeight.w600,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    final readonlyBanner = ReadOnlyBanner(
      coreInfo.readOnlyReason,
      action: coreInfo.readOnlyReason == .versionTooNew
          ? showVersionTooNewDialog
          : null,
    );

    final Widget toolbar = Collapsible(
      axis: isToolbarVertical ? .horizontal : .vertical,
      collapsed:
          DynamicMaterialApp.isFullscreen &&
          !stows.editorToolbarShowInFullscreen.value,
      maintainState: true,
      child: SafeArea(
        bottom: stows.editorToolbarAlignment.value != .up,
        child: Toolbar(
          readOnly: coreInfo.readOnly,
          setTool: (tool) {
            if (tool is Eraser && currentTool is Eraser) {
              // setTool(Eraser) is a special case to toggle the eraser on/off
              tool = _lastNonEraserTool;
            }

            currentTool = tool;

            if (tool is Highlighter) {
              Highlighter.currentHighlighter = tool;
            } else if (tool is Pencil) {
              Pencil.currentPencil = tool;
            } else if (tool is Pen) {
              Pen.currentPen = tool;
            }

            if (mounted) setState(() {});
          },
          currentTool: currentTool,
          duplicateSelection: () {
            final select = currentTool as Select;
            if (!select.doneSelecting) return;

            setState(() {
              final page = coreInfo.pages[select.selectResult.pageIndex];
              final strokes = select.selectResult.strokes;
              final images = select.selectResult.images;

              const duplicationFeedbackOffset = Offset(25, -25);

              final duplicatedStrokes = strokes.map((stroke) {
                return stroke.copy()..shift(duplicationFeedbackOffset);
              }).toList();

              final duplicatedImages = images.map((image) {
                return image.copy()
                  ..id = coreInfo.nextImageId++
                  ..dstRect.shift(duplicationFeedbackOffset);
              }).toList();

              page.strokes.addAll(duplicatedStrokes);
              page.images.addAll(duplicatedImages);

              select.selectResult = select.selectResult.copyWith(
                strokes: duplicatedStrokes,
                images: duplicatedImages,
                path: select.selectResult.path.shift(duplicationFeedbackOffset),
              );

              history.recordChange(
                HistoricAdd(
                  strokes: duplicatedStrokes,
                  images: duplicatedImages,
                ),
              );
              autosaveAfterDelay();
            });
          },
          deleteSelection: () {
            final select = currentTool as Select;
            if (!select.doneSelecting) {
              return;
            }

            setState(() {
              final page = coreInfo.pages[select.selectResult.pageIndex];
              final strokes = select.selectResult.strokes;
              final images = select.selectResult.images;

              for (final stroke in strokes) {
                page.strokes.remove(stroke);
              }
              for (final image in images) {
                page.images.remove(image);
              }

              select.unselect();

              history.recordChange(
                HistoricDelete(strokes: strokes, images: images),
              );
              autosaveAfterDelay();
            });
          },
          setColor: (color) {
            setState(() {
              updateColorBar(color);

              if (currentTool is Highlighter) {
                (currentTool as Highlighter).color = color.withAlpha(
                  Highlighter.alpha,
                );
              } else if (currentTool is Pen) {
                (currentTool as Pen).color = color;
              } else if (currentTool is Select) {
                // Changes color of selected strokes
                final select = currentTool as Select;
                if (select.doneSelecting) {
                  final strokes = select.selectResult.strokes;

                  final colorChanges = <Stroke, Change<Color>>{};
                  for (final stroke in strokes) {
                    colorChanges[stroke] = Change(
                      previous: stroke.color,
                      current: color,
                    );
                    stroke.color = color;
                  }

                  history.recordChange(
                    HistoricColorChange(
                      pageIndex: strokes.first.pageIndex,
                      colorChanges: colorChanges,
                    ),
                  );
                  autosaveAfterDelay();
                }
              }
            });
          },
          quillFocus: quillFocus,
          textEditing: currentTool == Tool.textEditing,
          toggleTextEditing: () => setState(() {
            if (currentTool == Tool.textEditing) {
              currentTool = Pen.currentPen;
              for (final page in coreInfo.pages) {
                // unselect text, but maintain cursor position
                page.quill.controller.moveCursorToPosition(
                  page.quill.controller.selection.extentOffset,
                );
                page.quill.focusNode.unfocus();
              }
            } else {
              currentTool = Tool.textEditing;
              quillFocus.value = coreInfo.pages[currentPageIndex].quill
                ..focusNode.requestFocus();
            }
          }),
          undo: undo,
          isUndoPossible: history.canUndo,
          redo: redo,
          isRedoPossible: history.canRedo,
          toggleFingerDrawing: () {
            stows.editorFingerDrawing.value = !stows.editorFingerDrawing.value;
            lastSeenPointerCount = 0;
          },
          pickPhoto: _pickPhotos,
          insertMathAxes: insertMathAxes,
          paste: paste,
          exportAsSba: exportAsSba,
          exportAsPdf: exportAsPdf,
          exportAsPng: exportAsPng,
        ),
      ),
    );

    final Widget body;
    if (isToolbarVertical) {
      final editorToolbarAlignment = stows.editorToolbarAlignment.value;
      body = Row(
        textDirection: editorToolbarAlignment == .left ? .ltr : .rtl,
        children: [
          toolbar,
          Expanded(
            child: Column(
              children: [
                Expanded(
                  child: SafeArea(
                    left: editorToolbarAlignment != .left,
                    right: editorToolbarAlignment != .right,
                    child: canvas,
                  ),
                ),
                readonlyBanner,
              ],
            ),
          ),
        ],
      );
    } else {
      final editorToolbarAlignment = stows.editorToolbarAlignment.value;
      body = Column(
        verticalDirection: editorToolbarAlignment == .up ? .up : .down,
        children: [
          Expanded(
            child: SafeArea(
              top: editorToolbarAlignment != .up,
              bottom: editorToolbarAlignment != .down,
              child: canvas,
            ),
          ),
          toolbar,
          readonlyBanner,
        ],
      );
    }

    return ValueListenableBuilder(
      valueListenable: savingState,
      builder: (context, savingState, child) {
        // don't allow user to go back until saving is done
        return PopScope(
          canPop: savingState == .saved,
          onPopInvokedWithResult: (didPop, _) {
            switch (savingState) {
              case .waitingToSave:
                assert(!didPop);
                saveToFile(); // trigger save now
                snackBarNeedsToSaveBeforeExiting();
              case .saving:
                assert(!didPop);
                snackBarNeedsToSaveBeforeExiting();
              case .saved:
                break;
            }
          },
          child: child!,
        );
      },
      child: Scaffold(
        appBar: DynamicMaterialApp.isFullscreen
            ? null
            : AppBar(
                toolbarHeight: kToolbarHeight,
                title: widget.customTitle != null
                    ? Text(widget.customTitle!)
                    : Form(
                        key: _filenameFormKey,
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        child: TextFormField(
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                          ),
                          controller: filenameTextEditingController,
                          onChanged: renameFile,
                          autofocus: needsNaming,
                          validator: _validateFilenameTextField,
                        ),
                      ),
                leading: SaveIndicator(
                  savingState: savingState,
                  triggerSave: saveToFile,
                ),
                actions: [
                  IconButton(
                    icon: const AdaptiveIcon(
                      icon: Icons.insert_page_break,
                      cupertinoIcon: CupertinoIcons.add,
                    ),
                    tooltip: t.editor.menu.insertPage,
                    onPressed: () => setState(() {
                      final currentPageIndex = this.currentPageIndex;
                      insertPageAfter(currentPageIndex);
                      CanvasGestureDetector.scrollToPage(
                        pageIndex: currentPageIndex + 1,
                        pages: coreInfo.pages,
                        screenWidth: MediaQuery.sizeOf(context).width,
                        transformationController: _transformationController,
                      );
                    }),
                  ),
                  IconButton(
                    icon: const AdaptiveIcon(
                      icon: Icons.grid_view,
                      cupertinoIcon: CupertinoIcons.rectangle_grid_2x2,
                    ),
                    tooltip: t.editor.pages,
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (context) => AdaptiveAlertDialog(
                          title: Text(t.editor.pages),
                          content: pageManager(context),
                          actions: const [],
                        ),
                      );
                    },
                  ),
                  IconButton(
                    icon: const AdaptiveIcon(
                      icon: Icons.more_vert,
                      cupertinoIcon: CupertinoIcons.ellipsis_vertical,
                    ),
                    onPressed: () {
                      showModalBottomSheet(
                        context: context,
                        builder: (context) => bottomSheet(context),
                        isScrollControlled: true,
                        showDragHandle: true,
                        backgroundColor: colorScheme.surface,
                        constraints: const BoxConstraints(maxWidth: 500),
                      );
                    },
                  ),
                ],
              ),
        body: body,
        floatingActionButton:
            (DynamicMaterialApp.isFullscreen &&
                !stows.editorToolbarShowInFullscreen.value)
            ? FloatingActionButton(
                shape: platform.isCupertino ? const CircleBorder() : null,
                onPressed: () {
                  DynamicMaterialApp.setFullscreen(false, updateSystem: true);
                },
                child: const Icon(Icons.fullscreen_exit),
              )
            : null,
      ),
    );
  }

  void snackBarNeedsToSaveBeforeExiting() {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(t.editor.needsToSaveBeforeExiting)));
  }

  Widget bottomSheet(BuildContext context) {
    final Brightness brightness = Theme.brightnessOf(context);
    final invert = stows.editorAutoInvert.value && brightness == .dark;
    final int currentPageIndex = this.currentPageIndex;

    return EditorBottomSheet(
      invert: invert,
      coreInfo: coreInfo,
      currentPageIndex: currentPageIndex,
      setBackgroundPattern: (pattern) => setState(() {
        if (coreInfo.readOnly) return;
        final previous = coreInfo.backgroundPattern;
        coreInfo.backgroundPattern = pattern;
        stows.lastBackgroundPattern.value = pattern;
        history.recordChange(
          HistoricBackgroundPatternChange(
            pageIndex: currentPageIndex,
            change: Change(previous: previous, current: pattern),
          ),
        );
        autosaveAfterDelay();
      }),
      setLineHeight: (lineHeight) => setState(() {
        if (coreInfo.readOnly) return;
        coreInfo.lineHeight = lineHeight;
        stows.lastLineHeight.value = lineHeight;
        autosaveAfterDelay();
      }),
      setLineThickness: (lineThickness) => setState(() {
        if (coreInfo.readOnly) return;
        coreInfo.lineThickness = lineThickness;
        stows.lastLineThickness.value = lineThickness;
        autosaveAfterDelay();
      }),
      removeBackgroundImage: () => setState(() {
        if (coreInfo.readOnly) return;

        final page = coreInfo.pages[currentPageIndex];
        if (page.backgroundImage == null) return;
        page.images.add(page.backgroundImage!);
        page.backgroundImage = null;

        autosaveAfterDelay();
      }),
      redrawImage: () => setState(() {}),
      clearPage: () {
        clearPage(currentPageIndex);
      },
      clearAllPages: clearAllPages,
      redrawAndSave: () => setState(() {
        if (coreInfo.readOnly) return;
        autosaveAfterDelay();
      }),
      pickPhotos: _pickPhotos,
      importPdf: importPdf,
      canRasterPdf: Editor.canRasterPdf,
      moveToFolder:
          (coreInfo.readOnly ||
              (coreInfo.filePath == Whiteboard.filePath && coreInfo.isEmpty))
          ? null
          : moveToFolder,
      getIsWatchingServer: () => _watchServerTimer?.isActive ?? false,
      setIsWatchingServer: (bool watch) {
        if (watch) {
          _watchServerTimer ??= Timer.periodic(
            const Duration(seconds: 5),
            (_) => _refreshCurrentNote(),
          );
          if (coreInfo.readOnlyReason != .watchingServer) {
            assert(coreInfo.readOnlyReason == null);
            coreInfo.readOnlyReason = .watchingServer;
            if (mounted) setState(() {});
          }
        } else {
          _watchServerTimer?.cancel();
          _watchServerTimer = null;
          if (coreInfo.readOnlyReason == .watchingServer) {
            coreInfo.readOnlyReason = null;
            if (mounted) setState(() {});
          }
        }
      },
    );
  }

  Widget pageBuilder(BuildContext context, int pageIndex) {
    final page = coreInfo.pages[pageIndex];
    final currentStroke = Pen.currentStroke?.pageIndex == pageIndex
        ? Pen.currentStroke
        : null;
    return Canvas(
      path: coreInfo.filePath,
      page: page,
      pageIndex: pageIndex,
      textEditing: currentTool == Tool.textEditing,
      coreInfo: coreInfo,
      currentStroke: currentStroke,
      currentStrokeDetectedShape:
          currentTool is ShapePen && currentStroke != null
          ? ShapePen.detectedShape
          : null,
      currentSelection: () {
        if (currentTool is! Select) return null;
        final selectResult = (currentTool as Select).selectResult;
        if (selectResult.pageIndex != pageIndex) return null;
        return selectResult;
      }(),
      setAsBackground: (EditorImage image) {
        if (page.backgroundImage != null) {
          // restore previous background image as normal image
          page.images.add(page.backgroundImage!);
        }
        page.images.remove(image);
        page.backgroundImage = image;

        CanvasImage.activeListener
            .notifyListenersPlease(); // un-select active image

        autosaveAfterDelay();
        setState(() {});
      },
      currentTool: currentTool,
      currentScale: _transformationController.value.approxScale,
    );
  }

  Widget pageManager(BuildContext context) {
    return EditorPageManager(
      coreInfo: coreInfo,
      currentPageIndex: currentPageIndex,
      redrawAndSave: () => setState(() {
        if (coreInfo.readOnly) return;
        autosaveAfterDelay();
      }),
      insertPageAfter: insertPageAfter,
      duplicatePage: (int pageIndex) => setState(() {
        if (coreInfo.readOnly) return;
        final page = coreInfo.pages[pageIndex];
        final newPage = page.copyWith(
          strokes: page.strokes
              .map((stroke) => stroke.copy()..pageIndex += 1)
              .toList(),
          images: page.images
              .map((image) => image.copy()..pageIndex += 1)
              .toList(),
          quill: QuillStruct(
            controller: flutter_quill.QuillController(
              document: flutter_quill.Document.fromDelta(
                page.quill.controller.document.toDelta(),
              ),
              selection: const TextSelection.collapsed(offset: 0),
            ),
            focusNode: FocusNode(debugLabel: 'Quill Focus Node'),
          ),
          backgroundImage: page.backgroundImage?.copy()?..pageIndex += 1,
        );
        coreInfo.pages.insert(pageIndex + 1, newPage);
        listenToQuillChanges(newPage.quill, pageIndex + 1);
        history.recordChange(
          HistoricPageInsert(pageIndex: pageIndex + 1, page: newPage),
        );
        autosaveAfterDelay();
      }),
      clearPage: clearPage,
      deletePage: (int pageIndex) => setState(() {
        if (coreInfo.readOnly) return;
        final page = coreInfo.pages.removeAt(pageIndex);
        createPage(pageIndex - 1);
        history.recordChange(
          HistoricPageDelete(pageIndex: pageIndex, page: page),
        );
        autosaveAfterDelay();
      }),
      transformationController: _transformationController,
    );
  }

  void insertPageAfter(int pageIndex) => setState(() {
    if (coreInfo.readOnly) return;
    final page = EditorPage();
    coreInfo.pages.insert(pageIndex + 1, page);
    listenToQuillChanges(page.quill, pageIndex + 1);
    history.recordChange(
      HistoricPageInsert(pageIndex: pageIndex + 1, page: page),
    );
    autosaveAfterDelay();
  });

  void clearPage(int pageIndex) {
    if (coreInfo.readOnly) return;
    final page = coreInfo.pages[pageIndex];
    setState(() {
      final removedStrokes = page.strokes.toList();
      final removedImages = page.images.toList();
      page.strokes.clear();
      page.images.clear();
      removeExcessPages();
      history.recordChange(
        HistoricDelete(strokes: removedStrokes, images: removedImages),
      );
      autosaveAfterDelay();
    });
  }

  void clearAllPages() {
    if (coreInfo.readOnly) return;
    setState(() {
      final removedStrokes = <Stroke>[];
      final removedImages = <EditorImage>[];
      for (final page in coreInfo.pages) {
        removedStrokes.addAll(page.strokes);
        removedImages.addAll(page.images);
        page.strokes.clear();
        page.images.clear();
      }
      removeExcessPages();
      history.recordChange(
        HistoricDelete(strokes: removedStrokes, images: removedImages),
      );
    });
    autosaveAfterDelay();
  }

  Future<void> showVersionTooNewDialog() async {
    final disableReadOnly =
        await showDialog(
          context: context,
          builder: (context) => AdaptiveAlertDialog(
            title: Text(t.editor.versionTooNew.title),
            content: Text(t.editor.versionTooNew.subtitle),
            actions: [
              CupertinoDialogAction(
                child: Text(t.common.cancel),
                onPressed: () => Navigator.pop(context, false),
              ),
              CupertinoDialogAction(
                child: Text(t.editor.versionTooNew.allowEditing),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ) ??
        false;

    if (!mounted) return;
    if (!disableReadOnly) return;

    if (coreInfo.readOnlyReason == .versionTooNew) {
      coreInfo.readOnlyReason = null;
      if (mounted) setState(() {});
    }
  }

  late int _lastCurrentPageIndex = coreInfo.initialPageIndex ?? 0;

  /// The index of the page that is currently centered on screen.
  int get currentPageIndex {
    if (!mounted) return _lastCurrentPageIndex;

    final screenWidth = MediaQuery.sizeOf(context).width;

    return _lastCurrentPageIndex = getPageIndexFromScrollPosition(
      scrollY: -scrollY,
      screenWidth: screenWidth,
      pages: coreInfo.pages,
    );
  }

  @visibleForTesting
  static int getPageIndexFromScrollPosition({
    required double scrollY,
    required double screenWidth,
    required List<EditorPage> pages,
  }) {
    for (int pageIndex = 0; pageIndex < pages.length; pageIndex++) {
      final bottomOfPage = CanvasGestureDetector.getTopOfPage(
        pageIndex: pageIndex + 1, // top of next page
        pages: pages,
        screenWidth: screenWidth,
      );

      if (scrollY < bottomOfPage) {
        return pageIndex;
      }
    }
    // below the last page
    return pages.length - 1;
  }

  @override
  void dispose() {
    unawaited(_cleanUpAsync());

    DynamicMaterialApp.removeFullscreenListener(_setState);

    _delayedSaveTimer?.cancel();
    _watchServerTimer?.cancel();
    _lastSeenPointerCountTimer?.cancel();

    _removeKeybindings();
    if (_stylusButtonToken != null) {
      StylusButtonService.instance.unregisterEditor(_stylusButtonToken!);
      _stylusButtonToken = null;
    }

    // manually save pen properties since the listeners don't fire if a property is changed
    stows.lastFountainPenOptions.notifyListeners();
    stows.lastBallpointPenOptions.notifyListeners();
    stows.lastHighlighterOptions.notifyListeners();
    stows.lastPencilOptions.notifyListeners();
    stows.lastShapePenOptions.notifyListeners();

    super.dispose();
  }

  Future<void> _cleanUpAsync() async {
    try {
      if (_renameTimer?.isActive ?? false) {
        _renameTimer!.cancel();
        await _renameFileNow();
        filenameTextEditingController.dispose();
      }
      await saveToFile();
    } finally {
      coreInfo.dispose();
    }
  }
}
