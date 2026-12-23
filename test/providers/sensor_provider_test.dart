import 'dart:async';
import 'dart:convert';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:microglu_app/config/app_config.dart';
import 'package:microglu_app/config/ble_config.dart';
import 'package:microglu_app/models/alert_event.dart';
import 'package:microglu_app/models/ble_device_model.dart';
import 'package:microglu_app/models/ble_diagnostics.dart';
import 'package:microglu_app/models/sensor_reading.dart';
import 'package:microglu_app/providers/ble_provider.dart';
import 'package:microglu_app/providers/sensor_provider.dart';
import 'package:microglu_app/services/alarm_sound_service.dart';
import 'package:microglu_app/services/ble_service.dart';
import 'package:microglu_app/services/database_service.dart';
import 'package:microglu_app/services/hourly_background_service.dart';
import 'package:microglu_app/services/sensor_data_service.dart';
import 'package:microglu_app/utils/permissions.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TestGattConnection extends BleGattConnection {
  final StreamController<List<int>> _bytes =
      StreamController<List<int>>.broadcast();
  final StreamController<int?> _batt = StreamController<int?>.broadcast();
  final StreamController<BleDisconnectEvent> _disc =
      StreamController<BleDisconnectEvent>.broadcast();

  final List<String> writtenCommands = <String>[];
  int readCount = 0;
  bool allowWrite = true;

  @override
  BleCharacteristicCapabilities get capabilities => BleCharacteristicCapabilities(
        supportsNotify: true,
        supportsRead: true,
        supportsWrite: allowWrite,
        notificationsEnabled: true,
        serviceDiscovered: true,
        characteristicDiscovered: true,
        serviceStatus: 'Discovered',
        characteristicStatus: 'Discovered',
        subscriptionStatus: 'Subscribed (NOTIFY)',
      );

  @override
  Future<List<int>?> readCharacteristicValue() async {
    readCount++;
    return null;
  }

  @override
  Future<void> writeCharacteristicValue(
    List<int> bytes, {
    bool withResponse = true,
  }) async {
    if (!allowWrite) {
      throw UnsupportedError('Write not supported');
    }
    writtenCommands.add(utf8.decode(bytes).trim());
  }

  @override
  Stream<List<int>> get telemetryBytesStream => _bytes.stream;

  @override
  Stream<int?> get batteryStream => _batt.stream;

  @override
  Stream<BleDisconnectEvent> get disconnectStream => _disc.stream;

  void emitBytes(List<int> data) => _bytes.add(data);

  void triggerDrop([String? reason]) =>
      _disc.add(BleDisconnectEvent(reason: reason));

  @override
  Future<void> close() async {
    await _bytes.close();
    await _batt.close();
    await _disc.close();
  }
}

class _TestBleAdapter extends BleAdapter {
  _TestGattConnection? currentConn;

  @override
  bool get supportsPlatformStreams => false;

  @override
  bool get isAndroid => true;

  @override
  Future<bool> isSupported() async => true;

  @override
  BluetoothAdapterState get adapterStateNow => BluetoothAdapterState.on;

  @override
  Stream<BluetoothAdapterState> get adapterStateStream =>
      const Stream<BluetoothAdapterState>.empty();

  @override
  bool get isScanningNow => false;

  @override
  Stream<bool> get isScanningStream => const Stream<bool>.empty();

  @override
  Future<void> turnOn() async {}

  @override
  Future<void> startScan({required Duration timeout}) async {}

  @override
  Future<void> stopScan() async {}

  @override
  Stream<List<BleDeviceModel>> scanResultsStream(
    RuntimeBleSettings settings,
  ) =>
      const Stream<List<BleDeviceModel>>.empty();

  @override
  Future<BleGattConnection> connectAndDiscover({
    required String remoteId,
    required String displayName,
    required RuntimeBleSettings settings,
    required Duration timeout,
    required void Function() onDiscovering,
  }) async {
    onDiscovering();
    currentConn = _TestGattConnection();
    return currentConn!;
  }
}

class _ThrowingDatabaseService extends DatabaseService {
  _ThrowingDatabaseService({
    super.databasePathOverride,
    super.databaseFactoryOverride,
  });

  bool failInserts = false;

  @override
  Future<SensorReading> insertReading(SensorReading reading) async {
    if (failInserts) {
      throw StateError('Simulated SQLite write failure');
    }
    return super.insertReading(reading);
  }
}

void main() {
  late _ThrowingDatabaseService databaseService;
  late BleService bleService;
  late SensorDataService sensorDataService;
  late BleProvider bleProvider;
  late SensorProvider sensorProvider;
  late DateTime fakeNow;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    fakeNow = DateTime(2026, 12, 14, 15, 0, 0);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    databaseService = _ThrowingDatabaseService(
      databasePathOverride: inMemoryDatabasePath,
      databaseFactoryOverride: databaseFactoryFfi,
    );
    bleService = BleService(enablePlatformStreams: false);
    sensorDataService = SensorDataService(
      databaseService: databaseService,
      clock: () => fakeNow,
    );
    bleProvider = BleProvider(bleService: bleService);
    sensorProvider = SensorProvider(
      sensorDataService: sensorDataService,
      databaseService: databaseService,
      bleProvider: bleProvider,
      alarmSoundService: AlarmSoundService(enabled: false),
      backgroundService: HourlyBackgroundService(enabled: false),
      clock: () => fakeNow,
    );
  });

  tearDown(() async {
    sensorProvider.dispose();
    bleProvider.dispose();
    await sensorDataService.dispose();
    await bleService.dispose();
    await databaseService.close();
  });

  test('starts in 3-min OLD DATA live mode, holds samples in memory before DB storage, and stops duplicate timers',
      () async {
    await sensorProvider.initialize();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(sensorProvider.isInitialized, isTrue);
    expect(sensorProvider.isDemoMode, isTrue);
    expect(sensorProvider.sensorMeasurementInterval, equals(const Duration(minutes: 3)));
    expect(sensorProvider.latestReading, isNotNull);
    expect(sensorProvider.latestReading!.isSimulated, isTrue);
    expect(sensorProvider.hardwareBatteryPercent, isNull);
    expect(sensorProvider.oldDataAccumulator.sampleCount, equals(1));
    // Intermediate 3-minute sample stays in temporary memory until storage interval expires.
    expect(sensorProvider.historyReadings, isEmpty);

    // Calling startDemoMode twice must not wipe or double-start timer state.
    final initialPackets = sensorProvider.packetCount;
    sensorDataService.startDemoMode();
    expect(sensorProvider.packetCount, equals(initialPackets));

    await sensorProvider.setDemoMode(false);
    expect(sensorDataService.isDemoRunning, isFalse);
  });

  test('separates parsing errors vs storage errors and bounds chart points',
      () async {
    await sensorProvider.initialize();
    await sensorProvider.setDemoMode(false);

    // 1. Trigger a JSON parsing error.
    await sensorDataService.ingestBleBytes(
      utf8.encode('{"bad":true}'),
      deviceId: '00:11:22:33:44:55',
      deviceName: 'MICROGLU_ESP32',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sensorProvider.parseErrorCount, equals(1));
    expect(sensorProvider.storageErrorCount, equals(0));
    expect(sensorProvider.errorCount, equals(1));

    // 2. Trigger a SQLite storage error (still publishes reading live!).
    databaseService.failInserts = true;
    await sensorDataService.ingestBleBytes(
      utf8.encode('{"sensor_value":129.0,"status":"active"}'),
      deviceId: '00:11:22:33:44:55',
      deviceName: 'MICROGLU_ESP32',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sensorProvider.storageErrorCount, equals(1));
    expect(sensorProvider.parseErrorCount, equals(1));
    expect(sensorProvider.errorCount, equals(2));
    databaseService.failInserts = false;

    // 3. Push > maxLiveChartPoints valid packets.
    for (var i = 0; i < AppConfig.maxLiveChartPoints + 10; i++) {
      await sensorDataService.ingestBleBytes(
        utf8.encode('{"sensor_value":${120 + (i % 5)},"status":"active"}'),
        deviceId: '00:11:22:33:44:55',
        deviceName: 'MICROGLU_ESP32',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(
      sensorProvider.liveReadings.length,
      equals(AppConfig.maxLiveChartPoints),
    );
    expect(sensorProvider.latestReading!.isSimulated, isFalse);
  });

  test('tracks data freshness and flags stale readings beyond timeout',
      () async {
    await sensorProvider.initialize();
    await sensorProvider.setDemoMode(false);
    await sensorProvider.updateStaleTimeoutSeconds(8);

    await sensorDataService.ingestBleBytes(
      utf8.encode('{"sensor_value":123.4,"status":"active"}'),
      deviceId: 'ESP32',
      deviceName: 'MICROGLU_ESP32',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(sensorProvider.lastPacketReceivedAt, equals(fakeNow));
    expect(sensorProvider.isDataStale, isFalse);
    expect(sensorProvider.secondsSinceLastPacket, equals(0));

    // Advance clock past configurable 8s threshold without new packets.
    fakeNow = fakeNow.add(const Duration(seconds: 9));
    sensorProvider.checkFreshness();

    expect(sensorProvider.secondsSinceLastPacket, equals(9));
    expect(sensorProvider.isDataStale, isTrue);

    // Clearing reading history keeps profile & stale timeout preferences intact.
    await sensorProvider.updateUserProfile(
      userName: 'Jagan Kishor A K',
      studyProfileId: 'MicroGlu-Test',
    );
    await sensorProvider.updateThemeStyle(MicroGluThemeStyle.softSlate);
    await sensorProvider.clearHistory();
    expect(sensorProvider.userName, equals('Jagan Kishor A K'));
    expect(sensorProvider.staleTimeoutSeconds, equals(8));
    expect(sensorProvider.themeStyle, equals(MicroGluThemeStyle.softSlate));

    // Verify startMonitoring / stopMonitoring controls cleanly toggle capture.
    await sensorProvider.stopMonitoring();
    expect(sensorProvider.isMonitoringPaused, isTrue);
    await sensorProvider.startMonitoring();
    expect(sensorProvider.isMonitoringPaused, isFalse);

    // Verify BLE Hardware telemetry stays separated from MANUAL & OLD DATA.
    await sensorProvider.setDemoMode(false);
    await sensorDataService.ingestBleBytes(
      utf8.encode('{"sensor_value":118.5,"status":"active"}'),
      deviceId: '66:77:88:99:AA:BB',
      deviceName: 'Pixel Peripheral',
      isAndroidTestPeripheral: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sensorProvider.latestReading!.isSimulated, isFalse);
    expect(sensorProvider.latestReading!.isBleHardware, isTrue);
    expect(sensorProvider.latestReading!.sourceTag, equals('BLE HARDWARE'));
    expect(sensorProvider.latestReading!.toCsvRow(), contains('BLE HARDWARE'));
  });

  test('evaluates limits (100-150 defaults), saves manual readings, handles alarms & persistence',
      () async {
    await sensorProvider.initialize();
    await sensorProvider.setDemoMode(false);

    // Initial example limits default to 100 and 150.
    expect(sensorProvider.lowerThreshold, equals(100.0));
    expect(sensorProvider.upperThreshold, equals(150.0));

    // Reject invalid threshold range where lower >= upper.
    final validationErr = await sensorProvider.updateThresholds(
      lower: 150.0,
      upper: 120.0,
    );
    expect(validationErr, isNotNull);

    // Valid custom configuration.
    final okErr = await sensorProvider.updateThresholds(
      lower: 80.0,
      upper: 160.0,
    );
    expect(okErr, isNull);
    expect(sensorProvider.lowerThreshold, equals(80.0));
    expect(sensorProvider.upperThreshold, equals(160.0));

    // Boundary readings (exact 80.0 and 160.0) and middle reading stay within range.
    for (final v in <double>[80.0, 120.0, 160.0]) {
      await sensorDataService.ingestBleBytes(
        utf8.encode('{"sensor_value":$v,"status":"active"}'),
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sensorProvider.thresholdAlertLevel, ThresholdAlertLevel.normal);
      expect(
        sensorProvider.alertStatusHeadline,
        equals('READING WITHIN CONFIGURED RANGE'),
      );
      expect(sensorProvider.isAlarmPlaying, isFalse);
    }
    expect(sensorProvider.alertHistory, isEmpty);

    // High reading (> upper) -> HIGH READING DETECTED + alarm playing + alert saved.
    await sensorDataService.ingestBleBytes(
      utf8.encode('{"sensor_value":195.0,"status":"active"}'),
      deviceId: 'ESP32',
      deviceName: 'MICROGLU_ESP32',
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(sensorProvider.thresholdAlertLevel, ThresholdAlertLevel.high);
    expect(sensorProvider.alertStatusHeadline, equals('HIGH READING DETECTED'));
    expect(sensorProvider.isAlarmPlaying, isTrue);
    expect(sensorProvider.alertHistory.length, equals(1));
    expect(sensorProvider.alertHistory.first.severity, AlertSeverity.high);
    expect(sensorProvider.alertHistory.first.source, 'BLE HARDWARE');

    // Stop Alarm stops sound cleanly while keeping banner visible until acknowledged/normal.
    await sensorProvider.stopAlarm();
    expect(sensorProvider.isAlarmPlaying, isFalse);
    expect(sensorProvider.thresholdAlertLevel, ThresholdAlertLevel.high);

    // Acknowledge stops/acknowledges in DB too.
    await sensorProvider.acknowledgeAlert();
    expect(sensorProvider.isAlertAcknowledged, isTrue);
    expect(sensorProvider.alertHistory.first.acknowledged, isTrue);

    // Low manual reading (< lower) -> saved as MANUAL, evaluates independently, plays LOW READING DETECTED.
    final manual = await sensorProvider.addManualReading(
      value: 52.0,
      timestamp: DateTime(2026, 12, 22, 10, 15),
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(manual.sourceTag, equals('MANUAL'));
    expect(sensorProvider.thresholdAlertLevel, ThresholdAlertLevel.low);
    expect(sensorProvider.alertStatusHeadline, equals('LOW READING DETECTED'));
    expect(sensorProvider.isAlarmPlaying, isTrue);
    expect(sensorProvider.alertHistory.first.severity, AlertSeverity.low);
    expect(sensorProvider.alertHistory.first.source, 'MANUAL');

    // Return to range -> clears alarm and restores READING WITHIN CONFIGURED RANGE.
    await sensorProvider.addManualReading(
      value: 125.0,
      timestamp: DateTime(2026, 12, 22, 10, 20),
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(sensorProvider.thresholdAlertLevel, ThresholdAlertLevel.normal);
    expect(
      sensorProvider.alertStatusHeadline,
      equals('READING WITHIN CONFIGURED RANGE'),
    );
    expect(sensorProvider.isAlarmPlaying, isFalse);

    // Test Alarm button triggers test alert without polluting sensor readings history.
    final readingCountBeforeTest = sensorProvider.totalStoredCount;
    await sensorProvider.triggerTestAlarm(high: true);
    expect(sensorProvider.isAlarmPlaying, isTrue);
    expect(sensorProvider.activeAlertEvent?.isTest, isTrue);
    expect(sensorProvider.totalStoredCount, equals(readingCountBeforeTest));

    // Old Data Reset clears only OLD DATA records while preserving MANUAL & BLE HARDWARE.
    await sensorProvider.startOldData();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await sensorProvider.resetOldData();
    expect(sensorProvider.isOldDataGenerating, isFalse);
    final remainingOld = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.oldData,
    );
    final remainingManual = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.manualOnly,
    );
    expect(remainingOld, isEmpty);
    expect(remainingManual.length, equals(2));

    // Restart persistence check: new SensorProvider restores saved limits 80 & 160!
    final restartedProvider = SensorProvider(
      sensorDataService: sensorDataService,
      databaseService: databaseService,
      bleProvider: bleProvider,
      alarmSoundService: AlarmSoundService(enabled: false),
      backgroundService: HourlyBackgroundService(enabled: false),
      clock: () => fakeNow,
    );
    addTearDown(restartedProvider.dispose);
    await restartedProvider.initialize();
    await restartedProvider.pauseOldData();
    expect(restartedProvider.lowerThreshold, equals(80.0));
    expect(restartedProvider.upperThreshold, equals(160.0));
    expect(restartedProvider.alertHistory, isNotEmpty);
  });

  test('disconnection raises one-shot alert, hides stale live readout, and reconnect restores link',
      () async {
    final adapter = _TestBleAdapter();
    final testBleService = BleService(
      enablePlatformStreams: false,
      adapter: adapter,
      requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'OK',
      ),
      reconnectDelay: const Duration(milliseconds: 40),
    );
    final testBleProvider = BleProvider(bleService: testBleService);
    final testSensorProvider = SensorProvider(
      sensorDataService: sensorDataService,
      databaseService: databaseService,
      bleProvider: testBleProvider,
      alarmSoundService: AlarmSoundService(enabled: false),
      backgroundService: HourlyBackgroundService(enabled: false),
      clock: () => fakeNow,
    );
    addTearDown(() async {
      testSensorProvider.dispose();
      testBleProvider.dispose();
      await testBleService.dispose();
    });

    await testSensorProvider.initialize();
    await testSensorProvider.setDemoMode(false);

    final target = BleDeviceModel(
      remoteId: 'AA:BB:CC:DD:EE:FF',
      name: 'MICROGLU_ESP32',
      rssi: -50,
      advertisedServiceUuids: const <String>[BleConfig.defaultServiceUuid],
      lastSeen: fakeNow,
      isMicroGluTarget: true,
    );
    final connected = await testBleProvider.connectToDevice(target);
    expect(connected, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Waiting period elapses before ESP32 emits its scheduled measurement.
    fakeNow = fakeNow.add(const Duration(hours: 1));
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":134.5,"status":"active"}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(testSensorProvider.latestReading, isNotNull);
    expect(testSensorProvider.historyReadings, isNotEmpty);

    // Unexpected drop: alerts once, stops displaying old reading as live, preserves history!
    adapter.currentConn!.triggerDrop('GATT link lost');
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(testBleProvider.isUnexpectedlyDisconnected, isTrue);
    expect(
      testBleProvider.lastConnectionAlert,
      BleAlertType.unexpectedDisconnect,
    );
    expect(testBleProvider.connectionAlertEventId, equals(1));
    expect(testSensorProvider.latestReading, isNull);
    expect(testSensorProvider.historyReadings, isNotEmpty);

    // Auto-reconnect restores link and emits connection-restored alert.
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(testBleProvider.isConnected, isTrue);
    expect(testBleProvider.isUnexpectedlyDisconnected, isFalse);
    expect(testBleProvider.lastConnectionAlert, BleAlertType.reconnected);
    expect(testBleProvider.connectionAlertEventId, equals(2));
  });

  test(
      '1-minute BLE live monitoring + configurable DB storage summary (90m/60m/30m/120m): buffers intermediate reads, triggers immediate non-repeating alerts, saves 1 summary, and preserves disconnect safety',
      () async {
    var clockNow = DateTime(2026, 12, 22, 10, 0, 0);
    final adapter = _TestBleAdapter();
    final testBleService = BleService(
      enablePlatformStreams: false,
      adapter: adapter,
       requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'OK',
      ),
      reconnectDelay: const Duration(hours: 2),
    );
    final testBleProvider = BleProvider(bleService: testBleService);
    final prefs = await SharedPreferences.getInstance();
    final dualSensor = SensorProvider(
      sensorDataService: sensorDataService,
      databaseService: databaseService,
      bleProvider: testBleProvider,
      alarmSoundService: AlarmSoundService(enabled: false),
      backgroundService: HourlyBackgroundService(enabled: false),
      preferences: prefs,
      clock: () => clockNow,
    );
    addTearDown(() async {
      dualSensor.dispose();
      testBleProvider.dispose();
      await testBleService.dispose();
    });

    await dualSensor.initialize();
    await dualSensor.setDemoMode(false);
    expect(dualSensor.sensorMeasurementInterval, equals(const Duration(minutes: 3)));
    expect(dualSensor.storageInterval, equals(const Duration(hours: 1)));
    expect(dualSensor.formattedCountdown, equals('DEVICE DISCONNECTED'));

    // Select 1 Hour 30 Minutes (5400s) History Storage Interval.
    await dualSensor.updateReadingInterval(SensorReadingInterval.oneHourThirtyMinutes);
    expect(dualSensor.storageInterval, equals(const Duration(minutes: 90)));

    final target = BleDeviceModel(
      remoteId: 'AA:BB:CC:DD:EE:01',
      name: 'MICROGLU_ESP32',
      rssi: -48,
      advertisedServiceUuids: const <String>[BleConfig.defaultServiceUuid],
      lastSeen: clockNow,
      isMicroGluTarget: true,
    );
    // Connecting at 10:00 AM schedules 3-min measurements & 11:30 AM History summary save.
    expect(await testBleProvider.connectToDevice(target), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(adapter.currentConn!.readCount, equals(0));
    expect(
      dualSensor.nextScheduledReadingAt,
      equals(DateTime(2026, 12, 22, 11, 30, 0)),
    );

    // 10:03 AM -> 1st 3-minute reading (120.0): live UI & graph update immediately; 0 History rows!
    clockNow = DateTime(2026, 12, 22, 10, 3, 0);
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":120.0,"status":"active"}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(dualSensor.latestReading?.sensorValue, closeTo(120.0, 0.001));
    expect(dualSensor.liveReadings.length, equals(1));
    expect(dualSensor.bleAccumulator.sampleCount, equals(1));
    expect(
      await databaseService.getReadings(sourceFilter: ReadingSourceFilter.bleHardwareOnly),
      isEmpty,
    );

    // 10:03:02 AM -> Burst duplicate 2s later MUST be ignored!
    clockNow = DateTime(2026, 12, 22, 10, 3, 2);
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":999.0,"status":"active"}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(dualSensor.bleAccumulator.sampleCount, equals(1));
    expect(dualSensor.latestReading?.sensorValue, closeTo(120.0, 0.001));

    // 10:06 AM -> HIGH reading (168.0): triggers immediate HIGH alarm WITHOUT waiting 90 min!
    clockNow = DateTime(2026, 12, 22, 10, 6, 0);
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":168.0,"status":"active"}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(dualSensor.thresholdAlertLevel, ThresholdAlertLevel.high);
    expect(dualSensor.isAlarmPlaying, isTrue);
    expect(dualSensor.alertHistory.length, equals(1));
    await dualSensor.stopAlarm();
    expect(dualSensor.isAlarmPlaying, isFalse);

    // 10:09 AM -> Still continuously HIGH (170.0): updates live banner & graph WITHOUT repeating alarm!
    clockNow = DateTime(2026, 12, 22, 10, 9, 0);
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":170.0,"status":"active"}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(dualSensor.thresholdAlertLevel, ThresholdAlertLevel.high);
    expect(dualSensor.isAlarmPlaying, isFalse);
    expect(dualSensor.alertHistory.length, equals(1));

    // 10:12 AM -> Normal reading (110.0) restores NORMAL; DB still has 0 BLE rows!
    clockNow = DateTime(2026, 12, 22, 10, 12, 0);
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":110.0,"status":"active"}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(dualSensor.thresholdAlertLevel, ThresholdAlertLevel.normal);
    expect(
      await databaseService.getReadings(sourceFilter: ReadingSourceFilter.bleHardwareOnly),
      isEmpty,
    );

    // Temporary BLE disconnect at 10:14 AM and reconnect at 10:20 AM: preserves accumulated 4 samples!
    clockNow = DateTime(2026, 12, 22, 10, 14, 0);
    await testBleProvider.disconnect();
    expect(dualSensor.bleAccumulator.sampleCount, equals(4));
    clockNow = DateTime(2026, 12, 22, 10, 20, 0);
    expect(await testBleProvider.connectToDevice(target), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(dualSensor.bleAccumulator.sampleCount, equals(4));
    expect(
      dualSensor.nextScheduledReadingAt,
      equals(DateTime(2026, 12, 22, 11, 30, 0)),
    );

    // Manual entry at 10:22 AM saves IMMEDIATELY regardless of 90-minute History storage interval!
    clockNow = DateTime(2026, 12, 22, 10, 22, 0);
    await dualSensor.addManualReading(value: 118.0, timestamp: clockNow);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(
      (await databaseService.getReadings(sourceFilter: ReadingSourceFilter.manualOnly)).length,
      equals(1),
    );

    // 11:30 AM (90-min mark) -> final 3-min reading (130.0) triggers ONE History summary record!
    // Samples: [120, 168, 170, 110, 130] -> Latest=130, Min=110, Max=170, Avg=139.6, Count=5.
    clockNow = DateTime(2026, 12, 22, 11, 30, 0);
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":130.0,"status":"active"}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
    var hwRecords = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.bleHardwareOnly,
    );
    expect(hwRecords.length, equals(1));
    final summary = hwRecords.first;
    expect(summary.isIntervalSummary, isTrue);
    expect(summary.sensorValue, closeTo(130.0, 0.001)); // Actual latest kept separate!
    expect(summary.avgValue, closeTo(139.6, 0.01));
    expect(summary.maxValue, closeTo(170.0, 0.001));
    expect(summary.minValue, closeTo(110.0, 0.001));
    expect(summary.sampleCount, equals(5));
    expect(summary.storageIntervalSeconds, equals(5400));
    expect(summary.windowStartTimestamp, isNotNull);
    expect(summary.timestamp, equals(DateTime(2026, 12, 22, 11, 30, 0)));
    expect(
      dualSensor.nextScheduledReadingAt,
      equals(DateTime(2026, 12, 22, 13, 0, 0)),
    );
    expect(dualSensor.bleAccumulator.sampleCount, equals(0));
    // Live graph continues displaying readings smoothly across the saved boundary!
    expect(dualSensor.liveReadings.isNotEmpty, isTrue);

    // Disconnect past 1:00 PM storage window with 0 valid readings -> logs missed slot, 0 fake rows!
    clockNow = DateTime(2026, 12, 22, 11, 35, 0);
    await testBleProvider.disconnect();
    clockNow = DateTime(2026, 12, 22, 13, 10, 0);
    await dualSensor.evaluateScheduledCollectionTick();
    expect(dualSensor.missedIntervals.length, equals(1));
    hwRecords = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.bleHardwareOnly,
    );
    expect(hwRecords.length, equals(1));
  });

  test(
      'Section 9 dev 10s measurement interval check: 10s live monitoring, immediate alerts, 30s summary storage, and production 60s restoration',
      () async {
    var clockNow = DateTime(2026, 12, 22, 16, 0, 0);
    final adapter = _TestBleAdapter();
    final testBleService = BleService(
      enablePlatformStreams: false,
      adapter: adapter,
      requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'OK',
      ),
      reconnectDelay: const Duration(hours: 1),
    );
    final testBleProvider = BleProvider(bleService: testBleService);
    final devSensor = SensorProvider(
      sensorDataService: sensorDataService,
      databaseService: databaseService,
      bleProvider: testBleProvider,
      alarmSoundService: AlarmSoundService(enabled: false),
      backgroundService: HourlyBackgroundService(enabled: false),
      measurementIntervalOverride: const Duration(seconds: 10),
      storageIntervalOverride: const Duration(seconds: 30),
      clock: () => clockNow,
    );
    addTearDown(() async {
      devSensor.dispose();
      testBleProvider.dispose();
      await testBleService.dispose();
    });

    await devSensor.initialize();
    await devSensor.setDemoMode(false);

    // Calling startMonitoring while disconnected MUST NOT enable 2s simulation!
    await devSensor.startMonitoring();
    expect(devSensor.isDemoMode, isFalse);
    expect(devSensor.isOldDataGenerating, isFalse);
    expect(testBleProvider.androidPeripheralIntervalSeconds, equals(180));

    final target = BleDeviceModel(
      remoteId: 'AA:BB:CC:DD:EE:10',
      name: 'MICROGLU_ESP32',
      rssi: -42,
      advertisedServiceUuids: const <String>[BleConfig.defaultServiceUuid],
      lastSeen: clockNow,
      isMicroGluTarget: true,
    );
    expect(await testBleProvider.connectToDevice(target), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // At 10s (120.0) & 20s (165.0 - HIGH!): Live updates & alert immediately, 0 DB saves!
    clockNow = DateTime(2026, 12, 22, 16, 0, 10);
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":120.0}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(devSensor.latestReading?.sensorValue, closeTo(120.0, 0.001));
    expect(
      await databaseService.getReadings(sourceFilter: ReadingSourceFilter.bleHardwareOnly),
      isEmpty,
    );

    clockNow = DateTime(2026, 12, 22, 16, 0, 20);
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":165.0}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(devSensor.thresholdAlertLevel, ThresholdAlertLevel.high);
    expect(devSensor.bleAccumulator.sampleCount, equals(2));
    expect(
      await databaseService.getReadings(sourceFilter: ReadingSourceFilter.bleHardwareOnly),
      isEmpty,
    );

    // At 30s (135.0): Summary record saved cleanly (latest=135, avg=140, high=165, low=120, n=3)!
    clockNow = DateTime(2026, 12, 22, 16, 0, 30);
    adapter.currentConn!.emitBytes(
      utf8.encode('{"packet_type":"measurement","sensor_value":135.0}\n'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
    final saved = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.bleHardwareOnly,
    );
    expect(saved.length, equals(1));
    expect(saved.first.sensorValue, closeTo(135.0, 0.001));
    expect(saved.first.avgValue, closeTo(140.0, 0.001));
    expect(saved.first.maxValue, closeTo(165.0, 0.001));
    expect(saved.first.minValue, closeTo(120.0, 0.001));
    expect(saved.first.sampleCount, equals(3));
    expect(adapter.currentConn!.readCount, equals(0));

    // Confirm production configuration uses fixed 180s (3-min) measurement + 4 DB storage options.
    expect(
      AppConfig.fixedSensorMeasurementInterval,
      equals(const Duration(seconds: 180)),
    );
    expect(
      SensorReadingInterval.values.map((e) => e.seconds).toList(),
      equals(<int>[1800, 3600, 5400, 7200]),
    );
  });

  test(
      'OLD DATA dual-interval behavior: 3-minute simulated live updates in temp memory, single summary saved per storage interval, safe restart recovery',
      () async {
    var oldClock = DateTime(2026, 12, 22, 10, 0, 0);
    final oldDataSvc = SensorDataService(
      databaseService: databaseService,
      clock: () => oldClock,
    );
    final prefs = await SharedPreferences.getInstance();
    final oldProvider = SensorProvider(
      sensorDataService: oldDataSvc,
      databaseService: databaseService,
      bleProvider: bleProvider,
      alarmSoundService: AlarmSoundService(enabled: false),
      backgroundService: HourlyBackgroundService(enabled: false),
      preferences: prefs,
      clock: () => oldClock,
    );
    addTearDown(() async {
      oldProvider.dispose();
      await oldDataSvc.dispose();
    });

    await oldProvider.initialize();
    await Future<void>.delayed(const Duration(milliseconds: 25));

    // Select 30 Minutes (1800s) History storage; 3-minute live cadence stays fixed at 180s!
    await oldProvider.updateReadingInterval(SensorReadingInterval.thirtyMinutes);
    expect(oldProvider.sensorMeasurementInterval, equals(const Duration(minutes: 3)));
    expect(oldProvider.oldDataAccumulator.sampleCount, equals(1));
    expect(
      await databaseService.getReadings(sourceFilter: ReadingSourceFilter.oldData),
      isEmpty,
    );

    // At 10:00:30 and 10:01:00: NO premature 3-min reading and NO DB write.
    oldClock = DateTime(2026, 12, 22, 10, 1, 0);
    await oldProvider.evaluateScheduledCollectionTick();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(oldProvider.oldDataAccumulator.sampleCount, equals(1));
    expect(
      await databaseService.getReadings(sourceFilter: ReadingSourceFilter.oldData),
      isEmpty,
    );

    // At 10:03:00 and 10:06:00: 3-minute live updates occur in memory ONLY!
    oldClock = DateTime(2026, 12, 22, 10, 3, 0);
    await oldProvider.evaluateScheduledCollectionTick();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(oldProvider.oldDataAccumulator.sampleCount, equals(2));
    expect(
      await databaseService.getReadings(sourceFilter: ReadingSourceFilter.oldData),
      isEmpty,
    );

    oldClock = DateTime(2026, 12, 22, 10, 6, 0);
    await oldProvider.evaluateScheduledCollectionTick();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(oldProvider.oldDataAccumulator.sampleCount, equals(3));

    // App restart mid-interval (10:07:00) preserves the 3 accumulated samples safely!
    oldClock = DateTime(2026, 12, 22, 10, 7, 0);
    final midRestartSvc = SensorDataService(
      databaseService: databaseService,
      clock: () => oldClock,
    );
    final midRestartProv = SensorProvider(
      sensorDataService: midRestartSvc,
      databaseService: databaseService,
      bleProvider: bleProvider,
      alarmSoundService: AlarmSoundService(enabled: false),
      backgroundService: HourlyBackgroundService(enabled: false),
      preferences: prefs,
      clock: () => oldClock,
    );
    addTearDown(() async {
      midRestartProv.dispose();
      await midRestartSvc.dispose();
    });
    await midRestartProv.initialize();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(midRestartProv.oldDataAccumulator.sampleCount, equals(3));
    expect(
      await databaseService.getReadings(sourceFilter: ReadingSourceFilter.oldData),
      isEmpty,
    );

    // At 10:30:00 (30-min History storage mark) -> saves ONE OLD DATA summary with Start & End!
    oldClock = DateTime(2026, 12, 22, 10, 30, 0);
    await midRestartProv.evaluateScheduledCollectionTick();
    await Future<void>.delayed(const Duration(milliseconds: 25));
    final oldSaved = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.oldData,
    );
    expect(oldSaved.length, equals(1));
    expect(oldSaved.first.isIntervalSummary, isTrue);
    expect(oldSaved.first.sampleCount, greaterThanOrEqualTo(3));
    expect(oldSaved.first.storageIntervalSeconds, equals(1800));
    expect(oldSaved.first.windowStartTimestamp, isNotNull);
    expect(oldSaved.first.avgValue, isNotNull);
    expect(oldSaved.first.minValue, isNotNull);
    expect(oldSaved.first.maxValue, isNotNull);
  });

  test(
      'startup migration cleans legacy rapid OLD DATA while preserving MANUAL, BLE HARDWARE & valid summaries, and DB storage interval persists across restart',
      () async {
    final clock = DateTime(2026, 12, 22, 19, 50, 0);
    // Pre-populate legacy 2s OLD DATA + MANUAL + BLE HARDWARE + 1 valid 1h OLD DATA summary
    for (final sec in <int>[31, 33, 35, 37, 39]) {
      await databaseService.insertReading(
        SensorReading(
          sensorValue: 122.0 + sec * 0.1,
          timestamp: DateTime(2026, 12, 22, 19, 42, sec),
          status: 'old_data',
          isSimulated: true,
          deviceId: 'OLD_DATA_SAMPLE',
          deviceName: 'Old Data Sample',
        ),
      );
    }
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 126.4,
        timestamp: DateTime(2026, 12, 22, 18, 0, 0),
        status: 'old_data',
        isSimulated: true,
        deviceId: 'OLD_DATA_SAMPLE',
        deviceName: 'Old Data Sample',
        avgValue: 124.2,
        minValue: 118.0,
        maxValue: 129.5,
        sampleCount: 60,
        storageIntervalSeconds: 3600,
      ),
    );
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 141.0,
        timestamp: DateTime(2026, 12, 22, 19, 42, 32),
        status: 'manual',
        isSimulated: false,
        deviceId: 'MANUAL_ENTRY',
        deviceName: 'Manual Entry',
      ),
    );
    await databaseService.insertReading(
      SensorReading(
        sensorValue: 119.5,
        timestamp: DateTime(2026, 12, 22, 19, 42, 34),
        status: 'active',
        isSimulated: false,
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
      ),
    );

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final svc = SensorDataService(
      databaseService: databaseService,
      clock: () => clock,
    );
    final prov = SensorProvider(
      sensorDataService: svc,
      databaseService: databaseService,
      bleProvider: bleProvider,
      alarmSoundService: AlarmSoundService(enabled: false),
      backgroundService: HourlyBackgroundService(enabled: false),
      preferences: prefs,
      clock: () => clock,
    );
    addTearDown(() async {
      prov.dispose();
      await svc.dispose();
    });

    await prov.initialize();
    await Future<void>.delayed(const Duration(milliseconds: 25));

    // Legacy 2s rows were removed; valid 18:00 summary, MANUAL, and BLE HARDWARE remain untouched.
    final oldRows = await databaseService.getReadings(
      sourceFilter: ReadingSourceFilter.oldData,
    );
    expect(oldRows.length, equals(1));
    expect(oldRows.first.timestamp, equals(DateTime(2026, 12, 22, 18, 0, 0)));
    expect(oldRows.first.sampleCount, equals(60));
    expect(
      (await databaseService.getReadings(sourceFilter: ReadingSourceFilter.manualOnly)).length,
      equals(1),
    );
    expect(
      (await databaseService.getReadings(sourceFilter: ReadingSourceFilter.bleHardwareOnly)).length,
      equals(1),
    );

    // Select 2 Hours DB storage and verify persistence across restart while measurement stays 1 min.
    await prov.updateReadingInterval(SensorReadingInterval.twoHours);
    final restartedSvc = SensorDataService(
      databaseService: databaseService,
      clock: () => clock,
    );
    final restartedProv = SensorProvider(
      sensorDataService: restartedSvc,
      databaseService: databaseService,
      bleProvider: bleProvider,
      alarmSoundService: AlarmSoundService(enabled: false),
      backgroundService: HourlyBackgroundService(enabled: false),
      preferences: prefs,
      clock: () => clock,
    );
    addTearDown(() async {
      restartedProv.dispose();
      await restartedSvc.dispose();
    });
    await restartedProv.initialize();
    expect(restartedProv.readingInterval, SensorReadingInterval.twoHours);
    expect(restartedProv.storageInterval, const Duration(hours: 2));
    expect(restartedProv.sensorMeasurementInterval, const Duration(minutes: 3));
  });
}
