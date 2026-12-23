import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridges Dart 1-hour BLE scheduling to Android's Foreground Service &
/// `AlarmManager` wakeups while remaining a safe no-op on Web and tests.
class HourlyBackgroundService {
  /// Creates an [HourlyBackgroundService].
  HourlyBackgroundService({bool enabled = true}) : _enabled = enabled;

  static const MethodChannel _channel =
      MethodChannel('com.microglu.microglu_app/hourly_scheduler');

  final bool _enabled;
  VoidCallback? _onWakeup;

  bool get _isAndroidSupported =>
      _enabled && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Registers handler invoked when Android `AlarmManager` fires at the 1-hour mark.
  void attachWakeupHandler(VoidCallback onWakeup) {
    _onWakeup = onWakeup;
    if (!_isAndroidSupported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onHourlyWakeup') {
        _onWakeup?.call();
      }
    });
  }

  /// Starts the `connectedDevice` Android Foreground Service while BLE is active.
  Future<void> startForegroundMonitoring() async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<bool>('startForeground');
    } catch (_) {}
  }

  /// Schedules a Doze-safe 1-hour wakeup alarm at [nextCollectionAt].
  Future<void> scheduleNextAlarm(DateTime nextCollectionAt) async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<bool>(
        'scheduleAlarm',
        <String, Object?>{
          'triggerAtMillis': nextCollectionAt.millisecondsSinceEpoch,
        },
      );
    } catch (_) {}
  }

  /// Stops foreground service and cancels pending Android alarms cleanly.
  Future<void> stopScheduler() async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<bool>('stopScheduler');
    } catch (_) {}
  }

  void dispose() {
    _onWakeup = null;
    if (_isAndroidSupported) {
      _channel.setMethodCallHandler(null);
    }
  }
}
