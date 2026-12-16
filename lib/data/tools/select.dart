import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:sbn/tool_id.dart';

class Select extends Tool {
  new _();

  static final _currentSelect = Select._();
  static Select get currentSelect => _currentSelect;

  /// The minimum ratio of points inside a stroke or image
  /// for it to be selected.
  static const minPercentInside = 0.7;

  var selectResult = SelectResult(
    pageIndex: -1,
    strokes: const [],
    images: const [],
    path: Path(),
    pageIndexStart: null,
  );
  var doneSelecting = false;

  @override
  ToolId get toolId => .select;

  void unselect() {
    doneSelecting = false;
    selectResult.pageIndex = -1;
  }

  Color? getDominantStrokeColor() {
    if (!doneSelecting) return null;
    if (selectResult.strokes.isEmpty) return null;

    final colorDistribution = <Color, int>{};
    for (final stroke in selectResult.strokes) {
      colorDistribution.update(
        stroke.color,
        (value) => value + stroke.length,
        ifAbsent: () => stroke.length,
      );
    }
    assert(colorDistribution.isNotEmpty);

    return colorDistribution.entries.reduce((a, b) {
      return a.value > b.value ? a : b;
    }).key;
  }

  void onDragStart(Offset position, int pageIndex) {
    doneSelecting = false;
    selectResult = SelectResult(
      pageIndex: pageIndex,
      strokes: [],
      images: [],
      path: Path(),
      pageIndexStart: pageIndex,
    );
    selectResult.path.moveTo(position.dx, position.dy);
    onDragUpdate(position);
  }

  void onDragUpdate(Offset position) {
    selectResult.path.lineTo(position.dx, position.dy);
  }

  /// Adds the indices of any [strokes] that are inside the selection area
  /// to [selectResult.indices].
  void onDragEnd(List<Stroke> strokes, List<EditorImage> images) {
    selectResult.path.close();
    doneSelecting = true;

    for (int i = 0; i < strokes.length; i++) {
      final stroke = strokes[i];
      final percentInside = polygonPercentInside(
        selectResult.path,
        stroke.lowQualityPolygon,
      );
      if (percentInside > minPercentInside) {
        selectResult.strokes.add(stroke);
      }
    }

    // Only include images in a lasso selection when no strokes were selected.
    // Otherwise annotating over an image and lassoing handwritten text would
    // unintentionally grab the image underneath.
    if (selectResult.strokes.isEmpty) {
      for (int i = 0; i < images.length; i++) {
        final image = images[i];
        final percentInside = rectPercentInside(
          selectResult.path,
          image.dstRect,
        );
        if (percentInside >= minPercentInside) {
          selectResult.images.add(image);
        }
      }
    }
  }

  static double rectPercentInside(Path selection, Rect rect) {
    const int gridSize = 5;
    final gridCellWidth = rect.width / (gridSize - 1);
    final gridCellHeight = rect.height / (gridSize - 1);

    int pointsInside = 0;
    for (int x = 0; x < gridSize; x++) {
      for (int y = 0; y < gridSize; y++) {
        if (selection.contains(
          Offset(rect.left + gridCellWidth * x, rect.top + gridCellHeight * y),
        )) {
          pointsInside++;
        }
      }
    }

    // times 1.25 because the grid is not very accurate
    return pointsInside / (gridSize * gridSize) * 1.25;
  }

  static double polygonPercentInside(Path selection, List<Offset> polygon) {
    int pointsInside = 0;
    for (final point in polygon) {
      if (selection.contains(point)) {
        pointsInside++;
      }
    }
    return pointsInside / polygon.length;
  }
}

class SelectResult {
  int pageIndex;
  final List<Stroke> strokes;
  final List<EditorImage> images;
  Path path;
  int? pageIndexStart;

  new({
    required this.pageIndex,
    required this.strokes,
    required this.images,
    required this.path,
    required this.pageIndexStart,
  });

  bool get isEmpty {
    return strokes.isEmpty && images.isEmpty;
  }

  /// Tight bounding box around all selected strokes and images (with padding
  /// for ergonomic touch/stylus handles), or null if selection is empty.
  Rect? get contentBounds {
    if (isEmpty) return null;

    double minX = double.infinity;
    double minY = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;

    void includeRect(Rect r) {
      if (r.left < minX) minX = r.left;
      if (r.top < minY) minY = r.top;
      if (r.right > maxX) maxX = r.right;
      if (r.bottom > maxY) maxY = r.bottom;
    }

    for (final stroke in strokes) {
      final halfW = stroke.options.size / 2;
      if (stroke is CircleStroke) {
        includeRect(
          Rect.fromCircle(center: stroke.center, radius: stroke.radius + halfW),
        );
      } else if (stroke is RectangleStroke) {
        includeRect(stroke.rect.inflate(halfW));
      } else {
        for (final pt in stroke.lowQualityPolygon) {
          if (pt.dx - halfW < minX) minX = pt.dx - halfW;
          if (pt.dy - halfW < minY) minY = pt.dy - halfW;
          if (pt.dx + halfW > maxX) maxX = pt.dx + halfW;
          if (pt.dy + halfW > maxY) maxY = pt.dy + halfW;
        }
      }
    }

    for (final image in images) {
      includeRect(image.dstRect);
    }

    if (!minX.isFinite || !minY.isFinite || !maxX.isFinite || !maxY.isFinite) {
      return null;
    }

    const padding = 12.0;
    return Rect.fromLTRB(
      minX - padding,
      minY - padding,
      maxX + padding,
      maxY + padding,
    );
  }

  static Rect scaleRect(Rect rect, double factor, Offset pivot) {
    return Rect.fromLTRB(
      pivot.dx + (rect.left - pivot.dx) * factor,
      pivot.dy + (rect.top - pivot.dy) * factor,
      pivot.dx + (rect.right - pivot.dx) * factor,
      pivot.dy + (rect.bottom - pivot.dy) * factor,
    );
  }

  static Path scalePath(Path path, double factor, Offset pivot) {
    final matrix = Matrix4.identity()
      ..translateByDouble(pivot.dx, pivot.dy, 0, 1)
      ..scaleByDouble(factor, factor, 1, 1)
      ..translateByDouble(-pivot.dx, -pivot.dy, 0, 1);
    return path.transform(matrix.storage);
  }

  /// Scale-compensated visual radius of the bottom-right resize handle.
  static double resizeHandleRadius(double canvasScale) =>
      (16.0 / math.max(canvasScale, 0.35)).clamp(9.0, 30.0);

  /// Generous hit-test radius for grabbing the resize handle with a stylus.
  static double resizeHandleHitRadius(double canvasScale) =>
      (32.0 / math.max(canvasScale, 0.35)).clamp(20.0, 56.0);

  SelectResult copyWith({
    int? pageIndex,
    List<Stroke>? strokes,
    List<EditorImage>? images,
    Path? path,
    int? pageIndexStart,
  }) {
    return SelectResult(
      pageIndex: pageIndex ?? this.pageIndex,
      strokes: strokes ?? this.strokes,
      images: images ?? this.images,
      path: path ?? this.path,
      pageIndexStart: pageIndexStart ?? this.pageIndexStart,
    );
  }
}
