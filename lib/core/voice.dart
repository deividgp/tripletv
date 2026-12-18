import 'dart:io';

import 'package:flutter/services.dart';

/// Voice search with the system's speech recognizer (Android; Google's on
/// the Shield). Elsewhere it is not offered.
class Voice {
  static const _channel = MethodChannel('tripletv/voice');
  static bool? _available;

  static Future<bool> available() async {
    if (!Platform.isAndroid) return false;
    return _available ??= await _channel.invokeMethod<bool>('available').catchError((_) => false) ?? false;
  }

  /// One phrase, or null when nothing was said (or it was cancelled).
  static Future<String?> listen({String prompt = 'Di el título de una película, serie o canal'}) async {
    try {
      final t = await _channel.invokeMethod<String>('listen', prompt);
      return t == null || t.trim().isEmpty ? null : t.trim();
    } catch (_) {
      return null;
    }
  }
}
