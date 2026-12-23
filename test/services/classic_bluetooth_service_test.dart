import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:microglu_app/models/classic_bluetooth_device.dart';
import 'package:microglu_app/services/classic_bluetooth_service.dart';
import 'package:microglu_app/utils/permissions.dart';

class _FakeClassicBluetoothAdapter implements ClassicBluetoothAdapter {
  _FakeClassicBluetoothAdapter({
    this.platformSupported = true,
    this.bluetoothEnabled = true,
  });

  bool platformSupported;
  bool bluetoothEnabled;
  bool discoveryStarted = false;
  bool disconnectedCalled = false;
  String? lastConnectedAddress;
  final List<String> sentPayloads = <String>[];
  List<ClassicBluetoothDeviceModel> bonded = const <ClassicBluetoothDeviceModel>[];
  List<String> sppServices = const <String>[
    ClassicBluetoothDeviceModel.sppUuid,
  ];
  Object? connectError;

  final StreamController<ClassicAdapterEvent> _events =
      StreamController<ClassicAdapterEvent>.broadcast();

  @override
  bool get isPlatformSupported => platformSupported;

  @override
  Stream<ClassicAdapterEvent> get eventStream => _events.stream;

  void emitEvent(ClassicAdapterEvent event) => _events.add(event);

  @override
  Future<ClassicEnvironmentStatus> getStatus() async {
    return ClassicEnvironmentStatus(
      supported: platformSupported,
      enabled: bluetoothEnabled,
      isDiscovering: discoveryStarted,
      reason: platformSupported ? null : 'Web browser unsupported',
    );
  }

  @override
  Future<List<ClassicBluetoothDeviceModel>> getBondedDevices() async => bonded;

  @override
  Future<bool> startDiscovery() async {
    discoveryStarted = true;
    return true;
  }

  @override
  Future<void> stopDiscovery() async {
    discoveryStarted = false;
  }

  @override
  Future<List<String>> connectSpp(String address) async {
    if (connectError != null) throw connectError!;
    lastConnectedAddress = address;
    return sppServices;
  }

  @override
  Future<int> sendText(String payload) async {
    sentPayloads.add(payload);
    return payload.length;
  }

  @override
  Future<void> disconnect() async {
    disconnectedCalled = true;
  }

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

Future<BlePermissionResult> _grantPermissions() async =>
    const BlePermissionResult(
      granted: true,
      permanentlyDenied: false,
      message: 'OK',
    );

Future<BlePermissionResult> _denyPermissions() async =>
    const BlePermissionResult(
      granted: false,
      permanentlyDenied: false,
      message: 'Bluetooth permissions denied',
    );

void main() {
  group('ClassicBluetoothService', () {
    test('reports unsupported state cleanly when platform lacks Classic BT',
        () async {
      final adapter = _FakeClassicBluetoothAdapter(platformSupported: false);
      final service = ClassicBluetoothService(
        adapter: adapter,
        requestPermissions: _grantPermissions,
      );
      addTearDown(service.dispose);

      await service.startDiscovery();
      expect(service.currentStatus, ClassicConnectionStatus.unsupportedWeb);
      expect(service.lastError, contains('Web Bluetooth'));
    });

    test('deduplicates bonded and discovered devices cleanly', () async {
      final adapter = _FakeClassicBluetoothAdapter()
        ..bonded = const <ClassicBluetoothDeviceModel>[
          ClassicBluetoothDeviceModel(
            address: 'AA:BB:CC:DD:EE:01',
            name: 'ESP32_CLASSIC_SPP',
            deviceTypeLabel: 'Dual-Mode (Classic + BLE)',
            deviceClassLabel: 'Uncategorized',
            isBonded: true,
            serviceUuids: <String>[ClassicBluetoothDeviceModel.sppUuid],
          ),
        ];

      final service = ClassicBluetoothService(
        adapter: adapter,
        requestPermissions: _grantPermissions,
      );
      addTearDown(service.dispose);

      await service.startDiscovery();
      expect(service.currentStatus, ClassicConnectionStatus.discovering);
      expect(service.devices.length, 1);

      adapter.emitEvent(
        const ClassicAdapterEvent(
          type: 'discoveryFinished',
          devices: <ClassicBluetoothDeviceModel>[
            ClassicBluetoothDeviceModel(
              address: 'AA:BB:CC:DD:EE:01',
              name: 'ESP32_CLASSIC_SPP',
              deviceTypeLabel: 'Dual-Mode (Classic + BLE)',
              deviceClassLabel: 'Uncategorized',
              isBonded: true,
              rssi: -52,
              serviceUuids: <String>[ClassicBluetoothDeviceModel.sppUuid],
            ),
            ClassicBluetoothDeviceModel(
              address: 'AA:BB:CC:DD:EE:02',
              name: '',
              deviceTypeLabel: 'Classic (BR/EDR)',
              deviceClassLabel: 'Audio / Video',
              isBonded: false,
              rssi: -68,
            ),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(service.currentStatus, ClassicConnectionStatus.idle);
      expect(service.devices.length, 2);
      expect(service.devices[0].address, 'AA:BB:CC:DD:EE:01');
      expect(service.devices[0].hasExplicitSppUuid, isTrue);
      expect(service.devices[1].displayName, 'Unknown Classic Device');
    });

    test('connects SPP, sends UTF-8 lines, buffers RX, disconnects and reconnects',
        () async {
      final adapter = _FakeClassicBluetoothAdapter();
      final service = ClassicBluetoothService(
        adapter: adapter,
        requestPermissions: _grantPermissions,
      );
      addTearDown(service.dispose);

      const device = ClassicBluetoothDeviceModel(
        address: '11:22:33:44:55:66',
        name: 'HC-05 Bridge',
        deviceTypeLabel: 'Classic (BR/EDR)',
        deviceClassLabel: 'Uncategorized',
        isBonded: true,
      );

      final connected = await service.connect(device);
      expect(connected, isTrue);
      expect(service.currentStatus, ClassicConnectionStatus.connected);
      expect(adapter.lastConnectedAddress, '11:22:33:44:55:66');
      expect(
        service.connectedServiceUuids,
        contains(ClassicBluetoothDeviceModel.sppUuid),
      );

      final sent = await service.sendText('PING');
      expect(sent, isTrue);
      expect(adapter.sentPayloads, <String>['PING\n']);

      adapter.emitEvent(
        const ClassicAdapterEvent(type: 'data', text: 'OK:42\n'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(service.rxLines, contains('OK:42'));

      await service.disconnect();
      expect(adapter.disconnectedCalled, isTrue);
      expect(service.currentStatus, ClassicConnectionStatus.disconnected);

      final reconnected = await service.reconnect();
      expect(reconnected, isTrue);
      expect(service.currentStatus, ClassicConnectionStatus.connected);
    });

    test('reports adapterOff when Classic adapter is disabled on Android',
        () async {
      final adapter = _FakeClassicBluetoothAdapter(bluetoothEnabled: false);
      final service = ClassicBluetoothService(
        adapter: adapter,
        requestPermissions: _grantPermissions,
      );
      addTearDown(service.dispose);

      await service.startDiscovery();
      expect(service.currentStatus, ClassicConnectionStatus.adapterOff);
      expect(adapter.discoveryStarted, isFalse);
    });

    test('enforces runtime permissions before Classic scan or connect',
        () async {
      final adapter = _FakeClassicBluetoothAdapter();
      final service = ClassicBluetoothService(
        adapter: adapter,
        requestPermissions: _denyPermissions,
      );
      addTearDown(service.dispose);

      await service.startDiscovery();
      expect(service.currentStatus, ClassicConnectionStatus.permissionRequired);
      expect(adapter.discoveryStarted, isFalse);
    });
  });
}
