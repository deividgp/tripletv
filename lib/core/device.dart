import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// What the app runs on: a TV driven by the remote, a phone or tablet
/// driven by touch, or a computer (mouse and keyboard). Read once at start.
class Device {
  static const _display = MethodChannel('tripletv/display');
  static bool _tv = true;

  /// Asks Android whether this is a TV; on failure it stays a TV (how the
  /// app behaved before phones were supported).
  static Future<void> init() async {
    if (!Platform.isAndroid) return;
    try {
      _tv = await _display.invokeMethod<bool>('isTv') ?? true;
    } catch (_) {}
  }

  /// For tests and previews.
  @visibleForTesting
  static set tvForTesting(bool v) => _tv = v;

  /// An Android TV (remote, overscan, refresh-rate switching).
  static bool get isTv => Platform.isAndroid && _tv;

  /// An Android phone or tablet: touch first, system keyboard, portrait.
  static bool get touch => Platform.isAndroid && !_tv;

  /// Whether the focus is being moved with keys (remote, keyboard), so it is
  /// drawn and followed by scrolling. On a phone, after a touch, it is not:
  /// a ring on whatever was tapped, and the list jumping to it, only get in
  /// the way.
  static bool get focusVisible => !touch || FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  /// A phone's screen: narrow (held upright), or short (lying down, under
  /// 500 dp tall). Bottom bar, one column of categories, stacked pages.
  static bool compact(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width < 600 || (touch && size.height < 500);
  }
}
