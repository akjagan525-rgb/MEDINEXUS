/// Represents a missed 1-hour scheduled BLE hardware reading interval.
class MissedIntervalRecord {
  /// Creates a [MissedIntervalRecord].
  const MissedIntervalRecord({
    this.id,
    required this.scheduledAt,
    required this.recordedAt,
    required this.reason,
  });

  /// SQLite primary key (`null` prior to persistence).
  final int? id;

  /// Timestamp when the 1-hour hardware reading was expected.
  final DateTime scheduledAt;

  /// Local timestamp when the missed interval was logged.
  final DateTime recordedAt;

  /// Human-readable reason (e.g. Bluetooth disconnected).
  final String reason;

  /// Returns a copy with updated optional fields.
  MissedIntervalRecord copyWith({
    int? id,
    DateTime? scheduledAt,
    DateTime? recordedAt,
    String? reason,
  }) {
    return MissedIntervalRecord(
      id: id ?? this.id,
      scheduledAt: scheduledAt ?? this.scheduledAt,
      recordedAt: recordedAt ?? this.recordedAt,
      reason: reason ?? this.reason,
    );
  }

  /// Serializes into a SQLite / JSON map.
  Map<String, Object?> toMap() {
    return <String, Object?>{
      if (id != null) 'id': id,
      'scheduled_ms': scheduledAt.millisecondsSinceEpoch,
      'recorded_ms': recordedAt.millisecondsSinceEpoch,
      'reason': reason,
    };
  }

  /// Deserializes from a SQLite / JSON map.
  factory MissedIntervalRecord.fromMap(Map<String, Object?> map) {
    final schedMs = (map['scheduled_ms'] as num?)?.toInt();
    final recMs = (map['recorded_ms'] as num?)?.toInt();
    return MissedIntervalRecord(
      id: (map['id'] as num?)?.toInt(),
      scheduledAt: schedMs != null
          ? DateTime.fromMillisecondsSinceEpoch(schedMs)
          : DateTime.now(),
      recordedAt: recMs != null
          ? DateTime.fromMillisecondsSinceEpoch(recMs)
          : DateTime.now(),
      reason: (map['reason'] as String?) ??
          'Device disconnected during scheduled 1-hour interval.',
    );
  }
}
