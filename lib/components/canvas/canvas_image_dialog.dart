import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoDialogAction, CupertinoIcons;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/components/theming/adaptive_icon.dart';
import 'package:saber/components/theming/adaptive_switch.dart';
import 'package:saber/components/theming/saber_theme.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/native_image_processor.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';

class CanvasImageDialog extends StatefulWidget {
  const new({
    super.key,
    required this.filePath,
    required this.image,
    required this.redrawImage,
    required this.isBackground,
    required this.toggleAsBackground,
    this.singleRow = false,
  });

  final String filePath;
  final EditorImage image;
  final VoidCallback redrawImage;

  final bool isBackground;
  final VoidCallback? toggleAsBackground;

  final bool singleRow;

  @override
  State<CanvasImageDialog> createState() => _CanvasImageDialogState();
}

class _CanvasImageDialogState extends State<CanvasImageDialog> {
  void setInvertible([bool? value]) => setState(() {
    widget.image.invertible = value ?? !widget.image.invertible;
    widget.image.onMiscChange?.call();
    widget.redrawImage();
  });

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final children = <Widget>[
      MergeSemantics(
        child: _CanvasImageDialogItem(
          onTap: stows.editorAutoInvert.value ? setInvertible : null,
          title: t.editor.imageOptions.invertible,
          child: AdaptiveSwitch(
            value: widget.image.invertible,
            onChanged: stows.editorAutoInvert.value ? setInvertible : null,
            thumbIcon: WidgetStateProperty.all(
              widget.image.invertible
                  ? const Icon(Icons.invert_colors)
                  : const Icon(Icons.invert_colors_off),
            ),
          ),
        ),
      ),
      _CanvasImageDialogItem(
        onTap: () async {
          final filePathSanitized = widget.filePath.replaceAll(
            RegExp(r'[^a-zA-Z\d]'),
            '_',
          );
          final imageFileName =
              'image$filePathSanitized${widget.image.id}${widget.image.extension}';
          final Uint8List bytes;
          switch (widget.image) {
            case final PdfEditorImage image:
              bytes =
                  image.pdfBytes ??
                  await image.pdfFile?.readAsBytes() ??
                  (throw ArgumentError.value(
                    image,
                    'image',
                    'PDF image has no bytes or file',
                  ));
            case final SvgEditorImage image:
              bytes = switch (image.svgLoader) {
                (final SvgStringLoader loader) => utf8.encode(
                  loader.provideSvg(null),
                ),
                (final SvgFileLoader loader) => await loader.file.readAsBytes(),
                (_) => throw ArgumentError.value(
                  image.svgLoader,
                  'svgLoader',
                  'Unknown SVG loader type',
                ),
              };
            case final PngEditorImage image:
              if (image.imageProvider is MemoryImage) {
                bytes = (image.imageProvider as MemoryImage).bytes;
              } else if (image.imageProvider is FileImage) {
                bytes = await (image.imageProvider as FileImage).file
                    .readAsBytes();
              } else {
                throw ArgumentError.value(
                  image.imageProvider,
                  'imageProvider',
                  'Unknown image provider type',
                );
              }
          }
          if (!context.mounted) return;
          FileManager.exportFile(
            imageFileName,
            bytes,
            isImage: true,
            context: context,
          );
          Navigator.of(context).pop();
        },
        title: t.editor.imageOptions.download,
        child: const AdaptiveIcon(
          icon: Icons.download,
          cupertinoIcon: CupertinoIcons.arrow_down_circle_fill,
        ),
      ),
      _CanvasImageDialogItem(
        onTap: () {
          widget.toggleAsBackground?.call();
          Navigator.of(context).pop();
        },
        title: widget.isBackground
            ? t.editor.imageOptions.removeAsBackground
            : t.editor.imageOptions.setAsBackground,
        child: const AdaptiveIcon(
          icon: Icons.wallpaper,
          cupertinoIcon: CupertinoIcons.photo_fill_on_rectangle_fill,
        ),
      ),
      if (widget.image case final PngEditorImage pngImage)
        _CanvasImageDialogItem(
          onTap: () {
            final rootContext = Navigator.of(context).context;
            Navigator.of(context).pop();
            showDialog<void>(
              context: rootContext,
              builder: (_) => _ImageQualityDialog(
                image: pngImage,
                redrawImage: widget.redrawImage,
              ),
            );
          },
          title: 'Quality',
          child: const AdaptiveIcon(
            icon: Icons.tune,
            cupertinoIcon: CupertinoIcons.slider_horizontal_3,
          ),
        ),
      _CanvasImageDialogItem(
        onTap: () {
          widget.image.onDeleteImage?.call(widget.image);
          widget.redrawImage();
          Navigator.of(context).pop();
        },
        title: t.editor.imageOptions.delete,
        child: const AdaptiveIcon(
          icon: Icons.delete,
          cupertinoIcon: CupertinoIcons.trash_fill,
        ),
      ),
    ];

    final gridView = GridView.count(
      crossAxisCount: widget.singleRow ? children.length : 2,
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      shrinkWrap: true,
      children: children,
    );
    // issues with intrinsic sizes with each type of dialog
    if (platform.isCupertino) {
      final rows = widget.singleRow ? 1 : (children.length / 2).ceil();
      return AspectRatio(
        aspectRatio: widget.singleRow ? children.length / 1 : 2 / rows,
        child: gridView,
      );
    } else {
      return SizedBox(width: 250, child: SingleChildScrollView(child: gridView));
    }
  }
}

class _ImageQualityDialog extends StatefulWidget {
  const new({required this.image, required this.redrawImage});

  final PngEditorImage image;
  final VoidCallback redrawImage;

  @override
  State<_ImageQualityDialog> createState() => _ImageQualityDialogState();
}

class _ImageQualityDialogState extends State<_ImageQualityDialog> {
  int? _currentBytes;
  String? _currentFormat;
  double? _selectedMaxDim; // null = keep current resolution
  int? _selectedJpegQuality; // null = PNG
  var _userPickedFormat = false;
  var _processing = false;

  @override
  void initState() {
    super.initState();
    if (widget.image.hasCustomCompression) {
      _selectedJpegQuality = widget.image.lastAppliedJpegQuality;
      _userPickedFormat = true;
    } else {
      _selectedJpegQuality =
          widget.image.extension.toLowerCase() == '.png' ? null : 80;
    }
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    try {
      final bytes = await widget.image.readBytes();
      final detectedFormat = NativeImageProcessor.detectFormatLabel(bytes);
      if (mounted) {
        setState(() {
          _currentBytes = bytes.length;
          _currentFormat = detectedFormat;
          if (!_userPickedFormat) {
            _selectedJpegQuality = detectedFormat == 'PNG' ? null : 80;
          }
        });
      }
    } catch (_) {}
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _apply() async {
    if (_processing) return;
    setState(() => _processing = true);
    final beforeBytes = _currentBytes;
    try {
      final afterBytes = await widget.image.recompress(
        maxDimension: _selectedMaxDim,
        jpegQuality: _selectedJpegQuality,
      );
      widget.redrawImage();
      if (!mounted) return;
      Navigator.of(context).pop();
      if (afterBytes != null) {
        final summary = beforeBytes != null
            ? '${_formatBytes(beforeBytes)} → ${_formatBytes(afterBytes)}'
            : _formatBytes(afterBytes);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Image updated ($summary)')),
        );
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.image.naturalSize.width.round();
    final h = widget.image.naturalSize.height.round();
    final longest = math.max(w, h);
    final sizeText = _currentBytes != null ? _formatBytes(_currentBytes!) : '…';
    final formatSuffix = _currentFormat != null ? ' · $_currentFormat' : '';

    final dimOptions = <double?>[
      null,
      for (final d in const [2500.0, 2000.0, 1500.0, 1000.0])
        if (longest > d) d,
    ];

    const qualityOptions = <(int?, String)>[
      (90, 'JPEG 90%'),
      (80, 'JPEG 80%'),
      (65, 'JPEG 65%'),
      (null, 'PNG'),
    ];

    return AdaptiveAlertDialog(
      title: const Text('Image quality'),
      content: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .start,
        children: [
          Text('Current: $w × $h px$formatSuffix ($sizeText)'),
          const SizedBox(height: 12),
          const Text('Max dimension:', style: TextStyle(fontWeight: .w600)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final dim in dimOptions)
                ChoiceChip(
                  label: Text(dim == null ? 'Keep' : '${dim.round()} px'),
                  selected: _selectedMaxDim == dim,
                  onSelected: _processing
                      ? null
                      : (_) => setState(() => _selectedMaxDim = dim),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Text('Compression:', style: TextStyle(fontWeight: .w600)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (q, label) in qualityOptions)
                ChoiceChip(
                  label: Text(label),
                  selected: _selectedJpegQuality == q,
                  onSelected: _processing
                      ? null
                      : (_) => setState(() {
                          _selectedJpegQuality = q;
                          _userPickedFormat = true;
                        }),
                ),
            ],
          ),
          if (_processing) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: _processing ? null : () => Navigator.of(context).pop(),
          child: Text(t.common.cancel),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: _processing ? null : _apply,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

class _CanvasImageDialogItem extends StatelessWidget {
  const new({required this.onTap, required this.title, required this.child});

  final VoidCallback? onTap;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return Material(
      color: colorScheme.primary.withValues(alpha: 0.05),
      borderRadius: const .all(.circular(8)),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const .symmetric(horizontal: 8, vertical: 16),
          child: Column(
            children: [
              Expanded(child: child),
              Text(title, textAlign: .center),
            ],
          ),
        ),
      ),
    );
  }
}
