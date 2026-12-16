import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:saber/data/prefs.dart';

class _StylusEditorHandler {
  const new({required this.onLowerButton, required this.onUpperButton});

  final VoidCallback onLowerButton;
  final VoidCallback onUpperButton;
}

/// Bridges native Android Xiaomi Focus/Smart Pen side button events
/// (dispatched from [MainActivity.dispatchKeyEvent]) to the active editor.
class StylusButtonService {
  new _();

  static final instance = StylusButtonService._();

  static const _channel = MethodChannel('com.adilhanney.saber/stylus_buttons');
  static final _log = Logger('StylusButtonService');

  var _initialized = false;
  final List<_StylusEditorHandler> _handlers = [];

  bool get _isSupported => !kIsWeb && Platform.isAndroid;

  void _ensureInitialized() {
    if (_initialized || !_isSupported) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onStylusKey') return;
      if (!stows.xiaomiStylusButtons.value) return;
      final handler = _handlers.isNotEmpty ? _handlers.last : null;
      if (handler == null) return;

      final args = call.arguments;
      final button = args is Map ? args['button'] as String? : null;
      switch (button) {
        case 'lower':
          handler.onLowerButton();
        case 'upper':
          handler.onUpperButton();
      }
    });

    stows.xiaomiStylusButtons.addListener(_syncNativeConfig);
  }

  Object registerEditor({
    required VoidCallback onLowerButton,
    required VoidCallback onUpperButton,
  }) {
    _ensureInitialized();
    final handler = _StylusEditorHandler(
      onLowerButton: onLowerButton,
      onUpperButton: onUpperButton,
    );
    _handlers.add(handler);
    _syncNativeConfig();
    return handler;
  }

  void unregisterEditor(Object token) {
    _handlers.remove(token);
    _syncNativeConfig();
  }

  void _syncNativeConfig() {
    if (!_isSupported) return;
    unawaited(
      _channel
          .invokeMethod<void>('setConfig', <String, Object>{
            'enabled': stows.xiaomiStylusButtons.value,
            'editorActive': _handlers.isNotEmpty,
          })
          .catchError((Object e, StackTrace st) {
            // Safe to ignore in unit tests where native channel is absent.
            _log.fine('Failed to sync stylus button config: $e');
          }),
    );
  }
}
