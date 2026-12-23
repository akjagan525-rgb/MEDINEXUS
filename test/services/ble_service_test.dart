import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:microglu_app/config/ble_config.dart';
import 'package:microglu_app/models/ble_device_model.dart';
import 'package:microglu_app/models/ble_diagnostics.dart';
import 'package:microglu_app/providers/ble_provider.dart';
import 'package:microglu_app/services/ble_service.dart';
import 'package:microglu_app/utils/permissions.dart';

class _FakeGattConnection implements BleGattConnection {
  final StreamController<List<int>> _bytesController =
      StreamController<List<int>>.broadcast();
  final StreamController<int?> _batteryController =
      StreamController<int?>.broadcast();
  final StreamController<BleDisconnectEvent> _disconnectController =
      StreamController<BleDisconnectEvent>.broadcast();

  bool closed = false;
  List<int> nextReadBytes = utf8.encode('{"sensor_value":121.5,"status":"read"}');
  final List<List<int>> writtenCommands = <List<int>>[];

  @override
  Stream<List<int>> get telemetryBytesStream => _bytesController.stream;

  @override
  Stream<int?> get batteryStream => _batteryController.stream;

  @override
  Stream<BleDisconnectEvent> get disconnectStream =>
      _disconnectController.stream;

  @override
  Stream<BleCharacteristicCapabilities> get capabilitiesStream =>
      const Stream<BleCharacteristicCapabilities>.empty();

  @override
  BleCharacteristicCapabilities get capabilities =>
      const BleCharacteristicCapabilities(
        supportsRead: true,
        supportsWrite: true,
        supportsNotify: true,
        notificationsEnabled: true,
        serviceDiscovered: true,
        characteristicDiscovered: true,
        discoveredServiceCount: 2,
        discoveredCharacteristicCount: 1,
        serviceStatus: 'Discovered (2 services)',
        characteristicStatus: 'Discovered (1 chars)',
        subscriptionStatus: 'Subscribed (NOTIFY)',
      );

  @override
  Future<void> selectCharacteristic(
    String serviceUuid,
    String characteristicUuid,
  ) async {}

  @override
  Future<List<int>?> readCharacteristicValue() async => nextReadBytes;

  @override
  Future<List<int>?> readSpecificCharacteristic(
    String serviceUuid,
    String characteristicUuid,
  ) async =>
      nextReadBytes;

  @override
  Future<void> writeCharacteristicValue(
    List<int> bytes, {
    bool withResponse = true,
  }) async {
    writtenCommands.add(bytes);
  }

  @override
  Future<void> writeSpecificCharacteristic(
    String serviceUuid,
    String characteristicUuid,
    List<int> bytes, {
    bool withResponse = true,
  }) async {
    writtenCommands.add(bytes);
  }

  void emitBytes(List<int> bytes) => _bytesController.add(bytes);

  void emitBattery(int? level) => _batteryController.add(level);

  void emitUnexpectedDisconnect([String? reason]) {
    _disconnectController.add(BleDisconnectEvent(reason: reason));
  }

  @override
  Future<void> close() async {
    closed = true;
    await _bytesController.close();
    await _batteryController.close();
    await _disconnectController.close();
  }
}

class _FakeBleAdapter implements BleAdapter {
  bool supported = true;
  bool scanning = false;
  bool webMode = false;
  bool throwCancelledOnScan = false;
  BleEnvironmentDiagnostics customDiagnostics =
      const BleEnvironmentDiagnostics.initial(
    browserName: 'Google Chrome',
    isWeb: true,
    isSecureContext: true,
    hasNavigatorBluetooth: true,
    isBrowserSupported: true,
    bluetoothAvailable: true,
    permissionBlocked: false,
    permissionState: 'granted',
    statusSummary: 'Web Bluetooth ready (Google Chrome).',
  );
  BleDeviceModel? webChosenDevice;

  BluetoothAdapterState adapterState = BluetoothAdapterState.on;
  int startScanCalls = 0;
  int connectCalls = 0;
  Object? connectError;
  _FakeGattConnection? nextConnection;

  final StreamController<BluetoothAdapterState> _adapterController =
      StreamController<BluetoothAdapterState>.broadcast();
  final StreamController<bool> _scanningController =
      StreamController<bool>.broadcast();
  final StreamController<List<BleDeviceModel>> _scanResultsController =
      StreamController<List<BleDeviceModel>>.broadcast();
  final StreamController<BleEnvironmentDiagnostics> _diagController =
      StreamController<BleEnvironmentDiagnostics>.broadcast();

  @override
  bool get isWeb => webMode;

  @override
  bool get requiresUserGestureForScan => webMode;

  @override
  bool get supportsPlatformStreams => true;

  @override
  bool get isAndroid => !webMode;

  @override
  BleEnvironmentDiagnostics get currentDiagnostics => customDiagnostics;

  @override
  Stream<BleEnvironmentDiagnostics> get diagnosticsStream =>
      _diagController.stream;

  @override
  Future<BleEnvironmentDiagnostics> diagnoseEnvironment() async =>
      customDiagnostics;

  @override
  Future<bool> isSupported() async => supported;

  @override
  BluetoothAdapterState get adapterStateNow => adapterState;

  @override
  Stream<BluetoothAdapterState> get adapterStateStream =>
      _adapterController.stream;

  @override
  bool get isScanningNow => scanning;

  @override
  Stream<bool> get isScanningStream => _scanningController.stream;

  @override
  Stream<List<BleDeviceModel>> scanResultsStream(RuntimeBleSettings settings) =>
      _scanResultsController.stream;

  @override
  Future<void> turnOn() async {
    adapterState = BluetoothAdapterState.on;
    _adapterController.add(BluetoothAdapterState.on);
  }

  @override
  Future<void> startScan({required Duration timeout}) async {
    startScanCalls++;
    scanning = true;
    _scanningController.add(true);
    if (throwCancelledOnScan) {
      scanning = false;
      _scanningController.add(false);
      throw const BleUserCancelledException('User cancelled chooser.');
    }
    if (webMode && webChosenDevice != null) {
      _scanResultsController.add(<BleDeviceModel>[webChosenDevice!]);
      scanning = false;
      _scanningController.add(false);
    }
  }

  @override
  Future<void> startScanWithSettings(RuntimeBleSettings settings) =>
      startScan(timeout: BleConfig.scanTimeout);

  @override
  Future<void> stopScan() async {
    scanning = false;
    _scanningController.add(false);
  }

  void emitScanResults(List<BleDeviceModel> results) {
    _scanResultsController.add(results);
  }

  @override
  Future<BleGattConnection> connectAndDiscover({
    required String remoteId,
    required String displayName,
    required RuntimeBleSettings settings,
    required Duration timeout,
    required VoidCallback onDiscovering,
  }) async {
    connectCalls++;
    final err = connectError;
    if (err != null) {
      throw err;
    }
    onDiscovering();
    nextConnection = _FakeGattConnection();
    return nextConnection!;
  }

  @override
  Future<void> dispose() async {
    await _adapterController.close();
    await _scanningController.close();
    await _scanResultsController.close();
    await _diagController.close();
  }
}

void main() {
  final targetDevice = BleDeviceModel(
    remoteId: 'AA:BB:CC:DD:EE:01',
    name: 'MICROGLU_ESP32',
    rssi: -58,
    isMicroGluTarget: true,
    advertisedServiceUuids: const <String>[BleConfig.defaultServiceUuid],
    lastSeen: DateTime(2026, 12, 14, 10, 0),
  );

  test('prevents duplicate scan calls and prioritizes MicroGlu target',
      () async {
    final adapter = _FakeBleAdapter();
    final service = BleService(
      adapter: adapter,
      requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'Granted',
      ),
    );
    final provider = BleProvider(bleService: service);

    await provider.startScan();
    await provider.startScan();
    expect(adapter.startScanCalls, equals(1));
    expect(provider.isScanning, isTrue);

    final other = BleDeviceModel(
      remoteId: '11:22:33:44:55:66',
      name: 'Other Sensor',
      rssi: -40,
      isMicroGluTarget: false,
      advertisedServiceUuids: const <String>[],
      lastSeen: DateTime(2026, 12, 14, 10, 0),
    );
    adapter.emitScanResults(<BleDeviceModel>[other, targetDevice]);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(provider.scanResults.length, equals(2));
    expect(provider.scanResults.first.remoteId, equals(targetDevice.remoteId));

    await provider.stopScan();
    expect(provider.isScanning, isFalse);

    provider.dispose();
    await service.dispose();
    await adapter.dispose();
  });

  test('surfaces disabled Bluetooth and permanently denied permission states',
      () async {
    final adapter = _FakeBleAdapter()
      ..adapterState = BluetoothAdapterState.off;

    var permResult = const BlePermissionResult(
      granted: false,
      permanentlyDenied: true,
      message: 'Permissions permanently denied.',
    );

    final service = BleService(
      adapter: adapter,
      requestPermissions: () async => permResult,
    );
    final provider = BleProvider(bleService: service);

    await provider.startScan();
    expect(provider.permissionGranted, isFalse);
    expect(provider.permissionPermanentlyDenied, isTrue);
    expect(provider.errorMessage, contains('permanently denied'));

    permResult = const BlePermissionResult(
      granted: true,
      permanentlyDenied: false,
      message: 'Granted',
    );
    await provider.startScan();
    expect(provider.permissionGranted, isTrue);
    expect(provider.errorMessage, contains('turned off'));

    provider.dispose();
    await service.dispose();
    await adapter.dispose();
  });

  test('handles connection timeout cleanly', () async {
    final adapter = _FakeBleAdapter()
      ..connectError = TimeoutException('BLE connect timeout');
    final service = BleService(
      adapter: adapter,
      requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'Granted',
      ),
    );
    final provider = BleProvider(bleService: service);

    final ok = await provider.connectToDevice(targetDevice);
    expect(ok, isFalse);
    expect(provider.status, equals(BleConnectionStatus.error));
    expect(provider.errorMessage, contains('timed out'));

    provider.dispose();
    await service.dispose();
    await adapter.dispose();
  });

  test('handles notifications, unexpected drop auto-reconnect, and manual stop',
      () async {
    final adapter = _FakeBleAdapter();
    final service = BleService(
      adapter: adapter,
      reconnectDelay: const Duration(milliseconds: 25),
      requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'Granted',
      ),
    );
    final provider = BleProvider(bleService: service);

    final receivedPackets = <List<int>>[];
    final sub = provider.incomingBytesStream.listen(receivedPackets.add);

    final connected = await provider.connectToDevice(targetDevice);
    expect(connected, isTrue);
    expect(provider.status, equals(BleConnectionStatus.connected));
    expect(adapter.connectCalls, equals(1));

    final firstConn = adapter.nextConnection!;
    firstConn.emitBattery(84);
    firstConn.emitBytes(utf8.encode('{"sensor_value":126.4}\n'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(provider.batteryPercent, equals(84));
    expect(receivedPackets.length, equals(1));

    // Trigger unexpected disconnect -> should auto-reconnect after 25ms.
    firstConn.emitUnexpectedDisconnect('Link supervision timeout');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(provider.status, equals(BleConnectionStatus.reconnecting));

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(adapter.connectCalls, equals(2));
    expect(provider.status, equals(BleConnectionStatus.connected));

    // Manual disconnect prevents further reconnection even if connection closes.
    final secondConn = adapter.nextConnection!;
    await provider.disconnect();
    expect(provider.status, equals(BleConnectionStatus.disconnected));
    expect(secondConn.closed, isTrue);

    await sub.cancel();
    provider.dispose();
    await service.dispose();
    await adapter.dispose();
  });

  test('supports Web Bluetooth unnamed peripheral selection, read, write, and lifecycle states',
      () async {
    final unnamedPeripheral = BleDeviceModel(
      remoteId: 'web-dev-123',
      name: '',
      rssi: 0,
      rssiAvailable: false,
      autoSelectConnect: true,
      isMicroGluTarget: false,
      advertisedServiceUuids: const <String>[BleConfig.defaultServiceUuid],
      lastSeen: DateTime(2026, 12, 15, 22, 0),
    );
    final adapter = _FakeBleAdapter()
      ..webMode = true
      ..webChosenDevice = unnamedPeripheral;
    final service = BleService(
      adapter: adapter,
      requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'Not required on Web',
      ),
    );
    final provider = BleProvider(bleService: service);
    provider.updateBleSettings(
      const RuntimeBleSettings(filterTargetInScan: true),
    );

    final seenStates = <BleLifecycleState>[];
    final stateSub = service.lifecycleStream.listen(seenStates.add);

    await provider.startScan();
    await Future<void>.delayed(const Duration(milliseconds: 25));

    // Unnamed peripheral chosen in Web chooser must NOT be hidden by target filter.
    expect(provider.scanResults.length, equals(1));
    expect(provider.scanResults.first.remoteId, equals('web-dev-123'));
    expect(provider.isConnected, isTrue);
    expect(
      seenStates,
      containsAll(<BleLifecycleState>[
        BleLifecycleState.scanning,
        BleLifecycleState.deviceSelected,
        BleLifecycleState.connecting,
        BleLifecycleState.discoveringServices,
        BleLifecycleState.connected,
      ]),
    );

    // Characteristic Read & Write transitions to RECEIVING_DATA and appends logs.
    final readBytes = await provider.readCharacteristic();
    expect(readBytes, isNotNull);
    expect(provider.lifecycleState, equals(BleLifecycleState.receivingData));

    final wrote = await provider.writeCommand('PING');
    expect(wrote, isTrue);
    expect(adapter.nextConnection!.writtenCommands.length, equals(1));
    expect(provider.logs.any((e) => e.level == BleLogLevel.rx), isTrue);
    expect(provider.logs.any((e) => e.level == BleLogLevel.tx), isTrue);

    await provider.disconnect();
    expect(provider.lifecycleState, equals(BleLifecycleState.disconnected));

    await stateSub.cancel();
    provider.dispose();
    await service.dispose();
    await adapter.dispose();
  });

  test('reports Web Bluetooth cancellation and unsupported diagnostics cleanly',
      () async {
    final adapter = _FakeBleAdapter()
      ..webMode = true
      ..throwCancelledOnScan = true
      ..customDiagnostics = const BleEnvironmentDiagnostics(
        browserName: 'Mozilla Firefox',
        isWeb: true,
        isSecureContext: true,
        hasNavigatorBluetooth: false,
        isBrowserSupported: false,
        bluetoothAvailable: false,
        permissionBlocked: false,
        permissionState: 'unsupported',
        statusSummary:
            'Mozilla Firefox does not expose navigator.bluetooth (Web Bluetooth unsupported).',
        fallbackInstructions: 'Open in Chrome or Edge.',
      );
    final service = BleService(adapter: adapter);
    final provider = BleProvider(bleService: service);

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(provider.lifecycleState, equals(BleLifecycleState.unsupported));
    expect(provider.diagnostics.browserName, equals('Mozilla Firefox'));

    // Switching back to idle and testing user chooser cancellation.
    await provider.startScan();
    expect(provider.isScanning, isFalse);
    expect(provider.isConnected, isFalse);
    expect(provider.errorMessage, contains('cancelled'));

    provider.dispose();
    await service.dispose();
    await adapter.dispose();
  });

  test('tracks deduplicated Android scan counts, target filter toggle, and empty completion',
      () async {
    final adapter = _FakeBleAdapter();
    final service = BleService(
      adapter: adapter,
      requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'Granted',
      ),
    );
    final provider = BleProvider(bleService: service);
    provider.updateBleSettings(
      const RuntimeBleSettings(filterTargetInScan: true),
    );

    await provider.startScan();
    expect(provider.isScanning, isTrue);

    final unnamed = BleDeviceModel(
      remoteId: '22:33:44:55:66:77',
      name: '',
      rssi: -70,
      isMicroGluTarget: false,
      advertisedServiceUuids: const <String>[],
      lastSeen: DateTime(2026, 12, 20, 20, 30),
    );
    final unnamedDuplicate = BleDeviceModel(
      remoteId: '22:33:44:55:66:77',
      name: '',
      rssi: -62,
      isMicroGluTarget: false,
      advertisedServiceUuids: const <String>[],
      lastSeen: DateTime(2026, 12, 20, 20, 31),
    );
    adapter.emitScanResults(<BleDeviceModel>[unnamed, unnamedDuplicate]);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Deduplicated to 1 raw device, 0 matching MICROGLU_ESP32 -> filteredOutCount == 1.
    expect(provider.rawDiscoveredCount, equals(1));
    expect(provider.filteredOutCount, equals(1));
    expect(provider.scanResults, isEmpty);

    // Turning off target filter immediately reveals the unnamed peripheral.
    provider.updateBleSettings(
      const RuntimeBleSettings(filterTargetInScan: false),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(provider.filteredOutCount, equals(0));
    expect(provider.scanResults.length, equals(1));
    expect(provider.scanResults.first.displayName, equals('Unknown BLE Device'));
    expect(provider.scanResults.first.rssi, equals(-62));

    // Completing scan sets hasCompletedScan cleanly.
    await adapter.stopScan();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(provider.hasCompletedScan, isTrue);
    expect(provider.isScanning, isFalse);

    provider.dispose();
    await service.dispose();
    await adapter.dispose();
  });

  test('reports legacy Android locationServiceDisabled cleanly before scan',
      () async {
    final adapter = _FakeBleAdapter();
    final service = BleService(
      adapter: adapter,
      requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        locationServiceDisabled: true,
        message: 'Location Services (GPS) are OFF on Android 11.',
      ),
    );
    final provider = BleProvider(bleService: service);

    await provider.startScan();
    expect(provider.locationServiceDisabled, isTrue);
    expect(provider.lifecycleState, equals(BleLifecycleState.bluetoothUnavailable));
    expect(adapter.startScanCalls, equals(0));
    expect(provider.errorMessage, contains('Location Services'));

    provider.dispose();
    await service.dispose();
    await adapter.dispose();
  });

  test('classifies ESP32 vs Android Phone vs Other, supports manual override and filter tabs',
      () async {
    final adapter = _FakeBleAdapter();
    final service = BleService(
      adapter: adapter,
      requestPermissions: () async => const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'Granted',
      ),
    );
    final provider = BleProvider(bleService: service);
    provider.updateBleSettings(
      const RuntimeBleSettings(filterTargetInScan: false),
    );

    await provider.startScan();

    final espDevice = BleDeviceModel(
      remoteId: '24:0A:C4:11:22:33',
      name: 'MICROGLU_ESP32',
      rssi: -54,
      isMicroGluTarget: false,
      advertisedServiceUuids: const <String>[BleConfig.defaultServiceUuid],
      lastSeen: DateTime(2026, 12, 20, 21, 55),
    );
    final androidPeripheral = BleDeviceModel(
      remoteId: '66:77:88:99:AA:BB',
      name: 'Pixel 7 Peripheral',
      rssi: -60,
      isMicroGluTarget: false,
      advertisedServiceUuids: const <String>[BleConfig.defaultServiceUuid],
      manufacturerIds: const <int>[0x00E0],
      lastSeen: DateTime(2026, 12, 20, 21, 55),
    );
    final genericPeripheral = BleDeviceModel(
      remoteId: 'AA:11:22:33:44:55',
      name: '',
      rssi: -78,
      isMicroGluTarget: false,
      advertisedServiceUuids: const <String>[],
      lastSeen: DateTime(2026, 12, 20, 21, 55),
    );

    adapter.emitScanResults(
      <BleDeviceModel>[genericPeripheral, androidPeripheral, espDevice],
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(provider.countForTab(BleDiscoveryFilterTab.all), equals(3));
    expect(provider.countForTab(BleDiscoveryFilterTab.esp32), equals(1));
    expect(provider.countForTab(BleDiscoveryFilterTab.androidPhone), equals(1));
    expect(provider.countForTab(BleDiscoveryFilterTab.other), equals(1));

    provider.setFilterTab(BleDiscoveryFilterTab.androidPhone);
    expect(provider.filteredScanResults.single.remoteId,
        equals('66:77:88:99:AA:BB'));

    // Manually reclassify the unnamed device as an Android Phone.
    provider.setDeviceCategory('AA:11:22:33:44:55', BleDeviceCategory.androidPhone);
    expect(provider.countForTab(BleDiscoveryFilterTab.androidPhone), equals(2));
    expect(provider.countForTab(BleDiscoveryFilterTab.other), equals(0));

    provider.dispose();
    await service.dispose();
    await adapter.dispose();
  });
}
