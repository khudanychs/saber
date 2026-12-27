import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:sbn/has_size.dart';

enum AxesPreset {
  /// Full 4-quadrant Cartesian X/Y axes centered at origin.
  cartesian,

  /// First-quadrant L-shaped axes (x >= 0, y >= 0).
  firstQuadrant,

  /// 1D horizontal number line.
  numberLine,
}

class CoordinateAxesConfig {
  const new({
    this.preset = .cartesian,
    this.strokeWidth = 4.0,
    this.halfTicks = 5,
    this.labelStep = 1,
    this.showNumbers = true,
    this.showTicks = true,
  });

  final AxesPreset preset;
  final double strokeWidth;

  /// Number of ticks per positive (and negative, where applicable) axis ray.
  final int halfTicks;

  /// Label every Nth tick (1 = every tick, 2 = every 2nd tick, etc.).
  final int labelStep;
  final bool showNumbers;
  final bool showTicks;
}

/// Generates coordinate axes, arrowheads, tick marks, and vector-stroke
/// numbers/labels as standard Saber [Stroke] objects so they remain 100%
/// `.sbn2`-compatible and work seamlessly with Lasso move/scale/recolor/undo.
abstract class CoordinateAxesGenerator {
  static List<Stroke> generate({
    required CoordinateAxesConfig config,
    required Offset origin,
    required double step,
    required Color color,
    required int pageIndex,
    required HasSize page,
  }) {
    final strokes = <Stroke>[];
    final safeStep = step.clamp(16.0, 100.0);
    final axisWidth = config.strokeWidth.clamp(1.5, 12.0);
    final tickWidth = (axisWidth * 0.72).clamp(1.2, 8.0);
    final labelWidth = (axisWidth * 0.62).clamp(1.2, 6.0);

    final tickCount = config.halfTicks.clamp(1, 20);
    final negX = config.preset == .firstQuadrant ? 0 : tickCount;
    final posX = tickCount;
    final negY = config.preset == .cartesian ? tickCount : 0;
    final posY = config.preset == .numberLine ? 0 : tickCount;

    final arrowOverhang = safeStep * 0.85;
    final tailOverhang = safeStep * 0.45;
    final arrowLen = safeStep * 0.36;
    final arrowHalfSpread = safeStep * 0.2;
    final tickHalf = safeStep * 0.14;

    Stroke makeLine(Offset a, Offset b, double width) {
      final stroke = Stroke(
        color: color,
        pressureEnabled: false,
        options: StrokeOptions(
          size: width,
          thinning: 0,
          smoothing: 0,
          streamline: 0,
          simulatePressure: false,
          isComplete: true,
        ),
        pageIndex: pageIndex,
        page: page,
        toolId: .ballpointPen,
      );
      stroke.addPoints([a, b, b]);
      return stroke;
    }

    Stroke makePolyline(List<Offset> pts, double width) {
      assert(pts.length >= 2);
      final stroke = Stroke(
        color: color,
        pressureEnabled: false,
        options: StrokeOptions(
          size: width,
          thinning: 0,
          smoothing: 0,
          streamline: 0,
          simulatePressure: false,
          isComplete: true,
        ),
        pageIndex: pageIndex,
        page: page,
        toolId: .ballpointPen,
      );
      stroke.addPoints([...pts, pts.last]);
      return stroke;
    }

    // Horizontal X axis
    final xStart = Offset(
      origin.dx - (negX > 0 ? negX * safeStep + tailOverhang : 0),
      origin.dy,
    );
    final xEnd = Offset(origin.dx + posX * safeStep + arrowOverhang, origin.dy);
    strokes.add(makeLine(xStart, xEnd, axisWidth));
    // +X arrowhead
    strokes.add(
      makeLine(
        xEnd + Offset(-arrowLen, -arrowHalfSpread),
        xEnd,
        axisWidth,
      ),
    );
    strokes.add(
      makeLine(
        xEnd + Offset(-arrowLen, arrowHalfSpread),
        xEnd,
        axisWidth,
      ),
    );

    // Vertical Y axis (canvas Y grows downward, mathematical +Y grows upward)
    Offset? yTop;
    if (config.preset != .numberLine) {
      final yBottom = Offset(
        origin.dx,
        origin.dy + (negY > 0 ? negY * safeStep + tailOverhang : 0),
      );
      yTop = Offset(origin.dx, origin.dy - posY * safeStep - arrowOverhang);
      strokes.add(makeLine(yBottom, yTop, axisWidth));
      // +Y arrowhead
      strokes.add(
        makeLine(
          yTop + Offset(-arrowHalfSpread, arrowLen),
          yTop,
          axisWidth,
        ),
      );
      strokes.add(
        makeLine(
          yTop + Offset(arrowHalfSpread, arrowLen),
          yTop,
          axisWidth,
        ),
      );
    }

    // Tick marks
    if (config.showTicks) {
      for (int i = -negX; i <= posX; i++) {
        if (i == 0 && config.preset != .numberLine) continue;
        final x = origin.dx + i * safeStep;
        strokes.add(
          makeLine(
            Offset(x, origin.dy - tickHalf),
            Offset(x, origin.dy + tickHalf),
            tickWidth,
          ),
        );
      }
      if (config.preset != .numberLine) {
        for (int j = -negY; j <= posY; j++) {
          if (j == 0) continue;
          final y = origin.dy - j * safeStep;
          strokes.add(
            makeLine(
              Offset(origin.dx - tickHalf, y),
              Offset(origin.dx + tickHalf, y),
              tickWidth,
            ),
          );
        }
      }
    }

    // Axis labels (x, y) and numeric tick labels
    if (config.showNumbers) {
      final digitHeight = (safeStep * 0.38).clamp(10.0, 22.0);
      final digitWidth = digitHeight * 0.56;
      final charGap = digitHeight * 0.22;

      void drawText(
        String text, {
        required Offset anchor,
        required double alignX, // 0=left, 0.5=center, 1=right
        required double alignY, // 0=top, 0.5=center, 1=bottom
      }) {
        if (text.isEmpty) return;
        final widths = <double>[
          for (int k = 0; k < text.length; k++)
            if (text[k] == '-') digitWidth * 0.72 else digitWidth,
        ];
        final totalW =
            widths.fold(0.0, (a, b) => a + b) + charGap * (text.length - 1);
        var cursorX = anchor.dx - totalW * alignX;
        final topY = anchor.dy - digitHeight * alignY;

        for (int k = 0; k < text.length; k++) {
          final ch = text[k];
          final w = widths[k];
          final glyph = _glyphs[ch];
          if (glyph != null) {
            for (final poly in glyph) {
              if (poly.length == 2) {
                strokes.add(
                  makeLine(
                    Offset(cursorX + poly[0].dx * w, topY + poly[0].dy * digitHeight),
                    Offset(cursorX + poly[1].dx * w, topY + poly[1].dy * digitHeight),
                    labelWidth,
                  ),
                );
              } else if (poly.length > 2) {
                strokes.add(
                  makePolyline([
                    for (final p in poly)
                      Offset(cursorX + p.dx * w, topY + p.dy * digitHeight),
                  ], labelWidth),
                );
              }
            }
          }
          cursorX += w + charGap;
        }
      }

      final labelStride = config.labelStep.clamp(1, 10);

      for (int i = -negX; i <= posX; i++) {
        if (i == 0 && config.preset != .numberLine) continue;
        if (i != 0 && i.abs() % labelStride != 0) continue;
        drawText(
          '$i',
          anchor: Offset(origin.dx + i * safeStep, origin.dy + tickHalf + safeStep * 0.16),
          alignX: 0.5,
          alignY: 0.0,
        );
      }

      if (config.preset != .numberLine) {
        for (int j = -negY; j <= posY; j++) {
          if (j == 0) continue;
          if (j.abs() % labelStride != 0) continue;
          drawText(
            '$j',
            anchor: Offset(origin.dx - tickHalf - safeStep * 0.18, origin.dy - j * safeStep),
            alignX: 1.0,
            alignY: 0.5,
          );
        }
        // Origin "0" tucked cleanly bottom-left of (0,0)
        drawText(
          '0',
          anchor: Offset(
            origin.dx - tickHalf - safeStep * 0.16,
            origin.dy + tickHalf + safeStep * 0.14,
          ),
          alignX: 1.0,
          alignY: 0.0,
        );
      }

      // Axis name 'x' under +X arrowhead
      drawText(
        'x',
        anchor: Offset(xEnd.dx - arrowLen * 0.25, xEnd.dy + arrowHalfSpread + safeStep * 0.18),
        alignX: 0.5,
        alignY: 0.0,
      );

      // Axis name 'y' to the left of +Y arrowhead
      if (yTop != null) {
        drawText(
          'y',
          anchor: Offset(yTop.dx - arrowHalfSpread - safeStep * 0.2, yTop.dy + arrowLen * 0.35),
          alignX: 1.0,
          alignY: 0.5,
        );
      }
    }

    return strokes;
  }

  /// Picks a tick spacing that aligns to [lineHeight] when the full axes fit
  /// comfortably on [pageSize], and scales down smoothly for high tick counts
  /// so newly inserted axes never overflow off the page.
  static double computeFittedStep({
    required CoordinateAxesConfig config,
    required Size pageSize,
    required double lineHeight,
  }) {
    final baseStep = lineHeight.clamp(20.0, 100.0);
    final tickCount = config.halfTicks.clamp(1, 20);
    final totalXUnits =
        (config.preset == .firstQuadrant ? tickCount : tickCount * 2) + 2.0;
    final totalYUnits = config.preset == .numberLine
        ? 2.0
        : (config.preset == .firstQuadrant ? tickCount : tickCount * 2) + 2.0;

    final maxStepX = (pageSize.width * 0.86) / totalXUnits;
    final maxStepY = (pageSize.height * 0.82) / totalYUnits;
    final fitted = math.min(baseStep, math.min(maxStepX, maxStepY));
    return fitted.clamp(16.0, 100.0);
  }

  /// Computes a clean origin inside [pageSize] centered around [viewCenterY],
  /// snapped to the page's [lineHeight] grid so ticks align with graph paper.
  static Offset computeSnappedOrigin({
    required CoordinateAxesConfig config,
    required Size pageSize,
    required double viewCenterY,
    required double lineHeight,
  }) {
    final step = lineHeight.clamp(20.0, 100.0);
    double snap(double v) => (v / step).round() * step;

    final clampedY = viewCenterY.clamp(
      pageSize.height * 0.18,
      pageSize.height * 0.82,
    );

    switch (config.preset) {
      case .cartesian:
      case .numberLine:
        return Offset(snap(pageSize.width / 2), snap(clampedY));
      case .firstQuadrant:
        final span = config.halfTicks.clamp(1, 20) * step;
        final desiredLeft = math.max(
          step * 2,
          (pageSize.width - span) / 2,
        );
        final desiredBottom = math.min(
          pageSize.height - step * 2,
          clampedY + span / 2,
        );
        return Offset(snap(desiredLeft), snap(desiredBottom));
    }
  }

  /// Minimalist single-stroke vector glyphs normalized to [0..1] x [0..1].
  static const _glyphs = <String, List<List<Offset>>>{
    '-': [
      [Offset(0.05, 0.52), Offset(0.95, 0.52)],
    ],
    '0': [
      [
        Offset(0.5, 0.0),
        Offset(0.85, 0.14),
        Offset(0.95, 0.5),
        Offset(0.85, 0.86),
        Offset(0.5, 1.0),
        Offset(0.15, 0.86),
        Offset(0.05, 0.5),
        Offset(0.15, 0.14),
        Offset(0.5, 0.0),
      ],
    ],
    '1': [
      [Offset(0.22, 0.24), Offset(0.55, 0.0), Offset(0.55, 1.0)],
      [Offset(0.2, 1.0), Offset(0.88, 1.0)],
    ],
    '2': [
      [
        Offset(0.1, 0.24),
        Offset(0.28, 0.04),
        Offset(0.68, 0.02),
        Offset(0.9, 0.2),
        Offset(0.86, 0.42),
        Offset(0.1, 1.0),
        Offset(0.94, 1.0),
      ],
    ],
    '3': [
      [
        Offset(0.12, 0.16),
        Offset(0.35, 0.0),
        Offset(0.74, 0.04),
        Offset(0.9, 0.22),
        Offset(0.78, 0.42),
        Offset(0.45, 0.48),
      ],
      [
        Offset(0.45, 0.48),
        Offset(0.82, 0.56),
        Offset(0.92, 0.78),
        Offset(0.74, 0.98),
        Offset(0.32, 1.0),
        Offset(0.1, 0.84),
      ],
    ],
    '4': [
      [Offset(0.74, 1.0), Offset(0.74, 0.0)],
      [Offset(0.74, 0.0), Offset(0.08, 0.68), Offset(0.95, 0.68)],
    ],
    '5': [
      [Offset(0.88, 0.0), Offset(0.18, 0.0), Offset(0.14, 0.44)],
      [
        Offset(0.14, 0.44),
        Offset(0.42, 0.36),
        Offset(0.76, 0.44),
        Offset(0.92, 0.68),
        Offset(0.76, 0.96),
        Offset(0.38, 1.0),
        Offset(0.1, 0.86),
      ],
    ],
    '6': [
      [
        Offset(0.82, 0.1),
        Offset(0.55, 0.0),
        Offset(0.22, 0.18),
        Offset(0.1, 0.56),
        Offset(0.18, 0.88),
        Offset(0.52, 1.0),
        Offset(0.84, 0.86),
        Offset(0.9, 0.62),
        Offset(0.72, 0.44),
        Offset(0.36, 0.44),
        Offset(0.12, 0.6),
      ],
    ],
    '7': [
      [Offset(0.08, 0.0), Offset(0.92, 0.0)],
      [Offset(0.92, 0.0), Offset(0.34, 1.0)],
    ],
    '8': [
      [
        Offset(0.5, 0.46),
        Offset(0.2, 0.36),
        Offset(0.16, 0.16),
        Offset(0.5, 0.0),
        Offset(0.84, 0.16),
        Offset(0.8, 0.36),
        Offset(0.5, 0.46),
        Offset(0.14, 0.6),
        Offset(0.12, 0.84),
        Offset(0.5, 1.0),
        Offset(0.88, 0.84),
        Offset(0.86, 0.6),
        Offset(0.5, 0.46),
      ],
    ],
    '9': [
      [
        Offset(0.88, 0.42),
        Offset(0.66, 0.56),
        Offset(0.3, 0.54),
        Offset(0.12, 0.34),
        Offset(0.2, 0.12),
        Offset(0.5, 0.0),
        Offset(0.82, 0.14),
        Offset(0.9, 0.48),
        Offset(0.76, 0.84),
        Offset(0.46, 1.0),
        Offset(0.18, 0.9),
      ],
    ],
    'x': [
      [Offset(0.1, 0.22), Offset(0.9, 0.98)],
      [Offset(0.9, 0.22), Offset(0.1, 0.98)],
    ],
    'y': [
      [Offset(0.1, 0.22), Offset(0.5, 0.68)],
      [Offset(0.9, 0.22), Offset(0.26, 1.12)],
    ],
  };
}
