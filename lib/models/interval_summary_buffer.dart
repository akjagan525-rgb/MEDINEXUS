import 'dart:convert';

import '../config/app_config.dart';
import 'sensor_reading.dart';

/// Holds temporary in-memory sensor samples collected at 3-minute resolution
/// during an active History storage window (`30m`, `1h`, `1h30m`, or `2h`).
///
/// Intermediate samples are never written individually to SQLite; at the end of
/// the storage interval, [buildSummaryRecord] emits a single summary record
/// containing Latest (kept separate from Average), Average, Highest, Lowest,
/// Valid Sample Count, Start & End timestamps, and Source.
class IntervalAccumulator {
  SensorReading? _latestReading;
  double? _minValue;
  double? _maxValue;
  double _sum = 0.0;
  int _sampleCount = 0;
  int _missedCount = 0;
  DateTime? _windowStartedAt;
  DateTime? _nextSaveAt;

  /// Latest valid reading inside the current window, if any.
  SensorReading? get latestReading => _latestReading;

  /// Value of the latest valid reading inside the current window.
  double? get latestValue => _latestReading?.sensorValue;

  /// Lowest valid reading inside the current window, if any.
  double? get minValue => _minValue;

  /// Highest valid reading inside the current window, if any.
  double? get maxValue => _maxValue;

  /// Arithmetic mean of valid readings inside the current window.
  double? get averageValue =>
      _sampleCount > 0 ? (_sum / _sampleCount) : null;

  /// Number of valid samples accumulated so far.
  int get sampleCount => _sampleCount;

  /// Number of missing measurements observed in this window.
  int get missedCount => _missedCount;

  /// Start timestamp of the current storage window.
  DateTime? get windowStartedAt => _windowStartedAt;

  /// Timestamp when the current storage window is due to persist a summary.
  DateTime? get nextSaveAt => _nextSaveAt;

  /// Configures the start and end boundary timestamps of the storage window.
  void configureWindow({
    required DateTime startedAt,
    required DateTime nextSaveAt,
  }) {
    _windowStartedAt ??= startedAt;
    _nextSaveAt = nextSaveAt;
  }

  /// Updates only [nextSaveAt] (for example when the user changes the History
  /// storage interval setting while keeping already buffered readings).
  void rescheduleSaveAt(DateTime nextSaveAt) {
    _nextSaveAt = nextSaveAt;
  }

  /// Adds one valid reading into temporary memory.
  void addSample(SensorReading reading) {
    final val = reading.sensorValue;
    if (!val.isFinite) return;

    _windowStartedAt ??= reading.timestamp;
    _latestReading = reading;
    _sum += val;
    _sampleCount += 1;

    if (_minValue == null || val < _minValue!) {
      _minValue = val;
    }
    if (_maxValue == null || val > _maxValue!) {
      _maxValue = val;
    }
  }

  /// Records missing measurements without fabricating sample values.
  void markMissedSamples([int count = 1]) {
    if (count > 0) {
      _missedCount += count;
    }
  }

  /// Builds a single persisted History summary [SensorReading] preserving the
  /// actual latest reading (`sensorValue`) separately from `avgValue`, plus
  /// `minValue`, `maxValue`, `sampleCount`, `windowStartTimestamp` (start), and
  /// `timestamp` (end).
  ///
  /// Returns `null` if zero valid samples were collected in this window.
  SensorReading? buildSummaryRecord({
    required int storageIntervalSeconds,
    DateTime? savedAt,
  }) {
    final latest = _latestReading;
    final avg = averageValue;
    final minVal = _minValue;
    final maxVal = _maxValue;
    if (latest == null || avg == null || _sampleCount <= 0) {
      return null;
    }

    final endTs = savedAt ?? latest.timestamp;
    final startTs = _windowStartedAt ?? latest.timestamp;

    return SensorReading(
      sensorValue: latest.sensorValue,
      currentUa: latest.currentUa,
      timestamp: endTs,
      status: latest.status,
      isSimulated: latest.isSimulated,
      deviceId: latest.deviceId,
      deviceName: latest.deviceName,
      unit: latest.unit.isNotEmpty ? latest.unit : AppConfig.defaultRawUnit,
      isCalibrated: latest.isCalibrated,
      batteryPercent: latest.batteryPercent,
      avgValue: double.parse(avg.toStringAsFixed(3)),
      minValue: minVal != null ? double.parse(minVal.toStringAsFixed(3)) : null,
      maxValue: maxVal != null ? double.parse(maxVal.toStringAsFixed(3)) : null,
      sampleCount: _sampleCount,
      storageIntervalSeconds: storageIntervalSeconds,
      windowStartTimestamp: startTs,
    );
  }

  /// Serializes this in-progress window snapshot so temporary accumulated
  /// readings survive app restarts without polluting SQLite History.
  String toJsonString() {
    return jsonEncode(<String, Object?>{
      'latestReading': _latestReading?.toMap(),
      'minValue': _minValue,
      'maxValue': _maxValue,
      'sum': _sum,
      'sampleCount': _sampleCount,
      'missedCount': _missedCount,
      'windowStartedAtMs': _windowStartedAt?.millisecondsSinceEpoch,
      'nextSaveAtMs': _nextSaveAt?.millisecondsSinceEpoch,
    });
  }

  /// Restores a previously persisted in-progress window snapshot from JSON.
  bool restoreFromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      final map = decoded.map((k, v) => MapEntry(k.toString(), v));
      final latestRaw = map['latestReading'];
      if (latestRaw is Map) {
        _latestReading = SensorReading.fromMap(
          latestRaw.map((k, v) => MapEntry(k.toString(), v)),
        );
      } else {
        _latestReading = null;
      }
      _minValue = (map['minValue'] as num?)?.toDouble();
      _maxValue = (map['maxValue'] as num?)?.toDouble();
      _sum = (map['sum'] as num?)?.toDouble() ?? 0.0;
      _sampleCount = (map['sampleCount'] as num?)?.toInt() ?? 0;
      _missedCount = (map['missedCount'] as num?)?.toInt() ?? 0;
      final wsMs = (map['windowStartedAtMs'] as num?)?.toInt();
      final nsMs = (map['nextSaveAtMs'] as num?)?.toInt();
      _windowStartedAt =
          wsMs != null ? DateTime.fromMillisecondsSinceEpoch(wsMs) : null;
      _nextSaveAt =
          nsMs != null ? DateTime.fromMillisecondsSinceEpoch(nsMs) : null;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Clears buffered samples and optionally initializes the next storage window.
  void reset({
    DateTime? nextWindowStart,
    DateTime? nextSaveAt,
  }) {
    _latestReading = null;
    _minValue = null;
    _maxValue = null;
    _sum = 0.0;
    _sampleCount = 0;
    _missedCount = 0;
    _windowStartedAt = nextWindowStart;
    _nextSaveAt = nextSaveAt;
  }
}
