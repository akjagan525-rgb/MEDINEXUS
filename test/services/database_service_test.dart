import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:microglu_app/models/alert_event.dart';
import 'package:microglu_app/models/missed_interval_record.dart';
import 'package:microglu_app/models/sensor_reading.dart';
import 'package:microglu_app/services/database_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late DatabaseService databaseService;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    databaseService = DatabaseService(
      databasePathOverride: inMemoryDatabasePath,
      databaseFactoryOverride: databaseFactoryFfi,
    );
    await databaseService.initialize();
  });

  tearDown(() async {
    await databaseService.close();
  });

  test('inserts, queries, and isolates hardware vs simulated readings',
      () async {
    final now = DateTime(2026, 12, 11, 10, 30);
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 125.6,
        currentUa: 0.85,
        timestamp: now,
        status: 'active',
        isSimulated: false,
        deviceId: 'AA:BB:CC:DD:EE:FF',
        deviceName: 'MICROGLU_ESP32',
      ),
    );
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 130.0,
        timestamp: now.subtract(const Duration(days: 1)),
        status: 'demo',
        isSimulated: true,
        deviceId: 'DEMO_SIMULATOR',
        deviceName: 'Simulated ESP32',
      ),
    );

    final all = await databaseService.getReadings();
    expect(all.length, equals(2));

    final hardwareOnly = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.hardwareOnly,
    );
    expect(hardwareOnly.length, equals(1));
    expect(hardwareOnly.first.sensorValue, closeTo(125.6, 0.001));
    expect(hardwareOnly.first.isSimulated, isFalse);

    final simulatedOnly = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.simulatedOnly,
    );
    expect(simulatedOnly.length, equals(1));
    expect(simulatedOnly.first.isSimulated, isTrue);

    final todayOnly = await databaseService.getReadings(
      startDate: now,
      endDate: now,
    );
    expect(todayOnly.length, equals(1));
    expect(todayOnly.first.deviceName, equals('MICROGLU_ESP32'));
  });

  test('persists SQLite data across close and reopen', () async {
    final tempDir = await Directory.systemTemp.createTemp('microglu_db_test_');
    final dbPath = p.join(tempDir.path, 'microglu_persist.db');
    try {
      final writer = DatabaseService(
        databasePathOverride: dbPath,
        databaseFactoryOverride: databaseFactoryFfi,
      );
      await writer.initialize();
      await writer.insertReading(
        SensorReading(
          sensorValue: 142.3,
          currentUa: 0.92,
          timestamp: DateTime(2026, 12, 14, 9, 15),
          status: 'active',
          isSimulated: false,
          deviceId: '11:22:33:44:55:66',
          deviceName: 'MICROGLU_ESP32',
        ),
      );
      await writer.close();

      final reader = DatabaseService(
        databasePathOverride: dbPath,
        databaseFactoryOverride: databaseFactoryFfi,
      );
      await reader.initialize();
      final restored = await reader.getReadings();
      await reader.close();

      expect(restored.length, equals(1));
      expect(restored.first.sensorValue, closeTo(142.3, 0.001));
      expect(restored.first.deviceId, equals('11:22:33:44:55:66'));
    } finally {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('computes daily summary, exports complete CSV, and clears simulated only',
      () async {
    final day = DateTime(2026, 12, 11, 14, 0);
    final hw = await databaseService.insertReading(
      SensorReading(
        sensorValue: 100.0,
        currentUa: 0.612,
        timestamp: day,
        status: 'active',
        isSimulated: false,
        deviceId: 'AA:BB:CC:DD:EE:FF',
        deviceName: 'MICROGLU_ESP32',
      ),
    );
    final demo = await databaseService.insertReading(
      SensorReading(
        sensorValue: 150.0,
        timestamp: day.add(const Duration(minutes: 1)),
        status: 'demo',
        isSimulated: true,
        deviceId: 'DEMO_SIMULATOR',
        deviceName: 'Simulated ESP32',
      ),
    );

    final csv = DatabaseService.exportToCsv(<SensorReading>[hw, demo]);
    final lines = csv.trim().split('\n');
    expect(lines.length, equals(3));
    expect(
      lines.first.trim(),
      equals(
        'reading_id,window_start_iso,timestamp_iso,sensor_value,avg_value,min_value,max_value,sample_count,storage_interval_sec,current_ua,unit,status,source,calibration,device_name,device_id',
      ),
    );
    expect(lines[1], startsWith('${hw.id},'));
    expect(lines[1], contains('100.000'));
    expect(lines[1], contains('0.612'));
    expect(lines[1], contains('"BLE HARDWARE"'));
    expect(lines[1], contains('RAW_UNVALIDATED'));
    expect(lines[2], contains('"OLD DATA"'));

    final summary = await databaseService.getDailySummary(day: day);
    expect(summary.count, equals(2));
    expect(summary.hardwareCount, equals(1));
    expect(summary.simulatedCount, equals(1));
    expect(summary.minValue, closeTo(100.0, 0.001));
    expect(summary.maxValue, closeTo(150.0, 0.001));
    expect(summary.averageValue, closeTo(125.0, 0.001));

    await databaseService.clearReadings(
      sourceFilter: ReadingSourceFilter.oldData,
    );
    expect(await databaseService.getTotalCount(), equals(1));
    expect(
      await databaseService.getTotalCount(
        sourceFilter: ReadingSourceFilter.bleHardwareOnly,
      ),
      equals(1),
    );
  });

  test('isolates MANUAL from OLD DATA and BLE HARDWARE and persists alert history',
      () async {
    final now = DateTime(2026, 12, 22, 9, 0);
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 112.0,
        timestamp: now,
        status: 'active',
        isSimulated: false,
        deviceId: 'ESP32_01',
        deviceName: 'MICROGLU_ESP32',
      ),
    );
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 168.0,
        timestamp: now.add(const Duration(minutes: 1)),
        status: 'manual',
        isSimulated: false,
        deviceId: 'MANUAL_ENTRY',
        deviceName: 'Manual Entry',
      ),
    );
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 92.0,
        timestamp: now.add(const Duration(minutes: 2)),
        status: 'old_data',
        isSimulated: true,
        deviceId: 'OLD_DATA_SAMPLE',
        deviceName: 'Old Data Sample',
      ),
    );

    final ble = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.bleHardwareOnly,
    );
    final manual = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.manualOnly,
    );
    final old = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.oldData,
    );
    expect(ble.length, 1);
    expect(ble.first.sourceTag, 'BLE HARDWARE');
    expect(manual.length, 1);
    expect(manual.first.sourceTag, 'MANUAL');
    expect(old.length, 1);
    expect(old.first.sourceTag, 'OLD DATA');

    final storedAlert = await databaseService.insertAlertEvent(
      AlertEvent(
        severity: AlertSeverity.high,
        readingValue: 168.0,
        limitValue: 150.0,
        unit: 'sensor units',
        source: 'MANUAL',
        timestamp: now.add(const Duration(minutes: 1)),
      ),
    );
    expect(storedAlert.id, isNotNull);
    await databaseService.acknowledgeAlertEvent(storedAlert.id!);
    final alerts = await databaseService.getAlertEvents();
    expect(alerts.length, 1);
    expect(alerts.first.acknowledged, isTrue);
    expect(alerts.first.severity, AlertSeverity.high);
  });

  test('stores, queries, and clears missed hourly interval records', () async {
    final sched1 = DateTime(2026, 12, 22, 12, 0);
    final sched2 = DateTime(2026, 12, 22, 13, 0);

    final m1 = await databaseService.insertMissedInterval(
      MissedIntervalRecord(
        scheduledAt: sched1,
        recordedAt: sched1.add(const Duration(minutes: 5)),
        reason: 'DEVICE DISCONNECTED during scheduled 1-hour slot',
      ),
    );
    expect(m1.id, isNotNull);

    await databaseService.insertMissedInterval(
      MissedIntervalRecord(
        scheduledAt: sched2,
        recordedAt: sched2.add(const Duration(minutes: 10)),
        reason: 'DEVICE DISCONNECTED across missed hour',
      ),
    );

    final loaded = await databaseService.getMissedIntervals();
    expect(loaded.length, equals(2));
    expect(loaded.first.scheduledAt, equals(sched2));
    expect(loaded.last.scheduledAt, equals(sched1));

    await databaseService.clearMissedIntervals();
    expect(await databaseService.getMissedIntervals(), isEmpty);
  });

  test('purgeLegacyRapidOldData deletes 2s OLD DATA bursts while keeping MANUAL, BLE HARDWARE, and hourly OLD DATA',
      () async {
    // 5 rapid 2-second legacy OLD DATA entries (19:42:31 .. 19:42:39)
    for (final sec in <int>[31, 33, 35, 37, 39]) {
      await databaseService.insertReading(
        SensorReading(
          sensorValue: 124.0 + sec * 0.1,
          timestamp: DateTime(2026, 12, 22, 19, 42, sec),
          status: 'old_data',
          isSimulated: true,
          deviceId: 'OLD_DATA_SAMPLE',
          deviceName: 'Old Data Sample',
        ),
      );
    }
    // Valid hourly OLD DATA record + MANUAL + BLE HARDWARE records
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 128.0,
        timestamp: DateTime(2026, 12, 22, 18, 0, 0),
        status: 'old_data',
        isSimulated: true,
        deviceId: 'OLD_DATA_SAMPLE',
        deviceName: 'Old Data Sample',
      ),
    );
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 135.0,
        timestamp: DateTime(2026, 12, 22, 19, 42, 32),
        status: 'manual',
        isSimulated: false,
        deviceId: 'MANUAL_ENTRY',
        deviceName: 'Manual Entry',
      ),
    );
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 118.0,
        timestamp: DateTime(2026, 12, 22, 19, 42, 34),
        status: 'active',
        isSimulated: false,
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
      ),
    );

    final purged = await databaseService.purgeLegacyRapidOldData();
    expect(purged, equals(5));

    final remainingOld = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.oldData,
    );
    final remainingManual = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.manualOnly,
    );
    final remainingBle = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.bleHardwareOnly,
    );
    expect(remainingOld.length, equals(1));
    expect(
      remainingOld.first.timestamp,
      equals(DateTime(2026, 12, 22, 18, 0, 0)),
    );
    expect(remainingManual.length, equals(1));
    expect(remainingBle.length, equals(1));
  });
}
