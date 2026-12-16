import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:logging/logging.dart';

class ProcessedImage {
  const new({required this.bytes, required this.width, required this.height});

  final Uint8List bytes;
  final int width;
  final int height;
}

/// Uses Android's native ImageDecoder/Bitmap.compress via MethodChannel when
/// available (10-100x faster than pure-Dart image codecs), with a Dart isolate
/// fallback for non-Android platforms and tests.
class NativeImageProcessor {
  static const _channel = MethodChannel('com.adilhanney.saber/image_processing');
  static final _log = Logger('NativeImageProcessor');

  static bool get _useAndroidNative => !kIsWeb && Platform.isAndroid;

  static Future<ProcessedImage?> processImage({
    required Uint8List bytes,
    required int? maxDimension,
    required int? jpegQuality,
  }) async {
    if (_useAndroidNative) {
      try {
        final response = await _channel.invokeMapMethod<String, dynamic>(
          'processImage',
          <String, Object?>{
            'bytes': bytes,
            'maxDimension': maxDimension,
            'jpegQuality': jpegQuality,
          },
        );
        if (response != null) {
          final outBytes = response['bytes'] as Uint8List?;
          final outWidth = response['width'] as int?;
          final outHeight = response['height'] as int?;
          if (outBytes != null && outWidth != null && outHeight != null) {
            return ProcessedImage(
              bytes: outBytes,
              width: outWidth,
              height: outHeight,
            );
          }
        }
      } on MissingPluginException {
        // Fallback for unit tests running without Android host.
      } catch (e, st) {
        _log.warning('Native image processing failed, falling back to Dart', e, st);
      }
    }

    return Isolate.run(() {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;

      img.Image processed = decoded;
      if (maxDimension != null && maxDimension > 0) {
        final longest = max(decoded.width, decoded.height);
        if (longest > maxDimension) {
          final scale = maxDimension / longest;
          processed = img.copyResize(
            decoded,
            width: max(1, (decoded.width * scale).round()),
            height: max(1, (decoded.height * scale).round()),
            interpolation: img.Interpolation.average,
          );
        }
      }

      final encoded = jpegQuality != null
          ? Uint8List.fromList(img.encodeJpg(processed, quality: jpegQuality))
          : Uint8List.fromList(img.encodePng(processed));
      return ProcessedImage(
        bytes: encoded,
        width: processed.width,
        height: processed.height,
      );
    });
  }

  /// Detects actual container format from file magic bytes rather than trusting
  /// the stored file extension.
  static String detectFormatLabel(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'PNG';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'JPEG';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'WebP';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return 'GIF';
    }
    return 'Image';
  }
}
