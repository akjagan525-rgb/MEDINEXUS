import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel _alarmChannel =
    MethodChannel('com.microglu.microglu_app/alarm');

/// Triggers a native Android alarm tone when running in the Android APK.
Future<void> playPlatformAlarmBeep({required bool isHigh}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await _alarmChannel.invokeMethod<void>(
      'playBeep',
      <String, Object?>{'isHigh': isHigh},
    );
  } catch (_) {
    // Visual alerts remain active even if audio permission or hardware fails.
  }
}

/// Stops native Android alarm tone playback cleanly.
Future<void> stopPlatformAlarmBeep() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await _alarmChannel.invokeMethod<void>('stopBeep');
  } catch (_) {}
}
