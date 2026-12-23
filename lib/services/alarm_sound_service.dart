import 'dart:async';

import 'alarm_sound_service_stub.dart'
    if (dart.library.js_interop) 'alarm_sound_service_web.dart';

/// Platform-safe acoustic alert controller with silent visual fallback if audio
/// permissions or browser autoplay are unavailable.
class AlarmSoundService {
  /// Creates an [AlarmSoundService].
  AlarmSoundService({bool enabled = true}) : _enabled = enabled;

  final bool _enabled;
  Timer? _repeatTimer;
  bool _isPlaying = false;

  /// Whether an alarm tone sequence is currently active.
  bool get isPlaying => _isPlaying;

  /// Starts playing an audible warning tone (`isHigh` selects higher pitch).
  Future<void> startAlarm({required bool isHigh}) async {
    _repeatTimer?.cancel();
    _repeatTimer = null;
    if (!_enabled) {
      _isPlaying = true;
      return;
    }
    _isPlaying = true;
    await playPlatformAlarmBeep(isHigh: isHigh);
    _repeatTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_isPlaying) {
        unawaited(playPlatformAlarmBeep(isHigh: isHigh));
      }
    });
  }

  /// Stops any active audible alarm cleanly.
  Future<void> stopAlarm() async {
    _isPlaying = false;
    _repeatTimer?.cancel();
    _repeatTimer = null;
    if (_enabled) {
      await stopPlatformAlarmBeep();
    }
  }

  /// Disposes timers and platform audio handles.
  Future<void> dispose() async {
    await stopAlarm();
  }
}
