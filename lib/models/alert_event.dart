/// Severity level of a persisted threshold alert event.
enum AlertSeverity {
  high('HIGH READING DETECTED', 'HIGH'),
  low('LOW READING DETECTED', 'LOW');

  const AlertSeverity(this.headline, this.shortLabel);

  /// User-facing alert banner headline.
  final String headline;

  /// Concise table badge text.
  final String shortLabel;
}

/// Persisted high/low reading alert event for the MicroGlu Alert History log.
class AlertEvent {
  /// Creates an [AlertEvent].
  const AlertEvent({
    this.id,
    required this.severity,
    required this.readingValue,
    required this.limitValue,
    required this.unit,
    required this.source,
    required this.timestamp,
    this.acknowledged = false,
    this.isTest = false,
  });

  /// SQLite primary key, or `null` before persistence.
  final int? id;

  /// High or low threshold breach.
  final AlertSeverity severity;

  /// Recorded reading value that triggered the alert.
  final double readingValue;

  /// Configured lower or upper limit that was crossed.
  final double limitValue;

  /// Sensor reading unit (same unit as reading).
  final String unit;

  /// Reading provenance (`OLD DATA`, `MANUAL`, or `BLE HARDWARE`).
  final String source;

  /// Timestamp of the reading or test alarm trigger.
  final DateTime timestamp;

  /// Whether the user acknowledged this alert.
  final bool acknowledged;

  /// Whether triggered by the **Test Alarm** button rather than a live reading.
  final bool isTest;

  /// Human-readable alert headline (`HIGH READING DETECTED` / `LOW READING DETECTED`).
  String get headline =>
      isTest ? '${severity.headline} (TEST ALARM)' : severity.headline;

  /// Limit comparison label (`Upper Limit` vs `Lower Limit`).
  String get limitLabel =>
      severity == AlertSeverity.high ? 'Upper Limit' : 'Lower Limit';

  /// Returns a copy with updated optional fields.
  AlertEvent copyWith({
    int? id,
    AlertSeverity? severity,
    double? readingValue,
    double? limitValue,
    String? unit,
    String? source,
    DateTime? timestamp,
    bool? acknowledged,
    bool? isTest,
  }) {
    return AlertEvent(
      id: id ?? this.id,
      severity: severity ?? this.severity,
      readingValue: readingValue ?? this.readingValue,
      limitValue: limitValue ?? this.limitValue,
      unit: unit ?? this.unit,
      source: source ?? this.source,
      timestamp: timestamp ?? this.timestamp,
      acknowledged: acknowledged ?? this.acknowledged,
      isTest: isTest ?? this.isTest,
    );
  }

  /// Serializes this event into a SQLite row map.
  Map<String, Object?> toMap() {
    return {
      if (id != null) 'id': id,
      'severity': severity.name,
      'reading_value': readingValue,
      'limit_value': limitValue,
      'unit': unit,
      'source': source,
      'timestamp_ms': timestamp.millisecondsSinceEpoch,
      'acknowledged': acknowledged ? 1 : 0,
      'is_test': isTest ? 1 : 0,
    };
  }

  /// Reconstructs an [AlertEvent] from SQLite or JSON storage.
  factory AlertEvent.fromMap(Map<String, Object?> map) {
    final rawSev = (map['severity'] as String?) ?? 'high';
    final severity = rawSev == 'low' ? AlertSeverity.low : AlertSeverity.high;
    final tsMs = (map['timestamp_ms'] as num?)?.toInt();
    return AlertEvent(
      id: (map['id'] as num?)?.toInt(),
      severity: severity,
      readingValue: (map['reading_value'] as num).toDouble(),
      limitValue: (map['limit_value'] as num).toDouble(),
      unit: (map['unit'] as String?) ?? 'sensor units',
      source: (map['source'] as String?) ?? 'BLE HARDWARE',
      timestamp: tsMs != null
          ? DateTime.fromMillisecondsSinceEpoch(tsMs)
          : DateTime.now(),
      acknowledged: ((map['acknowledged'] as num?)?.toInt() ?? 0) == 1,
      isTest: ((map['is_test'] as num?)?.toInt() ?? 0) == 1,
    );
  }
}
