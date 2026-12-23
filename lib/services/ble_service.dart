import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../config/ble_config.dart';
import '../models/ble_device_model.dart';
import '../models/ble_diagnostics.dart';
import '../utils/permissions.dart';
import 'web_bluetooth_adapter_stub.dart'
    if (dart.library.js_interop) 'web_bluetooth_adapter_web.dart';

/// High-level BLE connection lifecycle states exposed to existing UI & tests.
enum BleConnectionStatus {
  disconnected('Disconnected'),
  scanning('Scanning'),
  connecting('Connecting'),
  discovering('Discovering Services'),
  connected('Connected'),
  reconnecting('Reconnecting'),
  error('Error');

  const BleConnectionStatus(this.label);

  /// User-facing status description.
  final String label;
}

/// Thrown when the user closes or cancels the browser Bluetooth chooser without
/// selecting a peripheral.
class BleUserCancelledException implements Exception {
  const BleUserCancelledException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Thrown on Android <= 11 when system Location Services are disabled and
/// `BluetoothLeScanner` cannot return BLE advertisements.
class BleLocationDisabledException implements Exception {
  const BleLocationDisabledException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Event emitted when an established GATT link transitions to disconnected.
class BleDisconnectEvent {
  /// Creates a [BleDisconnectEvent].
  const BleDisconnectEvent({this.reason});

  /// Platform or stack-supplied disconnect description, if available.
  final String? reason;
}

/// Active GATT session handle after service discovery and notification setup.
abstract class BleGattConnection {
  /// Broadcast stream of raw UTF-8 telemetry bytes from the data characteristic.
  Stream<List<int>> get telemetryBytesStream;

  /// Broadcast stream of hardware-supplied battery levels (`0..100`), if present.
  Stream<int?> get batteryStream;

  /// Broadcast stream emitting when the remote peripheral disconnects.
  Stream<BleDisconnectEvent> get disconnectStream;

  /// Optional stream of updated GATT capability snapshots (for example when
  /// switching active characteristics or toggling notifications).
  Stream<BleCharacteristicCapabilities> get capabilitiesStream =>
      const Stream<BleCharacteristicCapabilities>.empty();

  /// Discovered service, characteristic, and notification capability flags.
  BleCharacteristicCapabilities get capabilities =>
      const BleCharacteristicCapabilities(
        supportsNotify: true,
        notificationsEnabled: true,
        serviceDiscovered: true,
        characteristicDiscovered: true,
        serviceStatus: 'Discovered',
        characteristicStatus: 'Discovered',
        subscriptionStatus: 'Subscribed (NOTIFY)',
      );

  /// Switches active telemetry/notification subscription to another discovered
  /// characteristic identified by [serviceUuid] and [characteristicUuid].
  Future<void> selectCharacteristic(
    String serviceUuid,
    String characteristicUuid,
  ) async {}

  /// Reads a specific GATT characteristic by [serviceUuid] & [characteristicUuid].
  Future<List<int>?> readSpecificCharacteristic(
    String serviceUuid,
    String characteristicUuid,
  ) =>
      readCharacteristicValue();

  /// Reads the currently selected characteristic value when `READ` is supported.
  Future<List<int>?> readCharacteristicValue() async => null;

  /// Writes a command payload to the currently selected characteristic.
  Future<void> writeCharacteristicValue(
    List<int> bytes, {
    bool withResponse = true,
  }) async {
    throw UnsupportedError(
      'Characteristic writing is not supported on this GATT connection.',
    );
  }

  /// Writes a payload to a specific GATT characteristic.
  Future<void> writeSpecificCharacteristic(
    String serviceUuid,
    String characteristicUuid,
    List<int> bytes, {
    bool withResponse = true,
  }) =>
      writeCharacteristicValue(bytes, withResponse: withResponse);

  /// Unsubscribes characteristics and closes the underlying BLE link.
  Future<void> close();
}

/// Testable abstraction over native (`flutter_blue_plus`) and Web Bluetooth.
abstract class BleAdapter {
  /// Whether this adapter uses Web Bluetooth (`navigator.bluetooth`).
  bool get isWeb => false;

  /// Whether scanning requires an uninterrupted user gesture (`requestDevice`).
  bool get requiresUserGestureForScan => false;

  /// Whether global BLE streams are supported on the current host platform.
  bool get supportsPlatformStreams;

  /// Whether Android-specific adapter activation prompts are supported.
  bool get isAndroid;

  /// Current browser/host diagnostic snapshot.
  BleEnvironmentDiagnostics get currentDiagnostics =>
      BleEnvironmentDiagnostics.initial(
        browserName: isAndroid ? 'Android Runtime' : 'Native Runtime',
        isWeb: isWeb,
      );

  /// Stream of browser/host diagnostic snapshots.
  Stream<BleEnvironmentDiagnostics> get diagnosticsStream =>
      const Stream<BleEnvironmentDiagnostics>.empty();

  /// Actively probes browser/platform Bluetooth support and availability.
  Future<BleEnvironmentDiagnostics> diagnoseEnvironment() async =>
      currentDiagnostics;

  /// Whether the host supports Bluetooth Low Energy.
  Future<bool> isSupported();

  /// Synchronously cached Bluetooth adapter state.
  BluetoothAdapterState get adapterStateNow;

  /// Stream of Bluetooth adapter power states.
  Stream<BluetoothAdapterState> get adapterStateStream;

  /// Synchronously cached scanning state.
  bool get isScanningNow;

  /// Stream of active scan status booleans.
  Stream<bool> get isScanningStream;

  /// Stream of raw scan result snapshots mapped via [settings].
  Stream<List<BleDeviceModel>> scanResultsStream(RuntimeBleSettings settings);

  /// Requests Android to turn on Bluetooth.
  Future<void> turnOn();

  /// Starts BLE discovery scanning up to [timeout].
  Future<void> startScan({required Duration timeout});

  /// Starts BLE discovery using the latest runtime [settings].
  Future<void> startScanWithSettings(RuntimeBleSettings settings) =>
      startScan(timeout: BleConfig.scanTimeout);

  /// Stops an active BLE scan.
  Future<void> stopScan();

  /// Connects to [remoteId], discovers the configured service/characteristic in
  /// [settings], subscribes to notifications if supported, and invokes
  /// [onDiscovering] once GATT discovery starts.
  Future<BleGattConnection> connectAndDiscover({
    required String remoteId,
    required String displayName,
    required RuntimeBleSettings settings,
    required Duration timeout,
    required VoidCallback onDiscovering,
  });

  /// Releases optional adapter resources (no-op by default for tests).
  Future<void> dispose() async {}
}

/// Default native/mobile [BleAdapter] backed by `flutter_blue_plus`.
class FlutterBluePlusBleAdapter implements BleAdapter {
  final Map<String, BluetoothDevice> _discoveredDevices =
      <String, BluetoothDevice>{};

  @override
  bool get isWeb => kIsWeb;

  @override
  bool get requiresUserGestureForScan => kIsWeb;

  @override
  bool get supportsPlatformStreams =>
      !kIsWeb && defaultTargetPlatform != TargetPlatform.windows;

  @override
  bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  BleEnvironmentDiagnostics get currentDiagnostics =>
      BleEnvironmentDiagnostics.initial(
        browserName: isAndroid
            ? 'Android App'
            : (kIsWeb ? 'Web Runtime' : 'Desktop Native'),
        isWeb: isWeb,
        statusSummary: isAndroid
            ? 'Android BLE stack ready'
            : 'Platform BLE adapter initialized',
      );

  @override
  Stream<BleEnvironmentDiagnostics> get diagnosticsStream =>
      const Stream<BleEnvironmentDiagnostics>.empty();

  @override
  Future<BleEnvironmentDiagnostics> diagnoseEnvironment() async {
    final supported = await isSupported();
    final state = adapterStateNow;
    final androidInfo = isAndroid
        ? await BlePermissionHelper.getAndroidSystemInfo()
        : const AndroidBleSystemInfo.fallback();

    final hasBleHardware = !isAndroid || androidInfo.hasBleFeature;
    final locationRequired = isAndroid && androidInfo.requiresLocationServicesForScan;
    final locationOk = !locationRequired || androidInfo.locationEnabled;

    String summary;
    if (!supported || !hasBleHardware) {
      summary = 'Bluetooth Low Energy (BLE) hardware is unsupported on this device.';
    } else if (locationRequired && !locationOk) {
      summary =
          'Location Services (GPS) are OFF on Android API ${androidInfo.sdkInt}; enable Location Services so BLE scan results appear.';
    } else if (state == BluetoothAdapterState.on) {
      summary = isAndroid
          ? 'Android BLE ready (API ${androidInfo.sdkInt}, Bluetooth Powered On)'
          : 'Bluetooth Powered On';
    } else if (state == BluetoothAdapterState.off) {
      summary = 'Bluetooth is turned off. Turn on Bluetooth to scan for MICROGLU_ESP32.';
    } else if (state == BluetoothAdapterState.unauthorized) {
      summary = 'Bluetooth permission denied. Allow Nearby Devices in App Settings.';
    } else {
      summary = isAndroid
          ? 'Android BLE initialized (API ${androidInfo.sdkInt})'
          : 'Bluetooth adapter initialized (${state.name})';
    }

    return BleEnvironmentDiagnostics(
      browserName: isAndroid
          ? 'Android App (API ${androidInfo.sdkInt})'
          : 'Desktop Native',
      isWeb: isWeb,
      isSecureContext: true,
      hasNavigatorBluetooth: supported && hasBleHardware,
      isBrowserSupported: supported && hasBleHardware,
      bluetoothAvailable: state == BluetoothAdapterState.on
          ? true
          : (state == BluetoothAdapterState.off ? false : null),
      permissionBlocked: state == BluetoothAdapterState.unauthorized,
      permissionState: state.name,
      locationServiceRequired: locationRequired,
      locationServiceEnabled: androidInfo.locationEnabled,
      statusSummary: summary,
      fallbackInstructions: (!locationOk)
          ? 'Android 11 and earlier require Location Services enabled for BLE discovery.'
          : null,
    );
  }

  @override
  Future<bool> isSupported() => FlutterBluePlus.isSupported;

  @override
  BluetoothAdapterState get adapterStateNow => FlutterBluePlus.adapterStateNow;

  @override
  Stream<BluetoothAdapterState> get adapterStateStream =>
      FlutterBluePlus.adapterState;

  @override
  bool get isScanningNow => FlutterBluePlus.isScanningNow;

  @override
  Stream<bool> get isScanningStream => FlutterBluePlus.isScanning;

  @override
  Stream<List<BleDeviceModel>> scanResultsStream(RuntimeBleSettings settings) {
    return FlutterBluePlus.scanResults.map((results) {
      final models = <BleDeviceModel>[];
      for (final r in results) {
        _discoveredDevices[r.device.remoteId.str] = r.device;
        final platformName = r.device.platformName.trim();
        final advName = r.advertisementData.advName.trim();
        final resolvedName = platformName.isNotEmpty ? platformName : advName;
        final serviceUuids = r.advertisementData.serviceUuids
            .map((g) => g.str128.toLowerCase())
            .toList(growable: false);
        final manufacturerIds =
            r.advertisementData.manufacturerData.keys.toList(growable: false);

        final classification = BleDeviceModel.classifyPeripheral(
          remoteId: r.device.remoteId.str,
          name: resolvedName,
          advertisedServiceUuids: serviceUuids,
          settings: settings,
          manufacturerIds: manufacturerIds,
        );

        models.add(
          BleDeviceModel(
            remoteId: r.device.remoteId.str,
            name: resolvedName,
            rssi: r.rssi,
            rssiAvailable: true,
            autoSelectConnect: false,
            isMicroGluTarget: classification.isMicroGluTarget,
            category: classification.category,
            identificationBasis: classification.basis,
            manufacturerIds: manufacturerIds,
            advertisedServiceUuids: serviceUuids,
            lastSeen: r.timeStamp,
          ),
        );
      }
      return models;
    });
  }

  @override
  Future<void> turnOn() => FlutterBluePlus.turnOn();

  @override
  Future<void> startScan({required Duration timeout}) async {
    final androidInfo = isAndroid
        ? await BlePermissionHelper.getAndroidSystemInfo()
        : const AndroidBleSystemInfo.fallback();
    if (isAndroid &&
        androidInfo.requiresLocationServicesForScan &&
        !androidInfo.locationEnabled) {
      throw const BleLocationDisabledException(
        'Location Services (GPS) are turned off. Turn on Location Services to scan BLE devices on Android 11 and earlier.',
      );
    }

    return FlutterBluePlus.startScan(
      timeout: timeout,
      continuousUpdates: true,
      androidScanMode: AndroidScanMode.lowLatency,
      androidUsesFineLocation: androidInfo.requiresLocationServicesForScan,
      androidCheckLocationServices: androidInfo.requiresLocationServicesForScan,
    );
  }

  @override
  Future<void> startScanWithSettings(RuntimeBleSettings settings) async {
    final androidInfo = isAndroid
        ? await BlePermissionHelper.getAndroidSystemInfo()
        : const AndroidBleSystemInfo.fallback();
    if (isAndroid &&
        androidInfo.requiresLocationServicesForScan &&
        !androidInfo.locationEnabled) {
      throw const BleLocationDisabledException(
        'Location Services (GPS) are turned off. Turn on Location Services to scan BLE devices on Android 11 and earlier.',
      );
    }

    final targetServiceGuid =
        Guid(BleConfig.toCanonicalUuid128(settings.serviceUuid));
    final optionalGuids = <Guid>{
      targetServiceGuid,
      ...BleConfig.universalOptionalServices.map(
        (u) => Guid(BleConfig.toCanonicalUuid128(u)),
      ),
    }.toList(growable: false);

    return FlutterBluePlus.startScan(
      timeout: BleConfig.scanTimeout,
      continuousUpdates: true,
      androidScanMode: AndroidScanMode.lowLatency,
      androidUsesFineLocation: androidInfo.requiresLocationServicesForScan,
      androidCheckLocationServices: androidInfo.requiresLocationServicesForScan,
      webOptionalServices: optionalGuids,
    );
  }

  @override
  Future<void> stopScan() => FlutterBluePlus.stopScan();

  @override
  Future<BleGattConnection> connectAndDiscover({
    required String remoteId,
    required String displayName,
    required RuntimeBleSettings settings,
    required Duration timeout,
    required VoidCallback onDiscovering,
  }) async {
    final device =
        _discoveredDevices[remoteId] ?? BluetoothDevice.fromId(remoteId);

    await device.connect(
      license: License.nonprofit,
      timeout: timeout,
      mtu: null,
    );

    if (isAndroid && device.isConnected) {
      try {
        await device.requestMtu(247).timeout(const Duration(seconds: 3));
      } catch (_) {
        // Ignore peripheral MTU negotiation rejection; BleMessageFramer handles
        // 20-byte ATT MTU fragmentation automatically.
      }
    }

    try {
      onDiscovering();
      final services = await device.discoverServices();

      final targetServiceUuid =
          BleConfig.toCanonicalUuid128(settings.serviceUuid);
      final targetCharUuid =
          BleConfig.toCanonicalUuid128(settings.characteristicUuid);

      final charByKey = <String, BluetoothCharacteristic>{};
      final discoveredServices = <DiscoveredGattService>[];

      String? initialServiceUuid;
      String? initialCharUuid;
      String? fallbackNotifyService;
      String? fallbackNotifyChar;
      String? fallbackReadService;
      String? fallbackReadChar;

      for (final service in services) {
        final sUuid = BleConfig.toCanonicalUuid128(service.uuid.str128);
        final isMicroGluSvc = sUuid == targetServiceUuid;
        final charEntries = <DiscoveredGattCharacteristic>[];

        for (final characteristic in service.characteristics) {
          final cUuid = BleConfig.toCanonicalUuid128(characteristic.uuid.str128);
          final props = characteristic.properties;
          charByKey['$sUuid/$cUuid'] = characteristic;

          charEntries.add(
            DiscoveredGattCharacteristic(
              serviceUuid: sUuid,
              uuid: cUuid,
              supportsRead: props.read,
              supportsWrite: props.write,
              supportsWriteWithoutResponse: props.writeWithoutResponse,
              supportsNotify: props.notify,
              supportsIndicate: props.indicate,
            ),
          );

          if (isMicroGluSvc && cUuid == targetCharUuid) {
            initialServiceUuid = sUuid;
            initialCharUuid = cUuid;
          } else if (isMicroGluSvc &&
              initialCharUuid == null &&
              (props.notify || props.indicate || props.read)) {
            initialServiceUuid = sUuid;
            initialCharUuid = cUuid;
          } else if (fallbackNotifyChar == null &&
              (props.notify || props.indicate)) {
            fallbackNotifyService = sUuid;
            fallbackNotifyChar = cUuid;
          } else if (fallbackReadChar == null && props.read) {
            fallbackReadService = sUuid;
            fallbackReadChar = cUuid;
          }
        }

        discoveredServices.add(
          DiscoveredGattService(
            uuid: sUuid,
            label: BleConfig.describeServiceUuid(sUuid),
            isMicroGluService: isMicroGluSvc,
            characteristics: charEntries,
          ),
        );
      }

      initialServiceUuid ??= fallbackNotifyService ?? fallbackReadService;
      initialCharUuid ??= fallbackNotifyChar ?? fallbackReadChar;

      if (initialServiceUuid == null || initialCharUuid == null) {
        throw StateError(
          'Discovered ${discoveredServices.length} GATT service(s) on $displayName, '
          'but none expose READ, NOTIFY, or INDICATE characteristics.',
        );
      }

      final session = _FlutterBluePlusGattConnection(
        device: device,
        microGluServiceUuid: targetServiceUuid,
        discoveredServices: discoveredServices,
        charByKey: charByKey,
        initialServiceUuid: initialServiceUuid,
        initialCharacteristicUuid: initialCharUuid,
      );
      await session.initialize(services);
      return session;
    } catch (_) {
      try {
        await device.disconnect();
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<void> dispose() async {}
}

class _FlutterBluePlusGattConnection implements BleGattConnection {
  _FlutterBluePlusGattConnection({
    required this.device,
    required this.microGluServiceUuid,
    required this.discoveredServices,
    required this.charByKey,
    required String initialServiceUuid,
    required String initialCharacteristicUuid,
  })  : _activeServiceUuid = initialServiceUuid,
        _activeCharUuid = initialCharacteristicUuid;

  final BluetoothDevice device;
  final String microGluServiceUuid;
  final List<DiscoveredGattService> discoveredServices;
  final Map<String, BluetoothCharacteristic> charByKey;

  final StreamController<List<int>> _bytesController =
      StreamController<List<int>>.broadcast();
  final StreamController<int?> _batteryController =
      StreamController<int?>.broadcast();
  final StreamController<BleDisconnectEvent> _disconnectController =
      StreamController<BleDisconnectEvent>.broadcast();
  final StreamController<BleCharacteristicCapabilities> _capsController =
      StreamController<BleCharacteristicCapabilities>.broadcast();

  String _activeServiceUuid;
  String _activeCharUuid;
  BluetoothCharacteristic? _activeChar;
  StreamSubscription<List<int>>? _valueSub;
  StreamSubscription<List<int>>? _batterySub;
  StreamSubscription<BluetoothConnectionState>? _connectionSub;
  BleCharacteristicCapabilities _capabilities =
      const BleCharacteristicCapabilities.empty();
  bool _closed = false;

  @override
  Stream<List<int>> get telemetryBytesStream => _bytesController.stream;

  @override
  Stream<int?> get batteryStream => _batteryController.stream;

  @override
  Stream<BleDisconnectEvent> get disconnectStream =>
      _disconnectController.stream;

  @override
  Stream<BleCharacteristicCapabilities> get capabilitiesStream =>
      _capsController.stream;

  @override
  BleCharacteristicCapabilities get capabilities => _capabilities;

  Future<void> initialize(List<BluetoothService> services) async {
    _connectionSub = device.connectionState.listen((state) {
      if (_closed) return;
      if (state == BluetoothConnectionState.disconnected) {
        final reasonText = device.disconnectReason?.description;
        _disconnectController.add(BleDisconnectEvent(reason: reasonText));
      }
    });

    await selectCharacteristic(_activeServiceUuid, _activeCharUuid);
    await _trySubscribeHardwareBattery(services);
  }

  @override
  Future<void> selectCharacteristic(
    String serviceUuid,
    String characteristicUuid,
  ) async {
    if (_closed) return;
    final sNorm = BleConfig.toCanonicalUuid128(serviceUuid);
    final cNorm = BleConfig.toCanonicalUuid128(characteristicUuid);
    final nextChar = charByKey['$sNorm/$cNorm'];
    if (nextChar == null) {
      throw StateError(
        'Characteristic $characteristicUuid in service $serviceUuid is not cached.',
      );
    }

    await _valueSub?.cancel();
    _valueSub = null;
    final prev = _activeChar;
    if (prev != null &&
        prev != nextChar &&
        (prev.properties.notify || prev.properties.indicate)) {
      try {
        await prev.setNotifyValue(false);
      } catch (_) {}
    }

    _activeServiceUuid = sNorm;
    _activeCharUuid = cNorm;
    _activeChar = nextChar;

    final props = nextChar.properties;
    var notificationsEnabled = false;
    var subscriptionStatus = 'Notifications Unavailable';

    if (props.notify || props.indicate) {
      _valueSub = nextChar.onValueReceived.listen((bytes) {
        if (!_closed) {
          _bytesController.add(bytes);
        }
      });
      await nextChar.setNotifyValue(true);
      notificationsEnabled = true;
      subscriptionStatus =
          props.notify ? 'Subscribed (NOTIFY)' : 'Subscribed (INDICATE)';
    }

    final totalChars = discoveredServices.fold<int>(
      0,
      (sum, s) => sum + s.characteristics.length,
    );
    final annotatedServices = discoveredServices
        .map(
          (svc) => DiscoveredGattService(
            uuid: svc.uuid,
            label: svc.label,
            isMicroGluService: svc.isMicroGluService,
            characteristics: svc.characteristics
                .map(
                  (ch) => DiscoveredGattCharacteristic(
                    serviceUuid: ch.serviceUuid,
                    uuid: ch.uuid,
                    supportsRead: ch.supportsRead,
                    supportsWrite: ch.supportsWrite,
                    supportsWriteWithoutResponse:
                        ch.supportsWriteWithoutResponse,
                    supportsNotify: ch.supportsNotify,
                    supportsIndicate: ch.supportsIndicate,
                    isSelected: ch.serviceUuid == sNorm && ch.uuid == cNorm,
                  ),
                )
                .toList(growable: false),
          ),
        )
        .toList(growable: false);

    _capabilities = BleCharacteristicCapabilities(
      supportsBroadcast: props.broadcast,
      supportsRead: props.read,
      supportsWriteWithoutResponse: props.writeWithoutResponse,
      supportsWrite: props.write,
      supportsNotify: props.notify,
      supportsIndicate: props.indicate,
      notificationsEnabled: notificationsEnabled,
      serviceDiscovered: true,
      characteristicDiscovered: true,
      discoveredServiceCount: annotatedServices.length,
      discoveredCharacteristicCount: totalChars,
      serviceStatus: 'Discovered (${annotatedServices.length} services)',
      characteristicStatus: 'Active: $cNorm',
      subscriptionStatus: subscriptionStatus,
      discoveredServices: annotatedServices,
      activeServiceUuid: sNorm,
      activeCharacteristicUuid: cNorm,
      isMicroGluService: sNorm == microGluServiceUuid,
    );
    if (!_closed) {
      _capsController.add(_capabilities);
    }

    if (props.read && !notificationsEnabled) {
      final initial = await nextChar.read();
      if (initial.isNotEmpty && !_closed) {
        _bytesController.add(initial);
      }
    }
  }

  @override
  Future<List<int>?> readCharacteristicValue() =>
      readSpecificCharacteristic(_activeServiceUuid, _activeCharUuid);

  @override
  Future<List<int>?> readSpecificCharacteristic(
    String serviceUuid,
    String characteristicUuid,
  ) async {
    if (_closed) return null;
    final sNorm = BleConfig.toCanonicalUuid128(serviceUuid);
    final cNorm = BleConfig.toCanonicalUuid128(characteristicUuid);
    final target = charByKey['$sNorm/$cNorm'];
    if (target == null) {
      throw StateError('Characteristic $cNorm not found in service $sNorm.');
    }
    if (!target.properties.read) {
      throw UnsupportedError('Characteristic $cNorm does not support GATT READ.');
    }
    return target.read();
  }

  @override
  Future<void> writeCharacteristicValue(
    List<int> bytes, {
    bool withResponse = true,
  }) =>
      writeSpecificCharacteristic(
        _activeServiceUuid,
        _activeCharUuid,
        bytes,
        withResponse: withResponse,
      );

  @override
  Future<void> writeSpecificCharacteristic(
    String serviceUuid,
    String characteristicUuid,
    List<int> bytes, {
    bool withResponse = true,
  }) async {
    if (_closed) {
      throw StateError('Cannot write command: BLE connection closed.');
    }
    final sNorm = BleConfig.toCanonicalUuid128(serviceUuid);
    final cNorm = BleConfig.toCanonicalUuid128(characteristicUuid);
    final target = charByKey['$sNorm/$cNorm'];
    if (target == null) {
      throw StateError('Characteristic $cNorm not found in service $sNorm.');
    }
    final props = target.properties;
    if (!props.write && !props.writeWithoutResponse) {
      throw UnsupportedError(
        'Characteristic $cNorm does not support GATT WRITE or WRITE_NO_RESPONSE.',
      );
    }
    final withoutResponse =
        (!withResponse || !props.write) && props.writeWithoutResponse;
    await target.write(bytes, withoutResponse: withoutResponse);
  }

  Future<void> _trySubscribeHardwareBattery(
    List<BluetoothService> services,
  ) async {
    try {
      final batteryServiceGuid =
          Guid(BleConfig.toCanonicalUuid128(BleConfig.batteryServiceUuid));
      final batteryCharGuid = Guid(
        BleConfig.toCanonicalUuid128(BleConfig.batteryLevelCharacteristicUuid),
      );
      for (final service in services) {
        if (service.uuid == batteryServiceGuid) {
          for (final char in service.characteristics) {
            if (char.uuid == batteryCharGuid) {
              if (char.properties.read) {
                final initial = await char.read();
                if (initial.isNotEmpty && !_closed) {
                  _batteryController.add(initial.first.clamp(0, 100));
                }
              }
              if (char.properties.notify) {
                _batterySub = char.onValueReceived.listen((bytes) {
                  if (!_closed && bytes.isNotEmpty) {
                    _batteryController.add(bytes.first.clamp(0, 100));
                  }
                });
                await char.setNotifyValue(true);
              }
              return;
            }
          }
        }
      }
    } catch (_) {
      // Hardware battery service is optional; ignore unavailable reads.
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _valueSub?.cancel();
    await _batterySub?.cancel();
    await _connectionSub?.cancel();
    try {
      await _activeChar?.setNotifyValue(false);
    } catch (_) {}
    try {
      await device.disconnect();
    } catch (_) {}
    await _bytesController.close();
    await _batteryController.close();
    await _disconnectController.close();
    await _capsController.close();
  }
}

/// Manages Bluetooth Low Energy discovery, GATT communication, diagnostics,
/// state transitions, and lifecycle via [BleAdapter].
class BleService {
  /// Creates a [BleService].
  BleService({
    bool enablePlatformStreams = true,
    BleAdapter? adapter,
    Future<BlePermissionResult> Function()? requestPermissions,
    Duration reconnectDelay = BleConfig.reconnectDelay,
  })  : _requestPermissions =
            requestPermissions ?? BlePermissionHelper.requestBlePermissions,
        _reconnectDelay = reconnectDelay {
    _adapter = adapter ??
        (kIsWeb
            ? (createPlatformWebBleAdapter(
                  onDebugLog: (msg) => _appendLog(BleLogLevel.info, msg),
                ) ??
                FlutterBluePlusBleAdapter())
            : FlutterBluePlusBleAdapter());

    _diagnostics = _adapter.currentDiagnostics;
    _adapterState = _adapter.adapterStateNow;

    if (enablePlatformStreams && _adapter.supportsPlatformStreams) {
      _initGlobalStreams();
    }
  }

  static const int _maxLogEntries = 100;

  late final BleAdapter _adapter;
  final Future<BlePermissionResult> Function() _requestPermissions;
  final Duration _reconnectDelay;

  final StreamController<BleConnectionStatus> _statusController =
      StreamController<BleConnectionStatus>.broadcast();
  final StreamController<BleLifecycleState> _lifecycleController =
      StreamController<BleLifecycleState>.broadcast();
  final StreamController<List<BleDeviceModel>> _scanResultsController =
      StreamController<List<BleDeviceModel>>.broadcast();
  final StreamController<List<int>> _incomingBytesController =
      StreamController<List<int>>.broadcast();
  final StreamController<int?> _batteryController =
      StreamController<int?>.broadcast();
  final StreamController<String?> _errorController =
      StreamController<String?>.broadcast();
  final StreamController<BluetoothAdapterState> _adapterStateController =
      StreamController<BluetoothAdapterState>.broadcast();
  final StreamController<bool> _scanningStateController =
      StreamController<bool>.broadcast();
  final StreamController<BlePermissionResult> _permissionResultController =
      StreamController<BlePermissionResult>.broadcast();
  final StreamController<BleEnvironmentDiagnostics> _diagnosticsController =
      StreamController<BleEnvironmentDiagnostics>.broadcast();
  final StreamController<BleCharacteristicCapabilities> _capabilitiesController =
      StreamController<BleCharacteristicCapabilities>.broadcast();
  final StreamController<List<BleLogEntry>> _logsController =
      StreamController<List<BleLogEntry>>.broadcast();
  final StreamController<AndroidPeripheralServerStatus>
      _peripheralStatusController =
      StreamController<AndroidPeripheralServerStatus>.broadcast();

  static const MethodChannel _peripheralChannel =
      MethodChannel('com.microglu.microglu_app/android_ble_peripheral');

  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  StreamSubscription<bool>? _scanningSub;
  StreamSubscription<BleEnvironmentDiagnostics>? _diagnosticsSub;
  StreamSubscription<List<BleDeviceModel>>? _scanResultsSub;
  StreamSubscription<BleDisconnectEvent>? _connectionSub;
  StreamSubscription<List<int>>? _valueSub;
  StreamSubscription<int?>? _batterySub;
  StreamSubscription<BleCharacteristicCapabilities>? _capsSub;
  Timer? _reconnectTimer;
  Timer? _androidPeripheralTxTimer;

  RuntimeBleSettings _settings = const RuntimeBleSettings();
  BleGattConnection? _activeConnection;
  BleDeviceModel? _activeDeviceModel;
  BleConnectionStatus _currentStatus = BleConnectionStatus.disconnected;
  BleLifecycleState _lifecycleState = BleLifecycleState.idle;
  BluetoothAdapterState _adapterState = BluetoothAdapterState.unknown;
  BleEnvironmentDiagnostics _diagnostics =
      const BleEnvironmentDiagnostics.initial();
  BleCharacteristicCapabilities _capabilities =
      const BleCharacteristicCapabilities.empty();
  AndroidPeripheralServerStatus _peripheralStatus =
      const AndroidPeripheralServerStatus();
  final List<BleLogEntry> _logs = <BleLogEntry>[];
  final Map<String, BleDeviceCategory> _manualCategoryOverrides =
      <String, BleDeviceCategory>{};
  List<BleDeviceModel> _allScanResults = const <BleDeviceModel>[];
  List<BleDeviceModel> _visibleScanResults = const <BleDeviceModel>[];
  int _rawDiscoveredCount = 0;
  int _visibleScanCount = 0;
  bool _hasCompletedScan = false;
  bool _autoAndroidTestTx = true;
  int _androidPeripheralIntervalSeconds = 180;
  double _androidTestSignal = 123.4;
  final Random _testRand = Random();

  bool _isScanning = false;
  bool _isStartingScan = false;
  bool _userInitiatedDisconnect = false;
  bool _isConnecting = false;
  bool _disposed = false;
  int _reconnectAttempts = 0;
  int _lifecycleGeneration = 0;
  String? _lastErrorMessage;
  BlePermissionResult? _lastPermissionResult;

  /// Stream of [BleConnectionStatus] transitions.
  Stream<BleConnectionStatus> get statusStream => _statusController.stream;

  /// Stream of granular [BleLifecycleState] transitions.
  Stream<BleLifecycleState> get lifecycleStream => _lifecycleController.stream;

  /// Stream of discovered or selected BLE peripherals.
  Stream<List<BleDeviceModel>> get scanResultsStream =>
      _scanResultsController.stream;

  /// Stream of raw UTF-8 notification/read byte chunks from the data characteristic.
  Stream<List<int>> get incomingBytesStream => _incomingBytesController.stream;

  /// Stream of hardware-reported battery percentage (`null` if unsupported).
  Stream<int?> get batteryStream => _batteryController.stream;

  /// Stream of human-readable BLE error messages (`null` when cleared).
  Stream<String?> get errorStream => _errorController.stream;

  /// Stream of Bluetooth adapter power/availability states.
  Stream<BluetoothAdapterState> get adapterStateStream =>
      _adapterStateController.stream;

  /// Stream indicating whether a BLE scan is currently active.
  Stream<bool> get scanningStateStream => _scanningStateController.stream;

  /// Stream of Android runtime BLE permission check results.
  Stream<BlePermissionResult> get permissionResultStream =>
      _permissionResultController.stream;

  /// Stream of host/browser Bluetooth environment diagnostics.
  Stream<BleEnvironmentDiagnostics> get diagnosticsStream =>
      _diagnosticsController.stream;

  /// Stream of GATT characteristic capabilities and discovery status.
  Stream<BleCharacteristicCapabilities> get capabilitiesStream =>
      _capabilitiesController.stream;

  /// Stream of newest-first timestamped BLE/GATT communication logs.
  Stream<List<BleLogEntry>> get logsStream => _logsController.stream;

  /// Stream of native Android BLE Peripheral GATT Server test mode updates.
  Stream<AndroidPeripheralServerStatus> get androidPeripheralStatusStream =>
      _peripheralStatusController.stream;

  /// Latest snapshot of the Android BLE Peripheral + GATT Server test mode.
  AndroidPeripheralServerStatus get androidPeripheralStatus =>
      _peripheralStatus;

  /// Whether scheduled test notifications are active during Android Peripheral mode.
  bool get isAutoAndroidTestActive => _autoAndroidTestTx;

  /// Active interval (seconds) used by Android Peripheral Test Mode (`1800..7200`).
  int get androidPeripheralIntervalSeconds => _androidPeripheralIntervalSeconds;

  /// Current BLE connection status.
  BleConnectionStatus get currentStatus => _currentStatus;

  /// Current granular BLE lifecycle state.
  BleLifecycleState get lifecycleState => _lifecycleState;

  /// Current Bluetooth adapter state.
  BluetoothAdapterState get adapterState => _adapterState;

  /// Latest host/browser environment diagnostics.
  BleEnvironmentDiagnostics get diagnostics => _diagnostics;

  /// Discovered characteristic capabilities for the active link.
  BleCharacteristicCapabilities get capabilities => _capabilities;

  /// Timestamped communication log entries (newest-first).
  List<BleLogEntry> get logs => List.unmodifiable(_logs);

  /// Latest filtered list of discovered or selected BLE peripherals.
  List<BleDeviceModel> get scanResults => _visibleScanResults;

  /// Currently active or most recently selected BLE device model.
  BleDeviceModel? get activeDevice => _activeDeviceModel;

  /// Whether a BLE scan is currently running.
  bool get isScanning => _isScanning;

  /// Current automatic reconnection attempt count (`0` when idle or connected).
  int get reconnectAttempts => _reconnectAttempts;

  /// Latest BLE error message (`null` when cleared).
  String? get lastErrorMessage => _lastErrorMessage;

  /// Latest runtime BLE permission check outcome, if evaluated.
  BlePermissionResult? get lastPermissionResult => _lastPermissionResult;

  /// Whether the most recent disconnect was requested manually by the user.
  bool get isUserInitiatedDisconnect => _userInitiatedDisconnect;

  /// Latest raw peripheral count before target-only filtering.
  int get rawDiscoveredCount => _rawDiscoveredCount;

  /// Number of peripherals hidden because `filterTargetInScan` is enabled.
  int get filteredOutCount =>
      (_rawDiscoveredCount - _visibleScanCount).clamp(0, _rawDiscoveredCount);

  /// Whether at least one scan attempt has finished in this session.
  bool get hasCompletedScan => _hasCompletedScan;

  /// Updates the configurable target device name, UUIDs, and scan/reconnect options.
  void updateSettings(RuntimeBleSettings settings) {
    _settings = settings;
    if (_allScanResults.isNotEmpty) {
      _handleScanResultsSnapshot(_allScanResults);
    }
  }

  /// Actively refreshes browser/host Bluetooth diagnostics (non-UNKNOWN status).
  Future<BleEnvironmentDiagnostics> refreshDiagnostics() async {
    try {
      final diag = await _adapter.diagnoseEnvironment();
      if (_disposed) return diag;
      _applyDiagnostics(diag);
      _appendLog(BleLogLevel.info, diag.statusSummary);
      return diag;
    } catch (e) {
      return _diagnostics;
    }
  }

  void _applyDiagnostics(BleEnvironmentDiagnostics diag) {
    _diagnostics = diag;
    if (!_disposed) {
      _diagnosticsController.add(diag);
    }

    if (!diag.isBrowserSupported) {
      _setLifecycle(BleLifecycleState.unsupported);
      return;
    }
    if (diag.permissionBlocked || diag.bluetoothAvailable == false) {
      if (_activeConnection == null && !_isScanning && !_isConnecting) {
        _setLifecycle(BleLifecycleState.bluetoothUnavailable);
      }
      return;
    }
    if (_activeConnection == null &&
        !_isScanning &&
        !_isConnecting &&
        (_lifecycleState == BleLifecycleState.unsupported ||
            _lifecycleState == BleLifecycleState.bluetoothUnavailable ||
            _lifecycleState == BleLifecycleState.idle)) {
      _setLifecycle(BleLifecycleState.idle);
    }
  }

  void _initGlobalStreams() {
    try {
      _diagnosticsSub = _adapter.diagnosticsStream.listen((diag) {
        if (_disposed) return;
        _applyDiagnostics(diag);
      });

      _adapterSub = _adapter.adapterStateStream.listen((state) {
        if (_disposed) return;
        _adapterState = state;
        _adapterStateController.add(state);
        if (state != BluetoothAdapterState.on &&
            _activeConnection != null &&
            !_userInitiatedDisconnect &&
            !_isConnecting) {
          _setError('Bluetooth was turned off or became unavailable.');
          unawaited(_handleUnexpectedDrop());
        }
      });

      _scanningSub = _adapter.isScanningStream.listen((scanning) {
        if (_disposed) return;
        _isScanning = scanning;
        _scanningStateController.add(scanning);
        if (!scanning && _currentStatus == BleConnectionStatus.scanning) {
          _hasCompletedScan = true;
          _appendLog(
            BleLogLevel.info,
            'Scan finished: detected $_rawDiscoveredCount total BLE device(s), showing $_visibleScanCount.',
          );
          if (_activeConnection != null) {
            _setStatus(BleConnectionStatus.connected);
            _setLifecycle(BleLifecycleState.connected);
          } else {
            _setStatus(BleConnectionStatus.disconnected);
            if (_lifecycleState == BleLifecycleState.scanning) {
              _setLifecycle(BleLifecycleState.idle);
            }
          }
        }
      });

      unawaited(refreshDiagnostics());
    } catch (_) {
      // Native BLE streams are unavailable in headless test environments.
    }
  }

  /// Checks hardware BLE capability, permissions, and adapter state.
  Future<bool> ensureReady({bool requestTurnOn = false}) async {
    try {
      final diag = await _adapter.diagnoseEnvironment();
      _applyDiagnostics(diag);

      if (!diag.isBrowserSupported) {
        _setError(diag.statusSummary);
        _setLifecycle(BleLifecycleState.unsupported);
        return false;
      }

      if (diag.permissionBlocked) {
        _setError(diag.statusSummary);
        _setLifecycle(BleLifecycleState.bluetoothUnavailable);
        return false;
      }

      final supported = await _adapter.isSupported();
      if (!supported) {
        _setError('Bluetooth Low Energy (BLE) is not supported on this host.');
        _setLifecycle(BleLifecycleState.unsupported);
        return false;
      }

      final permResult = await _requestPermissions();
      _lastPermissionResult = permResult;
      if (!_disposed) {
        _permissionResultController.add(permResult);
      }
      if (!permResult.granted) {
        _setError(permResult.message);
        _setLifecycle(BleLifecycleState.bluetoothUnavailable);
        return false;
      }
      if (permResult.locationServiceDisabled) {
        _setError(permResult.message);
        _setLifecycle(BleLifecycleState.bluetoothUnavailable);
        return false;
      }

      var currentAdapter = _adapter.adapterStateNow;
      if (currentAdapter == BluetoothAdapterState.unknown &&
          !_adapter.isWeb) {
        currentAdapter = await _adapter.adapterStateStream.first.timeout(
          const Duration(seconds: 3),
          onTimeout: () => BluetoothAdapterState.unknown,
        );
      }
      _adapterState = currentAdapter;
      _adapterStateController.add(currentAdapter);

      if (currentAdapter != BluetoothAdapterState.on) {
        if (requestTurnOn && _adapter.isAndroid) {
          try {
            await _adapter.turnOn();
            currentAdapter = await _adapter.adapterStateStream
                .where((s) => s == BluetoothAdapterState.on)
                .first
                .timeout(const Duration(seconds: 5));
            _adapterState = currentAdapter;
            _adapterStateController.add(currentAdapter);
          } catch (_) {
            _setError(
              'Bluetooth is turned off. Please enable Bluetooth and try again.',
            );
            _setLifecycle(BleLifecycleState.bluetoothUnavailable);
            return false;
          }
        } else {
          _setError(
            'Bluetooth is turned off or unavailable. Enable Bluetooth to scan or connect.',
          );
          _setLifecycle(BleLifecycleState.bluetoothUnavailable);
          return false;
        }
      }

      _clearError();
      return true;
    } catch (e) {
      _setError('Unable to initialize Bluetooth: $e');
      _setLifecycle(BleLifecycleState.error);
      return false;
    }
  }

  /// Requests Android to turn on the Bluetooth adapter.
  Future<bool> requestEnableBluetooth() async {
    if (!_adapter.isAndroid) {
      _setError(
        'Automatic Bluetooth enable is only supported on Android. '
        'Turn on Bluetooth in your computer/device settings.',
      );
      return false;
    }
    try {
      await _adapter.turnOn();
      _clearError();
      return true;
    } catch (e) {
      _setError('Could not turn on Bluetooth automatically: $e');
      return false;
    }
  }

  /// Starts BLE discovery.
  ///
  /// On Web Bluetooth, invokes `navigator.bluetooth.requestDevice()` immediately
  /// within the user click gesture to preserve transient user activation, then
  /// connects to the selected device over GATT.
  Future<void> startScan() async {
    if (_disposed ||
        _isScanning ||
        _isStartingScan ||
        _adapter.isScanningNow) {
      return;
    }

    _isStartingScan = true;
    try {
      if (_adapter.requiresUserGestureForScan) {
        await _startWebGestureScan();
        return;
      }

      final ready = await ensureReady();
      if (!ready || _disposed) return;

      _clearError();
      _allScanResults = const <BleDeviceModel>[];
      _visibleScanResults = const <BleDeviceModel>[];
      _rawDiscoveredCount = 0;
      _visibleScanCount = 0;
      _hasCompletedScan = false;
      _scanResultsController.add(const <BleDeviceModel>[]);
      _setStatus(BleConnectionStatus.scanning);
      _setLifecycle(BleLifecycleState.scanning);
      _appendLog(
        BleLogLevel.info,
        'Started BLE scan (target: "${_settings.targetDeviceName}", filterOnly: ${_settings.filterTargetInScan}).',
      );

      await _scanResultsSub?.cancel();
      _scanResultsSub = _adapter.scanResultsStream(_settings).listen(
        _handleScanResultsSnapshot,
        onError: (Object error) {
          _isScanning = false;
          if (!_disposed) _scanningStateController.add(false);
          _setError('BLE scan stream error: $error');
          _setStatus(BleConnectionStatus.error);
          _setLifecycle(BleLifecycleState.error);
        },
      );

      await _adapter.startScanWithSettings(_settings);
    } on BleLocationDisabledException catch (e) {
      _isScanning = false;
      if (!_disposed) _scanningStateController.add(false);
      _setError(e.message);
      _setStatus(BleConnectionStatus.error);
      _setLifecycle(BleLifecycleState.bluetoothUnavailable);
      unawaited(refreshDiagnostics());
    } on FlutterBluePlusException catch (e) {
      _isScanning = false;
      if (!_disposed) _scanningStateController.add(false);
      final msg = 'Scan failed: ${e.description ?? e.toString()}';
      _setError(msg);
      _setStatus(BleConnectionStatus.error);
      _setLifecycle(BleLifecycleState.error);
    } catch (e) {
      _isScanning = false;
      if (!_disposed) _scanningStateController.add(false);
      final msg = 'Scan failed: $e';
      _setError(msg);
      _setStatus(BleConnectionStatus.error);
      _setLifecycle(BleLifecycleState.error);
    } finally {
      _isStartingScan = false;
    }
  }

  Future<void> _startWebGestureScan() async {
    _clearError();
    _setStatus(BleConnectionStatus.scanning);
    _setLifecycle(BleLifecycleState.scanning);

    // Attach listener synchronously without awaiting prior cancellation so Chrome
    // and Edge retain transient user activation for navigator.bluetooth.requestDevice().
    final oldSub = _scanResultsSub;
    if (oldSub != null) {
      unawaited(oldSub.cancel());
    }

    BleDeviceModel? newlySelected;
    _scanResultsSub = _adapter.scanResultsStream(_settings).listen(
      (results) {
        if (_disposed) return;
        _handleScanResultsSnapshot(results);
        for (final m in results) {
          if (m.autoSelectConnect) {
            newlySelected = m;
            break;
          }
        }
      },
      onError: (Object error) {
        _setError('Web Bluetooth scan error: $error');
        _setLifecycle(BleLifecycleState.error);
      },
    );

    try {
      await _adapter.startScanWithSettings(_settings);
      if (_disposed) return;

      final selected = newlySelected;
      if (selected != null) {
        _activeDeviceModel = selected;
        _setLifecycle(BleLifecycleState.deviceSelected);
        if (!_settings.filterTargetInScan && !selected.isMicroGluTarget) {
          _appendLog(
            BleLogLevel.info,
            'Non-target BLE device selected (${selected.displayName}); proceeding to verify configured MicroGlu GATT service.',
          );
        }
        // Give the event loop a tick so scanResultsStream UI updates first.
        await Future<void>.delayed(Duration.zero);
        if (!_disposed) {
          await connectToDevice(selected);
        }
      }
    } on BleUserCancelledException catch (e) {
      _isScanning = false;
      if (!_disposed) _scanningStateController.add(false);
      _appendLog(BleLogLevel.warning, e.message);
      _setError(e.message);
      _setStatus(
        _activeConnection != null
            ? BleConnectionStatus.connected
            : BleConnectionStatus.disconnected,
      );
      _setLifecycle(
        _activeConnection != null
            ? BleLifecycleState.connected
            : BleLifecycleState.idle,
      );
    } on UnsupportedError catch (e) {
      _isScanning = false;
      if (!_disposed) _scanningStateController.add(false);
      final msg = e.message ?? e.toString();
      _setError(msg);
      _setStatus(BleConnectionStatus.error);
      _setLifecycle(BleLifecycleState.unsupported);
      unawaited(refreshDiagnostics());
    } catch (e) {
      _isScanning = false;
      if (!_disposed) _scanningStateController.add(false);
      final msg = e.toString().replaceFirst('Bad state: ', '');
      _setError(msg);
      _setStatus(BleConnectionStatus.error);
      _setLifecycle(BleLifecycleState.error);
      unawaited(refreshDiagnostics());
    } finally {
      _isScanning = false;
      if (!_disposed) {
        _scanningStateController.add(false);
      }
    }
  }

  void _handleScanResultsSnapshot(List<BleDeviceModel> results) {
    if (_disposed) return;

    // Deduplicate incoming results by remoteId while preserving latest RSSI/name.
    final deduped = <String, BleDeviceModel>{};

    for (final raw in results) {
      final manualOverride = _manualCategoryOverrides[raw.remoteId];
      final classification = BleDeviceModel.classifyPeripheral(
        remoteId: raw.remoteId,
        name: raw.name,
        advertisedServiceUuids: raw.advertisedServiceUuids,
        settings: _settings,
        manufacturerIds: raw.manufacturerIds,
        manualOverride: manualOverride,
      );
      deduped[raw.remoteId] = raw.copyWith(
        isMicroGluTarget:
            raw.isMicroGluTarget || classification.isMicroGluTarget,
        category: classification.category,
        identificationBasis: classification.basis,
      );
    }

    _allScanResults = deduped.values.toList(growable: false);
    _rawDiscoveredCount = _allScanResults.length;

    final models = <BleDeviceModel>[];
    for (final model in _allScanResults) {
      // Never hide a device already chosen in the browser chooser (autoSelectConnect)
      // just because its local name was omitted.
      if (_settings.filterTargetInScan &&
          !model.isMicroGluTarget &&
          !model.autoSelectConnect) {
        continue;
      }
      models.add(model);
    }

    models.sort((a, b) {
      if (a.isMicroGluTarget != b.isMicroGluTarget) {
        return a.isMicroGluTarget ? -1 : 1;
      }
      return b.rssi.compareTo(a.rssi);
    });

    _visibleScanResults = List<BleDeviceModel>.unmodifiable(models);
    _visibleScanCount = models.length;
    _scanResultsController.add(_visibleScanResults);
  }

  /// Stops an active BLE scan if running.
  Future<void> stopScan() async {
    try {
      if (_isScanning || _adapter.isScanningNow) {
        await _adapter.stopScan();
      }
      await _scanResultsSub?.cancel();
      _scanResultsSub = null;
      _isScanning = false;
      _scanningStateController.add(false);
      if (_currentStatus == BleConnectionStatus.scanning) {
        _setStatus(
          _activeConnection != null
              ? BleConnectionStatus.connected
              : BleConnectionStatus.disconnected,
        );
        _setLifecycle(
          _activeConnection != null
              ? BleLifecycleState.connected
              : BleLifecycleState.idle,
        );
      }
      _appendLog(BleLogLevel.info, 'Stopped BLE scan.');
    } catch (e) {
      _setError('Failed to stop scan cleanly: $e');
    }
  }

  /// Connects to the device identified by [deviceModel], discovers the
  /// configured GATT service & characteristic, and subscribes to notifications.
  Future<bool> connectToDevice(BleDeviceModel deviceModel) async {
    return _connectInternal(deviceModel, resetReconnectAttempts: true);
  }

  Future<bool> _connectInternal(
    BleDeviceModel deviceModel, {
    required bool resetReconnectAttempts,
  }) async {
    if (_disposed || _isConnecting) return false;
    _isConnecting = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _userInitiatedDisconnect = false;
    if (resetReconnectAttempts) {
      _reconnectAttempts = 0;
    }
    final generation = ++_lifecycleGeneration;

    try {
      if (!deviceModel.autoSelectConnect) {
        final ready = await ensureReady();
        if (!ready || _disposed || generation != _lifecycleGeneration) {
          return false;
        }
        await stopScan();
      }

      await _cleanupConnectionHandles();

      _activeDeviceModel = deviceModel;
      _batteryController.add(null);
      _updateCapabilities(const BleCharacteristicCapabilities.empty());
      _clearError();
      _setStatus(BleConnectionStatus.connecting);
      _setLifecycle(BleLifecycleState.connecting);
      _appendLog(
        BleLogLevel.info,
        'Connecting via GATT to ${deviceModel.displayName} (${deviceModel.remoteId})...',
      );

      final connection = await _adapter.connectAndDiscover(
        remoteId: deviceModel.remoteId,
        displayName: deviceModel.displayName,
        settings: _settings,
        timeout: BleConfig.connectionTimeout,
        onDiscovering: () {
          if (!_disposed && generation == _lifecycleGeneration) {
            _setStatus(BleConnectionStatus.discovering);
            _setLifecycle(BleLifecycleState.discoveringServices);
          }
        },
      );

      if (_disposed ||
          _userInitiatedDisconnect ||
          generation != _lifecycleGeneration) {
        await connection.close();
        return false;
      }

      _activeConnection = connection;
      _updateCapabilities(connection.capabilities);
      _capsSub = connection.capabilitiesStream.listen((caps) {
        if (!_disposed) {
          _updateCapabilities(caps);
        }
      });
      _appendLog(
        BleLogLevel.info,
        'Connected to ${deviceModel.category.shortLabel} (${deviceModel.displayName})! '
        '${connection.capabilities.serviceStatus}; '
        '${connection.capabilities.characteristicStatus}; '
        '${connection.capabilities.subscriptionStatus}.',
      );

      _valueSub = connection.telemetryBytesStream.listen((bytes) {
        if (!_disposed) {
          if (_currentStatus == BleConnectionStatus.connected) {
            _setLifecycle(BleLifecycleState.receivingData);
          }
          _logPacketPreview(BleLogLevel.rx, 'RX', bytes);
          _incomingBytesController.add(bytes);
        }
      });

      _batterySub = connection.batteryStream.listen((battery) {
        if (!_disposed) {
          _batteryController.add(battery);
        }
      });

      _connectionSub = connection.disconnectStream.listen((event) {
        if (_disposed || _isConnecting || generation != _lifecycleGeneration) {
          return;
        }
        if (_userInitiatedDisconnect) {
          unawaited(_cleanupConnectionHandles());
          _setStatus(BleConnectionStatus.disconnected);
          _setLifecycle(BleLifecycleState.disconnected);
          return;
        }
        final detail =
            (event.reason != null && event.reason!.trim().isNotEmpty)
                ? ' (${event.reason!.trim()})'
                : '';
        final msg = 'Unexpected ESP32 disconnection$detail.';
        _setError(msg);
        unawaited(_handleUnexpectedDrop());
      });

      _reconnectAttempts = 0;
      _clearError();
      _setStatus(BleConnectionStatus.connected);
      _setLifecycle(BleLifecycleState.connected);
      return true;
    } on TimeoutException {
      final msg =
          'Connection timed out after ${BleConfig.connectionTimeout.inSeconds}s. '
          'Check ESP32 power, antenna proximity, and advertising status.';
      _setError(msg);
      _setStatus(BleConnectionStatus.error);
      _setLifecycle(BleLifecycleState.error);
      await _cleanupConnectionHandles();
      return false;
    } on FlutterBluePlusException catch (e) {
      final msg = 'BLE connection failed: ${e.description ?? e.toString()}';
      _setError(msg);
      _setStatus(BleConnectionStatus.error);
      _setLifecycle(BleLifecycleState.error);
      await _cleanupConnectionHandles();
      return false;
    } catch (e) {
      final msg = e.toString().replaceFirst('Bad state: ', '');
      _setError(msg);
      _setStatus(BleConnectionStatus.error);
      _setLifecycle(BleLifecycleState.error);
      await _cleanupConnectionHandles();
      return false;
    } finally {
      _isConnecting = false;
    }
  }

  /// Manually assigns or corrects the hardware category of a discovered or
  /// active peripheral (`Android Phone`, `ESP32`, or `Other BLE Peripheral`).
  void setDeviceCategory(String remoteId, BleDeviceCategory category) {
    _manualCategoryOverrides[remoteId] = category;
    if (_activeDeviceModel?.remoteId == remoteId) {
      _activeDeviceModel = _activeDeviceModel!.copyWith(
        category: category,
        identificationBasis: 'Manual category selection (${category.shortLabel})',
      );
    }
    if (_allScanResults.isNotEmpty) {
      _handleScanResultsSnapshot(_allScanResults);
    }
    _appendLog(
      BleLogLevel.info,
      'Device $remoteId categorized manually as ${category.label}.',
    );
  }

  /// Switches telemetry/notification subscription to another discovered GATT
  /// characteristic on the currently connected peripheral.
  Future<bool> selectGattCharacteristic(
    String serviceUuid,
    String characteristicUuid,
  ) async {
    final conn = _activeConnection;
    if (conn == null || _currentStatus != BleConnectionStatus.connected) {
      _setError('Connect to a BLE peripheral before switching characteristics.');
      return false;
    }
    try {
      await conn.selectCharacteristic(serviceUuid, characteristicUuid);
      _updateCapabilities(conn.capabilities);
      _appendLog(
        BleLogLevel.info,
        'Switched active GATT characteristic to $serviceUuid / $characteristicUuid (${conn.capabilities.subscriptionStatus}).',
      );
      return true;
    } catch (e) {
      _setError('Failed to select characteristic: $e');
      return false;
    }
  }

  /// Reads a specific discovered characteristic by UUID (defaults to active).
  Future<List<int>?> readCharacteristic({
    String? serviceUuid,
    String? characteristicUuid,
  }) async {
    final conn = _activeConnection;
    if (conn == null || _currentStatus != BleConnectionStatus.connected) {
      _setError('Connect to a GATT peripheral before reading.');
      return null;
    }
    try {
      final bytes = (serviceUuid != null && characteristicUuid != null)
          ? await conn.readSpecificCharacteristic(
              serviceUuid,
              characteristicUuid,
            )
          : await conn.readCharacteristicValue();
      if (bytes == null || bytes.isEmpty) {
        _appendLog(BleLogLevel.info, 'GATT read returned 0 bytes.');
        return bytes;
      }
      _logPacketPreview(BleLogLevel.rx, 'Read', bytes);
      if (!_disposed) {
        _setLifecycle(BleLifecycleState.receivingData);
        _incomingBytesController.add(bytes);
      }
      return bytes;
    } catch (e) {
      _setError('Characteristic read failed: $e');
      return null;
    }
  }

  /// Checks hardware & OS capability for native Android BLE Peripheral Mode.
  Future<AndroidPeripheralServerStatus> refreshAndroidPeripheralStatus() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      _peripheralStatus = const AndroidPeripheralServerStatus(
        supported: false,
        statusMessage:
            'Browser mode cannot advertise as a BLE peripheral. Install the MicroGlu Android APK on an Android phone to broadcast test telemetry.',
      );
      if (!_disposed) _peripheralStatusController.add(_peripheralStatus);
      return _peripheralStatus;
    }
    try {
      final raw = await _peripheralChannel.invokeMapMethod<String, Object?>(
        'getStatus',
      );
      _peripheralStatus = _mapAndroidPeripheralStatus(raw);
    } on MissingPluginException {
      _peripheralStatus = const AndroidPeripheralServerStatus(
        supported: false,
        statusMessage: 'Android Peripheral server plugin unavailable in this build.',
      );
    } catch (e) {
      _peripheralStatus = AndroidPeripheralServerStatus(
        supported: false,
        statusMessage: 'Unable to query Android BLE peripheral status: $e',
      );
    }
    if (!_disposed) _peripheralStatusController.add(_peripheralStatus);
    return _peripheralStatus;
  }

  /// Starts advertising this Android phone as a BLE Peripheral + GATT Server
  /// exposing the configured MicroGlu service & characteristic UUIDs.
  Future<bool> startAndroidPeripheralServer() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      _setError(
        'Android BLE Peripheral mode requires the Android APK on a physical phone.',
      );
      return false;
    }
    try {
      _peripheralChannel.setMethodCallHandler((call) async {
        if (call.method == 'onIntervalUpdated' && call.arguments is int) {
          setAndroidPeripheralInterval(call.arguments as int);
        }
      });
      final perm = await BlePermissionHelper.requestPeripheralPermissions();
      if (!perm.granted) {
        _setError(perm.message);
        return false;
      }

      final raw = await _peripheralChannel.invokeMapMethod<String, Object?>(
        'start',
        <String, Object?>{
          'serviceUuid': BleConfig.toCanonicalUuid128(_settings.serviceUuid),
          'characteristicUuid':
              BleConfig.toCanonicalUuid128(_settings.characteristicUuid),
        },
      );
      _peripheralStatus = _mapAndroidPeripheralStatus(raw);
      if (!_disposed) _peripheralStatusController.add(_peripheralStatus);
      _appendLog(
        BleLogLevel.info,
        'Started Android BLE Peripheral GATT Server (${_settings.serviceUuid}).',
      );

      if (_autoAndroidTestTx) {
        _startAndroidPeripheralTxTimer();
      }
      return true;
    } catch (e) {
      final msg = 'Failed to start Android BLE Peripheral Server: $e';
      _setError(msg);
      _peripheralStatus = _peripheralStatus.copyWith(statusMessage: msg);
      if (!_disposed) _peripheralStatusController.add(_peripheralStatus);
      return false;
    }
  }

  /// Enables or disables scheduled test notifications during Android
  /// Peripheral Server Mode (obeys [_androidPeripheralIntervalSeconds]).
  void setAutoAndroidTest(bool enabled) {
    _autoAndroidTestTx = enabled;
    if (enabled && _peripheralStatus.serverRunning) {
      _startAndroidPeripheralTxTimer();
    } else {
      _androidPeripheralTxTimer?.cancel();
      _androidPeripheralTxTimer = null;
    }
  }

  /// Updates the Android Peripheral Server's scheduled notification interval
  /// (cancelling any previous timer so it never transmits every 2 seconds).
  void setAndroidPeripheralInterval(int seconds) {
    if (seconds <= 0) return;
    _androidPeripheralIntervalSeconds = seconds;
    _appendLog(
      BleLogLevel.info,
      '[SCHEDULE] Android peripheral interval set to ${seconds}s.',
    );
    if (_autoAndroidTestTx && _peripheralStatus.serverRunning) {
      _startAndroidPeripheralTxTimer();
    }
  }

  /// Emits one clearly labelled test telemetry packet from the Android GATT server.
  Future<void> sendAndroidTestPacket() async {
    if (!_peripheralStatus.serverRunning) return;
    _androidTestSignal =
        (_androidTestSignal + ((_testRand.nextDouble() * 3.0) - 1.5))
            .clamp(95.0, 165.0);
    final testCurrent = ((_androidTestSignal - 80.0) * 0.015).clamp(0.15, 1.8);
    final encoded = jsonEncode(<String, Object?>{
      'packet_type': 'measurement',
      'sensor_value': double.parse(_androidTestSignal.toStringAsFixed(2)),
      'current': double.parse(testCurrent.toStringAsFixed(3)),
      'interval_seconds': _androidPeripheralIntervalSeconds,
      'timestamp': DateTime.now().toIso8601String(),
      'status': 'android_test_peripheral',
      'calibrated': false,
    });
    final payload = '$encoded\n';

    try {
      final raw = await _peripheralChannel.invokeMapMethod<String, Object?>(
        'sendNotification',
        <String, Object?>{'payload': payload},
      );
      _peripheralStatus = _mapAndroidPeripheralStatus(raw);
      if (!_disposed) _peripheralStatusController.add(_peripheralStatus);
    } catch (e) {
      _appendLog(BleLogLevel.warning, 'Android test notify skipped: $e');
    }
  }

  /// Stops Android BLE Peripheral advertising and tears down the GATT server.
  Future<void> stopAndroidPeripheralServer() async {
    _androidPeripheralTxTimer?.cancel();
    _androidPeripheralTxTimer = null;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final raw = await _peripheralChannel.invokeMapMethod<String, Object?>(
        'stop',
      );
      _peripheralStatus = _mapAndroidPeripheralStatus(raw);
      if (!_disposed) _peripheralStatusController.add(_peripheralStatus);
      _appendLog(BleLogLevel.info, 'Stopped Android BLE Peripheral Server.');
    } catch (_) {}
  }

  void _startAndroidPeripheralTxTimer() {
    _androidPeripheralTxTimer?.cancel();
    _androidPeripheralTxTimer = Timer.periodic(
      Duration(seconds: _androidPeripheralIntervalSeconds),
      (_) => unawaited(sendAndroidTestPacket()),
    );
  }

  AndroidPeripheralServerStatus _mapAndroidPeripheralStatus(
    Map<String, Object?>? raw,
  ) {
    if (raw == null) return const AndroidPeripheralServerStatus();
    return AndroidPeripheralServerStatus(
      supported: (raw['supported'] as bool?) ?? false,
      isAdvertising: (raw['isAdvertising'] as bool?) ?? false,
      serverRunning: (raw['serverRunning'] as bool?) ?? false,
      deviceName: (raw['deviceName'] as String?) ?? 'MICROGLU_ANDROID',
      serviceUuid: (raw['serviceUuid'] as String?) ?? _settings.serviceUuid,
      characteristicUuid:
          (raw['characteristicUuid'] as String?) ?? _settings.characteristicUuid,
      subscribedCentralsCount: (raw['subscribedCount'] as int?) ?? 0,
      packetsSent: (raw['packetsSent'] as int?) ?? 0,
      statusMessage: (raw['statusMessage'] as String?) ?? '',
    );
  }

  /// Writes a UTF-8 command string to the connected characteristic when writable.
  Future<bool> writeCommand(
    String command, {
    bool withResponse = true,
  }) async {
    final conn = _activeConnection;
    if (conn == null || _currentStatus != BleConnectionStatus.connected) {
      _setError('Connect to a writable GATT characteristic before sending commands.');
      return false;
    }
    final trimmed = command.trim();
    if (trimmed.isEmpty) return false;

    try {
      final bytes = utf8.encode('$trimmed\n');
      await conn.writeCharacteristicValue(bytes, withResponse: withResponse);
      _logPacketPreview(BleLogLevel.tx, 'TX', bytes);
      _clearError();
      return true;
    } catch (e) {
      _setError('Characteristic write failed: $e');
      return false;
    }
  }

  /// Attempts to reconnect to the last selected peripheral.
  Future<bool> reconnect() async {
    final model = _activeDeviceModel;
    if (model == null) {
      _setError('No previous ESP32 device selected to reconnect.');
      return false;
    }
    return _connectInternal(model, resetReconnectAttempts: true);
  }

  /// Gracefully disconnects from the currently connected peripheral and stops
  /// any pending automatic reconnection attempts.
  Future<void> disconnect() async {
    _userInitiatedDisconnect = true;
    _lifecycleGeneration++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    await _cleanupConnectionHandles();
    _batteryController.add(null);
    _updateCapabilities(const BleCharacteristicCapabilities.empty());
    _clearError();
    _setStatus(BleConnectionStatus.disconnected);
    _setLifecycle(BleLifecycleState.disconnected);
    _appendLog(BleLogLevel.info, 'Disconnected from peripheral.');
  }

  /// Clears accumulated BLE communication logs.
  void clearLogs() {
    _logs.clear();
    if (!_disposed) {
      _logsController.add(const <BleLogEntry>[]);
    }
  }

  Future<void> _handleUnexpectedDrop() async {
    if (_disposed || _userInitiatedDisconnect) {
      await _cleanupConnectionHandles();
      _setStatus(BleConnectionStatus.disconnected);
      _setLifecycle(BleLifecycleState.disconnected);
      return;
    }

    await _cleanupConnectionHandles();
    _batteryController.add(null);
    _updateCapabilities(const BleCharacteristicCapabilities.empty());

    final model = _activeDeviceModel;
    final adapterUsable =
        _adapterState == BluetoothAdapterState.on || _adapter.isWeb;
    if (!_settings.autoReconnect ||
        model == null ||
        !adapterUsable ||
        _reconnectAttempts >= BleConfig.maxAutoReconnectAttempts) {
      if (_reconnectAttempts >= BleConfig.maxAutoReconnectAttempts) {
        _setError(
          'Auto-reconnect stopped after ${BleConfig.maxAutoReconnectAttempts} failed attempts.',
        );
      }
      _setStatus(BleConnectionStatus.disconnected);
      _setLifecycle(BleLifecycleState.disconnected);
      return;
    }

    _reconnectAttempts++;
    final scheduledGeneration = _lifecycleGeneration;
    _setStatus(BleConnectionStatus.reconnecting);
    _setLifecycle(BleLifecycleState.connecting);
    _appendLog(
      BleLogLevel.warning,
      'Scheduling auto-reconnect attempt $_reconnectAttempts/${BleConfig.maxAutoReconnectAttempts}...',
    );
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(_reconnectDelay, () async {
      if (_disposed ||
          _userInitiatedDisconnect ||
          scheduledGeneration != _lifecycleGeneration) {
        return;
      }
      final success = await _connectInternal(
        model,
        resetReconnectAttempts: false,
      );
      if (!success &&
          !_disposed &&
          !_userInitiatedDisconnect &&
          scheduledGeneration == _lifecycleGeneration) {
        await _handleUnexpectedDrop();
      }
    });
  }

  Future<void> _cleanupConnectionHandles() async {
    await _valueSub?.cancel();
    _valueSub = null;
    await _batterySub?.cancel();
    _batterySub = null;
    await _capsSub?.cancel();
    _capsSub = null;
    await _connectionSub?.cancel();
    _connectionSub = null;

    final active = _activeConnection;
    _activeConnection = null;
    if (active != null) {
      await active.close();
    }
  }

  void _updateCapabilities(BleCharacteristicCapabilities value) {
    _capabilities = value;
    if (!_disposed) {
      _capabilitiesController.add(value);
    }
  }

  void _setStatus(BleConnectionStatus status) {
    _currentStatus = status;
    if (!_disposed) {
      _statusController.add(status);
    }
  }

  void _setLifecycle(BleLifecycleState state) {
    _lifecycleState = state;
    if (!_disposed) {
      _lifecycleController.add(state);
    }
  }

  void _setError(String message) {
    _lastErrorMessage = message;
    _appendLog(BleLogLevel.error, message);
    if (!_disposed) {
      _errorController.add(message);
    }
  }

  void _clearError() {
    _lastErrorMessage = null;
    if (!_disposed) {
      _errorController.add(null);
    }
  }

  void _logPacketPreview(BleLogLevel level, String verb, List<int> bytes) {
    final decoded = utf8
        .decode(bytes, allowMalformed: true)
        .replaceAll('\r', r'\r')
        .replaceAll('\n', r'\n');
    final preview =
        decoded.length > 140 ? '${decoded.substring(0, 140)}...' : decoded;
    _appendLog(level, '$verb ${bytes.length} bytes: $preview');
  }

  void _appendLog(BleLogLevel level, String message) {
    _logs.insert(
      0,
      BleLogEntry(
        timestamp: DateTime.now(),
        level: level,
        message: message,
      ),
    );
    if (_logs.length > _maxLogEntries) {
      _logs.removeRange(_maxLogEntries, _logs.length);
    }
    if (!_disposed) {
      _logsController.add(List.unmodifiable(_logs));
    }
  }

  /// Releases all timers, subscriptions, and stream controllers.
  Future<void> dispose() async {
    _disposed = true;
    _userInitiatedDisconnect = true;
    _lifecycleGeneration++;
    _androidPeripheralTxTimer?.cancel();
    _androidPeripheralTxTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _diagnosticsSub?.cancel();
    await _adapterSub?.cancel();
    await _scanningSub?.cancel();
    await _scanResultsSub?.cancel();
    await _cleanupConnectionHandles();
    await _adapter.dispose();
    await _statusController.close();
    await _lifecycleController.close();
    await _scanResultsController.close();
    await _incomingBytesController.close();
    await _batteryController.close();
    await _errorController.close();
    await _adapterStateController.close();
    await _scanningStateController.close();
    await _permissionResultController.close();
    await _diagnosticsController.close();
    await _capabilitiesController.close();
    await _logsController.close();
    await _peripheralStatusController.close();
  }
}
