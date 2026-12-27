import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/tools/coordinate_axes.dart';
import 'package:saber/data/tools/select.dart';
import 'package:sbn/has_size.dart';

void main() {
  const page = HasSize(Size(1000, 1400));

  group('CoordinateAxesGenerator', () {
    for (final preset in AxesPreset.values) {
      test('generates valid strokes for ${preset.name} with and without numbers', () {
        final withoutNumbers = CoordinateAxesGenerator.generate(
          config: CoordinateAxesConfig(
            preset: preset,
            strokeWidth: 4.5,
            halfTicks: 5,
            showNumbers: false,
          ),
          origin: const Offset(500, 700),
          step: 40,
          color: Colors.blue,
          pageIndex: 0,
          page: page,
        );
        final withNumbers = CoordinateAxesGenerator.generate(
          config: CoordinateAxesConfig(
            preset: preset,
            strokeWidth: 4.5,
            halfTicks: 5,
            showNumbers: true,
          ),
          origin: const Offset(500, 700),
          step: 40,
          color: Colors.blue,
          pageIndex: 0,
          page: page,
        );

        expect(withoutNumbers, isNotEmpty);
        expect(withNumbers.length, greaterThan(withoutNumbers.length));

        for (final stroke in withNumbers) {
          expect(stroke.isEmpty, isFalse);
          expect(stroke.color, Colors.blue);
          expect(stroke.points.every((p) => p.isFinite), isTrue);
        }
      });
    }

    test('round-trips through sbn2 JSON and scales cleanly via Lasso', () {
      final strokes = CoordinateAxesGenerator.generate(
        config: const CoordinateAxesConfig(
          preset: .cartesian,
          strokeWidth: 4.0,
          halfTicks: 3,
          showNumbers: true,
        ),
        origin: const Offset(480, 600),
        step: 40,
        color: Colors.black,
        pageIndex: 0,
        page: page,
      );

      // Verify sbn2 serialization round-trip
      for (final stroke in strokes) {
        final json = stroke.toJson();
        final restored = Stroke.fromJson(
          json,
          fileVersion: 19,
          pageIndex: 0,
          page: page,
        );
        expect(restored.length, stroke.length);
        expect(restored.options.size, closeTo(stroke.options.size, 0.01));
      }

      // Verify Lasso bounds & uniform scaling
      final selectResult = SelectResult(
        pageIndex: 0,
        strokes: strokes,
        images: const [],
        path: Path(),
        pageIndexStart: 0,
      );
      final beforeBounds = selectResult.contentBounds!;
      expect(beforeBounds.width, greaterThan(200));
      expect(beforeBounds.height, greaterThan(200));

      for (final s in strokes) {
        s.scale(1.5, beforeBounds.topLeft);
      }
      final afterBounds = selectResult.contentBounds!;
      expect(afterBounds.width, greaterThan(beforeBounds.width * 1.4));
      expect(afterBounds.height, greaterThan(beforeBounds.height * 1.4));
    });

    test('firstQuadrant uses exact tick count and labelStep skips labels', () {
      // 2 axes + 4 arrowhead segments + 5 x-ticks + 5 y-ticks = 16 strokes
      final firstQuadNoNumbers = CoordinateAxesGenerator.generate(
        config: const CoordinateAxesConfig(
          preset: .firstQuadrant,
          halfTicks: 5,
          showNumbers: false,
          showTicks: true,
        ),
        origin: const Offset(200, 800),
        step: 40,
        color: Colors.black,
        pageIndex: 0,
        page: page,
      );
      expect(firstQuadNoNumbers.length, 16);

      final step1 = CoordinateAxesGenerator.generate(
        config: const CoordinateAxesConfig(
          preset: .cartesian,
          halfTicks: 6,
          labelStep: 1,
          showNumbers: true,
        ),
        origin: const Offset(500, 700),
        step: 40,
        color: Colors.black,
        pageIndex: 0,
        page: page,
      );
      final step2 = CoordinateAxesGenerator.generate(
        config: const CoordinateAxesConfig(
          preset: .cartesian,
          halfTicks: 6,
          labelStep: 2,
          showNumbers: true,
        ),
        origin: const Offset(500, 700),
        step: 40,
        color: Colors.black,
        pageIndex: 0,
        page: page,
      );
      final step3 = CoordinateAxesGenerator.generate(
        config: const CoordinateAxesConfig(
          preset: .cartesian,
          halfTicks: 6,
          labelStep: 3,
          showNumbers: true,
        ),
        origin: const Offset(500, 700),
        step: 40,
        color: Colors.black,
        pageIndex: 0,
        page: page,
      );

      expect(step2.length, lessThan(step1.length));
      expect(step3.length, lessThan(step2.length));
    });

    test('computeFittedStep keeps lineHeight when small and fits large axes on page', () {
      const pageSize = Size(1000, 1400);
      final smallStep = CoordinateAxesGenerator.computeFittedStep(
        config: const CoordinateAxesConfig(preset: .cartesian, halfTicks: 5),
        pageSize: pageSize,
        lineHeight: 40,
      );
      expect(smallStep, 40);

      const largeConfig = CoordinateAxesConfig(preset: .cartesian, halfTicks: 15);
      final largeStep = CoordinateAxesGenerator.computeFittedStep(
        config: largeConfig,
        pageSize: pageSize,
        lineHeight: 40,
      );
      expect(largeStep, lessThan(40));

      final origin = CoordinateAxesGenerator.computeSnappedOrigin(
        config: largeConfig,
        pageSize: pageSize,
        viewCenterY: 700,
        lineHeight: largeStep,
      );
      final strokes = CoordinateAxesGenerator.generate(
        config: largeConfig,
        origin: origin,
        step: largeStep,
        color: Colors.black,
        pageIndex: 0,
        page: page,
      );
      final bounds = SelectResult(
        pageIndex: 0,
        strokes: strokes,
        images: const [],
        path: Path(),
        pageIndexStart: 0,
      ).contentBounds!;
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(pageSize.width));
    });

    test('snaps origin to page grid lineHeight', () {
      final origin = CoordinateAxesGenerator.computeSnappedOrigin(
        config: const CoordinateAxesConfig(preset: .cartesian),
        pageSize: const Size(1000, 1400),
        viewCenterY: 617,
        lineHeight: 40,
      );
      expect(origin.dx % 40, 0);
      expect(origin.dy % 40, 0);
    });
  });
}
