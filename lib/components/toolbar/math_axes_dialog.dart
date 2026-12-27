import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoDialogAction;
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/components/theming/adaptive_switch.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/coordinate_axes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:sbn/has_size.dart';

/// Compact crisp vector icon depicting Cartesian X/Y axes with arrowheads
/// for the editor toolbar.
class MathAxesIcon extends StatelessWidget {
  const new({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? ColorScheme.of(context).onSurface;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _MathAxesIconPainter(color)),
    );
  }
}

class _MathAxesIconPainter extends CustomPainter {
  const new(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.8
      ..strokeCap = .round
      ..strokeJoin = .round
      ..style = .stroke;

    final w = size.width;
    final h = size.height;
    final cx = w * 0.5;
    final cy = h * 0.54;
    final arrow = w * 0.16;

    // X axis + arrowhead
    canvas.drawLine(Offset(w * 0.08, cy), Offset(w * 0.92, cy), paint);
    canvas.drawLine(
      Offset(w * 0.92 - arrow, cy - arrow * 0.8),
      Offset(w * 0.92, cy),
      paint,
    );
    canvas.drawLine(
      Offset(w * 0.92 - arrow, cy + arrow * 0.8),
      Offset(w * 0.92, cy),
      paint,
    );

    // Y axis + arrowhead
    canvas.drawLine(Offset(cx, h * 0.92), Offset(cx, h * 0.08), paint);
    canvas.drawLine(
      Offset(cx - arrow * 0.8, h * 0.08 + arrow),
      Offset(cx, h * 0.08),
      paint,
    );
    canvas.drawLine(
      Offset(cx + arrow * 0.8, h * 0.08 + arrow),
      Offset(cx, h * 0.08),
      paint,
    );

    // Subtle ticks
    final tickPaint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..strokeCap = .round;
    for (final dx in [-w * 0.22, w * 0.22]) {
      canvas.drawLine(
        Offset(cx + dx, cy - h * 0.07),
        Offset(cx + dx, cy + h * 0.07),
        tickPaint,
      );
    }
    for (final dy in [-h * 0.22, h * 0.2]) {
      canvas.drawLine(
        Offset(cx - w * 0.07, cy + dy),
        Offset(cx + w * 0.07, cy + dy),
        tickPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_MathAxesIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Interactive dialog for configuring and inserting coordinate axes onto the
/// current page, with a live vector preview and remembered default stroke width.
class MathAxesDialog extends StatefulWidget {
  const new({super.key, required this.previewColor});

  final Color previewColor;

  static Future<CoordinateAxesConfig?> show(
    BuildContext context, {
    required Color previewColor,
  }) {
    return showDialog<CoordinateAxesConfig>(
      context: context,
      builder: (_) => MathAxesDialog(previewColor: previewColor),
    );
  }

  @override
  State<MathAxesDialog> createState() => _MathAxesDialogState();
}

class _MathAxesDialogState extends State<MathAxesDialog> {
  late AxesPreset _preset;
  late double _strokeWidth;
  late int _halfTicks;
  late int _labelStep;
  late bool _showNumbers;
  late bool _showTicks;

  static const _minTicks = 2;
  static const _maxTicks = 15;

  @override
  void initState() {
    super.initState();
    final savedPresetIdx = stows.mathAxesPreset.value.clamp(
      0,
      AxesPreset.values.length - 1,
    );
    _preset = AxesPreset.values[savedPresetIdx];
    _strokeWidth = stows.mathAxesStrokeWidth.value.clamp(1.5, 10.0);
    _halfTicks = stows.mathAxesHalfTicks.value.clamp(_minTicks, _maxTicks);
    _labelStep = stows.mathAxesLabelStep.value;
    if (!const [1, 2, 3, 5].contains(_labelStep)) _labelStep = 1;
    _showNumbers = stows.mathAxesShowNumbers.value;
    _showTicks = stows.mathAxesShowTicks.value;
  }

  CoordinateAxesConfig get _config => CoordinateAxesConfig(
    preset: _preset,
    strokeWidth: _strokeWidth,
    halfTicks: _halfTicks,
    labelStep: _labelStep,
    showNumbers: _showNumbers,
    showTicks: _showTicks,
  );

  void _saveDefaults() {
    stows.mathAxesPreset.value = _preset.index;
    stows.mathAxesStrokeWidth.value = _strokeWidth;
    stows.mathAxesHalfTicks.value = _halfTicks;
    stows.mathAxesLabelStep.value = _labelStep;
    stows.mathAxesShowNumbers.value = _showNumbers;
    stows.mathAxesShowTicks.value = _showTicks;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final isCzech = LocaleSettings.currentLocale == AppLocale.cs;

    final titleText = isCzech ? 'Souřadnicové osy' : 'Coordinate axes';
    final presetLabels = <(AxesPreset, String)>[
      (.cartesian, isCzech ? 'Osy X/Y' : 'X/Y axes'),
      (.firstQuadrant, isCzech ? '1. kvadrant' : '1st quadrant'),
      (.numberLine, isCzech ? 'Číselná osa' : 'Number line'),
    ];
    final ticksLabel = isCzech
        ? 'Počet dílků: $_halfTicks'
        : 'Ticks per axis: $_halfTicks';
    final labelStepText = isCzech ? 'Číslovat po' : 'Number every';
    final numbersLabel = isCzech
        ? 'S čísly (1, 2, 3… + x, y)'
        : 'With numbers (1, 2, 3… + x, y)';
    final showTicksLabel = isCzech ? 'Dílky (rysky)' : 'Tick marks';
    final widthLabel = isCzech
        ? 'Tloušťka pera: ${_strokeWidth.toStringAsFixed(1)} px'
        : 'Stroke width: ${_strokeWidth.toStringAsFixed(1)} px';
    final insertLabel = isCzech ? 'Vložit' : 'Insert';

    return AdaptiveAlertDialog(
      title: Text(titleText),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .start,
            children: [
              // Live vector preview using the exact same generator
              Container(
                height: 150,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: const .all(.circular(12)),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.25),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: const .all(.circular(12)),
                  child: CustomPaint(
                    painter: _AxesPreviewPainter(
                      config: _config,
                      color: widget.previewColor,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (preset, label) in presetLabels)
                    ChoiceChip(
                      label: Text(label),
                      selected: _preset == preset,
                      onSelected: (_) => setState(() => _preset = preset),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(ticksLabel, style: const TextStyle(fontWeight: .w600)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline, size: 22),
                    visualDensity: .compact,
                    onPressed: _halfTicks > _minTicks
                        ? () => setState(() => _halfTicks--)
                        : null,
                  ),
                  SizedBox(
                    width: 28,
                    child: Text(
                      '$_halfTicks',
                      textAlign: .center,
                      style: const TextStyle(fontWeight: .w600),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline, size: 22),
                    visualDensity: .compact,
                    onPressed: _halfTicks < _maxTicks
                        ? () => setState(() => _halfTicks++)
                        : null,
                  ),
                ],
              ),
              Slider(
                value: _halfTicks.toDouble(),
                min: _minTicks.toDouble(),
                max: _maxTicks.toDouble(),
                divisions: _maxTicks - _minTicks,
                onChanged: (v) => setState(() => _halfTicks = v.round()),
              ),
              Row(
                children: [
                  Expanded(child: Text(numbersLabel)),
                  AdaptiveSwitch(
                    value: _showNumbers,
                    onChanged: (v) => setState(() => _showNumbers = v),
                  ),
                ],
              ),
              if (_showNumbers)
                Padding(
                  padding: const .only(bottom: 6),
                  child: Row(
                    children: [
                      Text(
                        labelStepText,
                        style: const TextStyle(fontWeight: .w600),
                      ),
                      const Spacer(),
                      for (final step in const [1, 2, 3, 5]) ...[
                        const SizedBox(width: 4),
                        ChoiceChip(
                          label: Text('$step'),
                          selected: _labelStep == step,
                          onSelected: (_) => setState(() => _labelStep = step),
                          visualDensity: .compact,
                        ),
                      ],
                    ],
                  ),
                ),
              Row(
                children: [
                  Expanded(child: Text(showTicksLabel)),
                  AdaptiveSwitch(
                    value: _showTicks,
                    onChanged: (v) => setState(() => _showTicks = v),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(widthLabel, style: const TextStyle(fontWeight: .w600)),
              Slider(
                value: _strokeWidth,
                min: 1.5,
                max: 10.0,
                divisions: 17,
                onChanged: (v) => setState(() => _strokeWidth = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.common.cancel),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () {
            _saveDefaults();
            Navigator.of(context).pop(_config);
          },
          child: Text(insertLabel),
        ),
      ],
    );
  }
}

class _AxesPreviewPainter extends CustomPainter {
  const new({required this.config, required this.color});

  final CoordinateAxesConfig config;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 40.0;
    final strokes = CoordinateAxesGenerator.generate(
      config: config,
      origin: .zero,
      step: step,
      color: color,
      pageIndex: 0,
      page: const HasSize(Size(1000, 1000)),
    );
    if (strokes.isEmpty) return;

    Rect? bounds;
    for (final s in strokes) {
      final b = s.highQualityPath.getBounds();
      bounds = bounds == null ? b : bounds.expandToInclude(b);
    }
    if (bounds == null) return;

    final contentW = math.max(1.0, bounds.width);
    final contentH = math.max(1.0, bounds.height);
    const pad = 14.0;
    final scale = math.min(
      (size.width - pad * 2) / contentW,
      (size.height - pad * 2) / contentH,
    );

    canvas.save();
    canvas.translate(
      (size.width - contentW * scale) / 2 - bounds.left * scale,
      (size.height - contentH * scale) / 2 - bounds.top * scale,
    );
    canvas.scale(scale);

    final paint = Paint()..color = color;
    for (final Stroke stroke in strokes) {
      canvas.drawPath(stroke.highQualityPath, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AxesPreviewPainter oldDelegate) =>
      oldDelegate.config.preset != config.preset ||
      oldDelegate.config.strokeWidth != config.strokeWidth ||
      oldDelegate.config.halfTicks != config.halfTicks ||
      oldDelegate.config.labelStep != config.labelStep ||
      oldDelegate.config.showNumbers != config.showNumbers ||
      oldDelegate.config.showTicks != config.showTicks ||
      oldDelegate.color != color;
}
