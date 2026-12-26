// GLITCH: X11 child-window embed for the external mpv (XWayland, GDK_BACKEND=x11).
//
// The Linux runner hosts a hidden GtkDrawingArea above the Flutter view and
// exposes its X11 window ID through the `glitch/x11_embed` method channel.
// Dart launches `mpv --wid=<xid> --gpu-api=vulkan --gpu-context=x11vk`, which
// creates a Vulkan swapchain inside the Flutter window so MAKO frame
// generation can attach to it. On native Wayland (or non-X11 builds) the
// channel reports unavailable and the caller uses the built-in player.
import 'dart:io';

import 'package:flutter/services.dart';

abstract final class X11EmbedGlitch {
  static const MethodChannel channel = MethodChannel('glitch/x11_embed');

  // A Vulkan engine owns presentation, even on XWayland. Never stack mpv.
  static bool allowsEmbed(Map<String, String> env) =>
      env['MANGAYOMI_X11_EMBED'] != '0' &&
      env['FLUTTER_LINUX_RENDERER']?.toLowerCase() != 'vulkan';

  static bool get _x11Candidate =>
      Platform.isLinux && allowsEmbed(Platform.environment);

  static int _px(double value, int min, int max) {
    final rounded = value.round();
    if (rounded < min) return min;
    if (rounded > max) return max;
    return rounded;
  }

  /// True when the runner's GTK display is X11 and can hand out a child XID.
  static Future<bool> isAvailable() async {
    if (!_x11Candidate) return false;
    try {
      return await channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Shows the X11 area at the logical view rect and returns its XID, or null
  /// when the embed area is unavailable (Wayland backend, non-Linux, error).
  static Future<int?> show({
    required double x,
    required double y,
    required double width,
    required double height,
  }) async {
    if (!_x11Candidate) return null;
    try {
      return await channel.invokeMethod<int>('show', <String, int>{
        'x': _px(x, 0, 32768),
        'y': _px(y, 0, 32768),
        'width': _px(width, 1, 32768),
        'height': _px(height, 1, 32768),
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Moves/resizes the embed area after a layout change.
  static Future<bool> updateRect({
    required double x,
    required double y,
    required double width,
    required double height,
  }) async {
    if (!_x11Candidate) return false;
    try {
      return await channel.invokeMethod<bool>('updateRect', <String, int>{
            'x': _px(x, 0, 32768),
            'y': _px(y, 0, 32768),
            'width': _px(width, 1, 32768),
            'height': _px(height, 1, 32768),
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Hides the embed area (the caller kills the mpv process itself).
  static Future<void> hide() async {
    if (!Platform.isLinux) return;
    try {
      await channel.invokeMethod<bool>('hide');
    } on MissingPluginException {
      // Build without X11 embed support.
    } on PlatformException {
      // Nothing to hide.
    }
  }
}
