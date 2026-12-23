import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../config/app_config.dart';
import '../models/alert_event.dart';
import '../models/missed_interval_record.dart';
import '../models/sensor_reading.dart';

/// Filter selecting which data source to query from local SQLite storage.
enum ReadingSourceFilter {
  all('All readings'),
  oldData('Old data'),
  manualOnly('Manual readings'),
  bleHardwareOnly('BLE hardware readings');

  const ReadingSourceFilter(this.label);

  /// Display label for UI chips.
  final String label;

  /// Aliases for callers referencing previous filter names.
  static const ReadingSourceFilter hardwareOnly = bleHardwareOnly;
  static const ReadingSourceFilter simulatedOnly = oldData;
}

/// Aggregated statistics for a collection of stored sensor readings.
class ReadingSummaryStats {
  /// Creates a [ReadingSummaryStats] snapshot.
  const ReadingSummaryStats({
    required this.count,
    required this.hardwareCount,
    required this.simulatedCount,
    this.manualCount = 0,
    this.minValue,
    this.maxValue,
    this.averageValue,
  });

  /// Empty summary when no readings exist.
  const ReadingSummaryStats.empty()
      : count = 0,
        hardwareCount = 0,
        simulatedCount = 0,
        manualCount = 0,
        minValue = null,
        maxValue = null,
        averageValue = null;

  /// Total number of readings included.
  final int count;

  /// Number of readings received from BLE hardware.
  final int hardwareCount;

  /// Number of OLD DATA sample readings.
  final int simulatedCount;

  /// Number of manual entry readings.
  final int manualCount;

  /// Convenience alias for [simulatedCount].
  int get oldDataCount => simulatedCount;

  /// Minimum `sensorValue`, or `null` when [count] is 0.
  final double? minValue;

  /// Maximum `sensorValue`, or `null` when [count] is 0.
  final double? maxValue;

  /// Arithmetic mean of `sensorValue`, or `null` when [count] is 0.
  final double? averageValue;
}

/// Persistent SQLite storage service for MicroGlu sensor readings.
class DatabaseService {
  /// Creates a [DatabaseService].
  ///
  /// Supplying [databasePathOverride] (for example `inMemoryDatabasePath`)
  /// enables deterministic unit tests with `sqflite_common_ffi`.
  DatabaseService({
    String? databasePathOverride,
    DatabaseFactory? databaseFactoryOverride,
  })  : _databasePathOverride = databasePathOverride,
        _databaseFactoryOverride = databaseFactoryOverride;

  static const String _tableName = 'sensor_readings';
  static const String _alertTableName = 'alert_events';
  static const String _missedTableName = 'missed_intervals';
  static const String _webStorageKey = 'microglu_web_readings_v1';
  static const String _webAlertStorageKey = 'microglu_web_alerts_v1';
  static const String _webMissedStorageKey = 'microglu_web_missed_intervals_v1';
  static const int _webMaxRows = 2000;

  final String? _databasePathOverride;
  final DatabaseFactory? _databaseFactoryOverride;

  Database? _db;
  final List<SensorReading> _webReadings = <SensorReading>[];
  final List<AlertEvent> _webAlerts = <AlertEvent>[];
  final List<MissedIntervalRecord> _webMissedIntervals =
      <MissedIntervalRecord>[];
  int _webNextId = 1;
  int _webNextAlertId = 1;
  int _webNextMissedId = 1;
  bool _webLoaded = false;

  bool get _useWebFallback => kIsWeb && _databaseFactoryOverride == null;

  Future<void> _ensureWebLoaded() async {
    if (_webLoaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_webStorageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final reading = SensorReading.fromMap(
                item.map((k, v) => MapEntry(k.toString(), v)),
              );
              _webReadings.add(reading);
              final id = reading.id ?? 0;
              if (id >= _webNextId) {
                _webNextId = id + 1;
              }
            }
          }
        }
      } catch (_) {
        _webReadings.clear();
      }
    }
    final rawAlerts = prefs.getString(_webAlertStorageKey);
    if (rawAlerts != null && rawAlerts.isNotEmpty) {
      try {
        final decodedAlerts = jsonDecode(rawAlerts);
        if (decodedAlerts is List) {
          for (final item in decodedAlerts) {
            if (item is Map) {
              final event = AlertEvent.fromMap(
                item.map((k, v) => MapEntry(k.toString(), v)),
              );
              _webAlerts.add(event);
              final id = event.id ?? 0;
              if (id >= _webNextAlertId) {
                _webNextAlertId = id + 1;
              }
            }
          }
        }
      } catch (_) {
        _webAlerts.clear();
      }
    }
    final rawMissed = prefs.getString(_webMissedStorageKey);
    if (rawMissed != null && rawMissed.isNotEmpty) {
      try {
        final decodedMissed = jsonDecode(rawMissed);
        if (decodedMissed is List) {
          for (final item in decodedMissed) {
            if (item is Map) {
              final rec = MissedIntervalRecord.fromMap(
                item.map((k, v) => MapEntry(k.toString(), v)),
              );
              _webMissedIntervals.add(rec);
              final id = rec.id ?? 0;
              if (id >= _webNextMissedId) {
                _webNextMissedId = id + 1;
              }
            }
          }
        }
      } catch (_) {
        _webMissedIntervals.clear();
      }
    }
    _webLoaded = true;
  }

  Future<void> _persistWebReadings() async {
    if (_webReadings.length > _webMaxRows) {
      _webReadings.removeRange(_webMaxRows, _webReadings.length);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _webStorageKey,
      jsonEncode(_webReadings.map((r) => r.toMap()).toList()),
    );
  }

  Future<void> _persistWebAlerts() async {
    if (_webAlerts.length > 500) {
      _webAlerts.removeRange(500, _webAlerts.length);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _webAlertStorageKey,
      jsonEncode(_webAlerts.map((e) => e.toMap()).toList()),
    );
  }

  Future<void> _persistWebMissed() async {
    if (_webMissedIntervals.length > 200) {
      _webMissedIntervals.removeRange(200, _webMissedIntervals.length);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _webMissedStorageKey,
      jsonEncode(_webMissedIntervals.map((e) => e.toMap()).toList()),
    );
  }

  /// Returns whether [reading] matches the given date and source filters.
  static bool matchesFilter(
    SensorReading reading, {
    DateTime? startDate,
    DateTime? endDate,
    ReadingSourceFilter sourceFilter = ReadingSourceFilter.all,
  }) {
    if (startDate != null) {
      final dayStart = DateTime(startDate.year, startDate.month, startDate.day);
      if (reading.timestamp.isBefore(dayStart)) return false;
    }
    if (endDate != null) {
      final dayEnd = DateTime(
        endDate.year,
        endDate.month,
        endDate.day,
        23,
        59,
        59,
        999,
      );
      if (reading.timestamp.isAfter(dayEnd)) return false;
    }
    return switch (sourceFilter) {
      ReadingSourceFilter.bleHardwareOnly => reading.isBleHardware,
      ReadingSourceFilter.manualOnly => reading.isManualEntry,
      ReadingSourceFilter.oldData => reading.isOldData,
      ReadingSourceFilter.all => true,
    };
  }

  /// Initializes and opens the SQLite database if not already open.
  Future<Database> _getDatabase() async {
    final existing = _db;
    if (existing != null && existing.isOpen) return existing;

    final factory = _databaseFactoryOverride ?? databaseFactory;
    final dbPath = _databasePathOverride ??
        p.join(await factory.getDatabasesPath(), AppConfig.databaseName);

    _db = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: AppConfig.databaseVersion,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE $_tableName (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              sensor_value REAL NOT NULL,
              current_ua REAL,
              timestamp_ms INTEGER NOT NULL,
              timestamp_iso TEXT NOT NULL,
              status TEXT NOT NULL,
              is_simulated INTEGER NOT NULL DEFAULT 0,
              device_id TEXT NOT NULL,
              device_name TEXT NOT NULL,
              unit TEXT NOT NULL,
              is_calibrated INTEGER NOT NULL DEFAULT 0,
              battery_percent INTEGER,
              avg_value REAL,
              min_value REAL,
              max_value REAL,
              sample_count INTEGER,
              storage_interval_sec INTEGER,
              window_start_ms INTEGER,
              window_start_iso TEXT
            )
          ''');
          await db.execute(
            'CREATE INDEX idx_readings_timestamp ON $_tableName (timestamp_ms DESC)',
          );
          await db.execute(
            'CREATE INDEX idx_readings_source ON $_tableName (is_simulated, timestamp_ms DESC)',
          );
          await _createAlertTable(db);
          await _createMissedIntervalsTable(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await _createAlertTable(db);
          }
          if (oldVersion < 3) {
            await _createMissedIntervalsTable(db);
          }
          if (oldVersion < 4) {
            await db.execute(
              'ALTER TABLE $_tableName ADD COLUMN avg_value REAL',
            );
            await db.execute(
              'ALTER TABLE $_tableName ADD COLUMN min_value REAL',
            );
            await db.execute(
              'ALTER TABLE $_tableName ADD COLUMN max_value REAL',
            );
            await db.execute(
              'ALTER TABLE $_tableName ADD COLUMN sample_count INTEGER',
            );
            await db.execute(
              'ALTER TABLE $_tableName ADD COLUMN storage_interval_sec INTEGER',
            );
          }
          if (oldVersion < 5) {
            await db.execute(
              'ALTER TABLE $_tableName ADD COLUMN window_start_ms INTEGER',
            );
            await db.execute(
              'ALTER TABLE $_tableName ADD COLUMN window_start_iso TEXT',
            );
          }
        },
      ),
    );
    return _db!;
  }

  Future<void> _createMissedIntervalsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $_missedTableName (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        scheduled_ms INTEGER NOT NULL,
        recorded_ms INTEGER NOT NULL,
        reason TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_missed_scheduled ON $_missedTableName (scheduled_ms DESC)',
    );
  }

  Future<void> _createAlertTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $_alertTableName (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        severity TEXT NOT NULL,
        reading_value REAL NOT NULL,
        limit_value REAL NOT NULL,
        unit TEXT NOT NULL,
        source TEXT NOT NULL,
        timestamp_ms INTEGER NOT NULL,
        acknowledged INTEGER NOT NULL DEFAULT 0,
        is_test INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_alerts_timestamp ON $_alertTableName (timestamp_ms DESC)',
    );
  }

  /// Explicitly ensures the database schema is created and ready.
  Future<void> initialize() async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      return;
    }
    await _getDatabase();
  }

  /// Inserts a [SensorReading] and returns the stored copy with generated [id].
  Future<SensorReading> insertReading(SensorReading reading) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      final stored = reading.copyWith(id: reading.id ?? _webNextId++);
      _webReadings.insert(0, stored);
      _webReadings.sort((a, b) {
        final cmp = b.timestamp.compareTo(a.timestamp);
        return cmp != 0 ? cmp : (b.id ?? 0).compareTo(a.id ?? 0);
      });
      await _persistWebReadings();
      return stored;
    }

    final db = await _getDatabase();
    final id = await db.insert(
      _tableName,
      reading.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return reading.copyWith(id: id);
  }

  /// Queries stored readings ordered newest-first, optionally filtered by
  /// inclusive date range ([startDate], [endDate]) and [sourceFilter].
  Future<List<SensorReading>> getReadings({
    DateTime? startDate,
    DateTime? endDate,
    ReadingSourceFilter sourceFilter = ReadingSourceFilter.all,
    int? limit,
  }) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      final filtered = _webReadings
          .where(
            (r) => matchesFilter(
              r,
              startDate: startDate,
              endDate: endDate,
              sourceFilter: sourceFilter,
            ),
          )
          .toList();
      if (limit != null && filtered.length > limit) {
        return filtered.sublist(0, limit);
      }
      return filtered;
    }

    final db = await _getDatabase();
    final whereClauses = <String>[];
    final whereArgs = <Object?>[];

    if (startDate != null) {
      final dayStart = DateTime(
        startDate.year,
        startDate.month,
        startDate.day,
      );
      whereClauses.add('timestamp_ms >= ?');
      whereArgs.add(dayStart.millisecondsSinceEpoch);
    }

    if (endDate != null) {
      final dayEnd = DateTime(
        endDate.year,
        endDate.month,
        endDate.day,
        23,
        59,
        59,
        999,
      );
      whereClauses.add('timestamp_ms <= ?');
      whereArgs.add(dayEnd.millisecondsSinceEpoch);
    }

    switch (sourceFilter) {
      case ReadingSourceFilter.bleHardwareOnly:
        whereClauses.add(
          "is_simulated = 0 AND device_id != 'MANUAL_ENTRY' AND LOWER(status) != 'manual'",
        );
      case ReadingSourceFilter.manualOnly:
        whereClauses.add(
          "is_simulated = 0 AND (device_id = 'MANUAL_ENTRY' OR LOWER(status) = 'manual')",
        );
      case ReadingSourceFilter.oldData:
        whereClauses.add('is_simulated = 1');
      case ReadingSourceFilter.all:
        break;
    }

    final rows = await db.query(
      _tableName,
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'timestamp_ms DESC, id DESC',
      limit: limit,
    );

    return rows.map(SensorReading.fromMap).toList();
  }

  /// Computes summary statistics for [day] (defaults to today in local time).
  Future<ReadingSummaryStats> getDailySummary({
    DateTime? day,
    ReadingSourceFilter sourceFilter = ReadingSourceFilter.all,
  }) async {
    final target = day ?? DateTime.now();
    final readings = await getReadings(
      startDate: target,
      endDate: target,
      sourceFilter: sourceFilter,
    );
    return summarizeReadings(readings);
  }

  /// Computes aggregate metrics for an in-memory list of [readings].
  static ReadingSummaryStats summarizeReadings(List<SensorReading> readings) {
    if (readings.isEmpty) return const ReadingSummaryStats.empty();

    var minVal = readings.first.sensorValue;
    var maxVal = readings.first.sensorValue;
    var sum = 0.0;
    var hardwareCount = 0;
    var simulatedCount = 0;
    var manualCount = 0;

    for (final r in readings) {
      if (r.sensorValue < minVal) minVal = r.sensorValue;
      if (r.sensorValue > maxVal) maxVal = r.sensorValue;
      sum += r.sensorValue;
      if (r.isOldData) {
        simulatedCount++;
      } else if (r.isManualEntry) {
        manualCount++;
      } else {
        hardwareCount++;
      }
    }

    return ReadingSummaryStats(
      count: readings.length,
      hardwareCount: hardwareCount,
      simulatedCount: simulatedCount,
      manualCount: manualCount,
      minValue: minVal,
      maxValue: maxVal,
      averageValue: sum / readings.length,
    );
  }

  /// Returns total persisted reading count, optionally scoped by [sourceFilter].
  Future<int> getTotalCount({
    ReadingSourceFilter sourceFilter = ReadingSourceFilter.all,
  }) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      return _webReadings
          .where((r) => matchesFilter(r, sourceFilter: sourceFilter))
          .length;
    }

    final db = await _getDatabase();
    final where = switch (sourceFilter) {
      ReadingSourceFilter.bleHardwareOnly =>
        "WHERE is_simulated = 0 AND device_id != 'MANUAL_ENTRY' AND LOWER(status) != 'manual'",
      ReadingSourceFilter.manualOnly =>
        "WHERE is_simulated = 0 AND (device_id = 'MANUAL_ENTRY' OR LOWER(status) = 'manual')",
      ReadingSourceFilter.oldData => 'WHERE is_simulated = 1',
      ReadingSourceFilter.all => '',
    };
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM $_tableName $where',
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// Deletes readings matching [sourceFilter].
  Future<int> clearReadings({
    ReadingSourceFilter sourceFilter = ReadingSourceFilter.all,
  }) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      final before = _webReadings.length;
      _webReadings.removeWhere(
        (r) => matchesFilter(r, sourceFilter: sourceFilter),
      );
      await _persistWebReadings();
      return before - _webReadings.length;
    }

    final db = await _getDatabase();
    return switch (sourceFilter) {
      ReadingSourceFilter.all => db.delete(_tableName),
      ReadingSourceFilter.bleHardwareOnly => db.delete(
          _tableName,
          where:
              "is_simulated = 0 AND device_id != 'MANUAL_ENTRY' AND LOWER(status) != 'manual'",
        ),
      ReadingSourceFilter.manualOnly => db.delete(
          _tableName,
          where:
              "is_simulated = 0 AND (device_id = 'MANUAL_ENTRY' OR LOWER(status) = 'manual')",
        ),
      ReadingSourceFilter.oldData => db.delete(
          _tableName,
          where: 'is_simulated = 1',
        ),
    };
  }

  /// Deletes only artificially rapid legacy `OLD DATA` records whose nearest
  /// neighbor in `OLD DATA` is closer than [minSpacing] (such as old 2-second
  /// sample bursts), while preserving all `MANUAL`, `BLE HARDWARE`, and valid
  /// scheduled `OLD DATA` readings.
  Future<int> purgeLegacyRapidOldData({
    Duration minSpacing = const Duration(seconds: 60),
  }) async {
    final oldRows = await getReadings(sourceFilter: ReadingSourceFilter.oldData);
    if (oldRows.length < 2) return 0;

    final rapidIds = <int>{};
    for (var i = 0; i < oldRows.length; i++) {
      final current = oldRows[i];
      final id = current.id;
      if (id == null) continue;
      final tooCloseToPrev = i > 0 &&
          oldRows[i - 1].timestamp.difference(current.timestamp).abs() <
              minSpacing;
      final tooCloseToNext = i + 1 < oldRows.length &&
          current.timestamp.difference(oldRows[i + 1].timestamp).abs() <
              minSpacing;
      if (tooCloseToPrev || tooCloseToNext) {
        rapidIds.add(id);
      }
    }
    if (rapidIds.isEmpty) return 0;

    if (_useWebFallback) {
      await _ensureWebLoaded();
      final before = _webReadings.length;
      _webReadings.removeWhere((r) => r.isOldData && rapidIds.contains(r.id));
      await _persistWebReadings();
      return before - _webReadings.length;
    }

    final db = await _getDatabase();
    final idList = rapidIds.toList(growable: false);
    var deletedTotal = 0;
    const chunkSize = 200;
    for (var offset = 0; offset < idList.length; offset += chunkSize) {
      final chunk = idList.sublist(
        offset,
        offset + chunkSize > idList.length ? idList.length : offset + chunkSize,
      );
      final placeholders = List<String>.filled(chunk.length, '?').join(',');
      deletedTotal += await db.delete(
        _tableName,
        where: 'is_simulated = 1 AND id IN ($placeholders)',
        whereArgs: chunk,
      );
    }
    return deletedTotal;
  }

  /// Replaces only `OLD DATA` rows (`is_simulated = 1`) with a clean,
  /// chronological sample dataset spaced strictly by [interval] ending at
  /// [anchorTime]. Never deletes or modifies `MANUAL` or `BLE HARDWARE` records.
  Future<List<SensorReading>> replaceOldDataWithScheduledBaseline({
    required Duration interval,
    required DateTime anchorTime,
    int count = 12,
  }) async {
    await clearReadings(sourceFilter: ReadingSourceFilter.oldData);

    final safeCount = count.clamp(1, 48);
    final inserted = <SensorReading>[];
    const baselineWaveform = <double>[
      118.4,
      121.2,
      124.8,
      126.5,
      123.9,
      120.7,
      117.6,
      119.3,
      122.8,
      125.4,
      127.1,
      124.5,
    ];

    for (var i = safeCount - 1; i >= 0; i--) {
      final ts = anchorTime.subtract(
        Duration(microseconds: interval.inMicroseconds * i),
      );
      final windowStart = ts.subtract(interval);
      final value = baselineWaveform[(safeCount - 1 - i) % baselineWaveform.length];
      final currentUa = double.parse(
        ((value - 80.0) * 0.012).clamp(0.15, 1.8).toStringAsFixed(3),
      );
      final sampleTotal = (interval.inMinutes ~/ 3).clamp(1, 100);
      final stored = await insertReading(
        SensorReading(
          sensorValue: value,
          currentUa: currentUa,
          timestamp: ts,
          status: 'old_data',
          isSimulated: true,
          deviceId: 'OLD_DATA_SAMPLE',
          deviceName: 'Old Data Sample',
          unit: AppConfig.defaultRawUnit,
          isCalibrated: false,
          batteryPercent: null,
          avgValue: double.parse((value - 0.6).toStringAsFixed(3)),
          minValue: double.parse((value - 2.1).toStringAsFixed(3)),
          maxValue: double.parse((value + 1.8).toStringAsFixed(3)),
          sampleCount: sampleTotal,
          storageIntervalSeconds: interval.inSeconds,
          windowStartTimestamp: windowStart,
        ),
      );
      inserted.add(stored);
    }
    return inserted;
  }

  /// Deletes a single reading by [id].
  Future<int> deleteReadingById(int id) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      final before = _webReadings.length;
      _webReadings.removeWhere((r) => r.id == id);
      await _persistWebReadings();
      return before - _webReadings.length;
    }

    final db = await _getDatabase();
    return db.delete(_tableName, where: 'id = ?', whereArgs: [id]);
  }

  /// Inserts an [AlertEvent] into Alert History and returns the persisted copy.
  Future<AlertEvent> insertAlertEvent(AlertEvent event) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      final stored = event.copyWith(id: event.id ?? _webNextAlertId++);
      _webAlerts.insert(0, stored);
      await _persistWebAlerts();
      return stored;
    }

    final db = await _getDatabase();
    final id = await db.insert(
      _alertTableName,
      event.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return event.copyWith(id: id);
  }

  /// Queries stored alert history newest-first.
  Future<List<AlertEvent>> getAlertEvents({int limit = 200}) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      if (_webAlerts.length > limit) {
        return _webAlerts.sublist(0, limit);
      }
      return List<AlertEvent>.unmodifiable(_webAlerts);
    }

    final db = await _getDatabase();
    final rows = await db.query(
      _alertTableName,
      orderBy: 'timestamp_ms DESC, id DESC',
      limit: limit,
    );
    return rows.map(AlertEvent.fromMap).toList();
  }

  /// Marks an alert record acknowledged in local storage.
  Future<void> acknowledgeAlertEvent(int id) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      for (var i = 0; i < _webAlerts.length; i++) {
        if (_webAlerts[i].id == id) {
          _webAlerts[i] = _webAlerts[i].copyWith(acknowledged: true);
          break;
        }
      }
      await _persistWebAlerts();
      return;
    }

    final db = await _getDatabase();
    await db.update(
      _alertTableName,
      const <String, Object?>{'acknowledged': 1},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// Clears all stored alert history entries.
  Future<void> clearAlertEvents() async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      _webAlerts.clear();
      await _persistWebAlerts();
      return;
    }

    final db = await _getDatabase();
    await db.delete(_alertTableName);
  }

  /// Inserts a missed 1-hour hardware collection interval record.
  Future<MissedIntervalRecord> insertMissedInterval(
    MissedIntervalRecord record,
  ) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      final stored = record.copyWith(id: record.id ?? _webNextMissedId++);
      _webMissedIntervals.insert(0, stored);
      await _persistWebMissed();
      return stored;
    }

    final db = await _getDatabase();
    final id = await db.insert(
      _missedTableName,
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return record.copyWith(id: id);
  }

  /// Queries stored missed interval records newest-first.
  Future<List<MissedIntervalRecord>> getMissedIntervals({
    int limit = 100,
  }) async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      if (_webMissedIntervals.length > limit) {
        return _webMissedIntervals.sublist(0, limit);
      }
      return List<MissedIntervalRecord>.unmodifiable(_webMissedIntervals);
    }

    final db = await _getDatabase();
    final rows = await db.query(
      _missedTableName,
      orderBy: 'scheduled_ms DESC, id DESC',
      limit: limit,
    );
    return rows.map(MissedIntervalRecord.fromMap).toList();
  }

  /// Clears stored missed interval logs.
  Future<void> clearMissedIntervals() async {
    if (_useWebFallback) {
      await _ensureWebLoaded();
      _webMissedIntervals.clear();
      await _persistWebMissed();
      return;
    }

    final db = await _getDatabase();
    await db.delete(_missedTableName);
  }

  /// Converts [readings] to a complete CSV string with header row.
  static String exportToCsv(List<SensorReading> readings) {
    final buffer = StringBuffer()
      ..writeln(
        'reading_id,window_start_iso,timestamp_iso,sensor_value,avg_value,min_value,max_value,sample_count,storage_interval_sec,current_ua,unit,status,source,calibration,device_name,device_id',
      );
    for (final reading in readings) {
      buffer.writeln(reading.toCsvRow());
    }
    return buffer.toString();
  }

  /// Closes the underlying SQLite database connection.
  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }
}
