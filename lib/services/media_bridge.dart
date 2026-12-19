import 'dart:typed_data';
import 'package:flutter/services.dart';

class MediaBridge {
  static const MethodChannel _channel = MethodChannel('mastercut/media');

  static Future<Uint8List?> getVideoFrame(
    String videoPath, {
    required int timeMs,
    int maxWidth = 140,
  }) async {
    try {
      return await _channel.invokeMethod<Uint8List>('getVideoFrame', {
        'path': videoPath,
        'timeMs': timeMs,
        'maxWidth': maxWidth,
      });
    } catch (_) {
      return null;
    }
  }
}
