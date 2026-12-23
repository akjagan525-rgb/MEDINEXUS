import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/ble_diagnostics.dart';
import '../models/classic_bluetooth_device.dart';
import '../utils/permissions.dart';

/// Stream event emitted by [ClassicBluetoothAdapter].
class ClassicAdapterEvent {
  const ClassicAdapterEvent({
    required this.type,
    this.devices = const <ClassicBluetoothDeviceModel>[],
    this.isDiscovering = false,
    this.address,
    this.text,
    this.reason,
  });

  final String type;
  final List<ClassicBluetoothDeviceModel> devices;
  final bool isDiscovering;
  final String? address;
  final String? text;
  final String? reason;
}

/// Testable abstraction over Android's Bluetooth Classic (`BR/EDR` & `SPP`)
/// MethodChannel / EventChannel.
abstract class ClassicBluetoothAdapter {
  bool get isPlatformSupported;
  Stream<ClassicAdapterEvent> get eventStream;
  Future<ClassicEnvironmentStatus> getStatus();
  Future<List<ClassicBluetoothDeviceModel>> getBondedDevices();
  Future<bool> startDiscovery();
  Future<void> stopDiscovery();
  Future<List<String>> connectSpp(String address);
  Future<int> sendText(String payload);
  Future<void> disconnect();
  Future<void> dispose() async {}
}

/// Production Android [ClassicBluetoothAdapter] communicating with
/// `MicroGluClassicBluetoothManager.kt` over platform channels.
class MethodChannelClassicBluetoothAdapter implements ClassicBluetoothAdapter {
  static const MethodChannel _method =
      MethodChannel('com.microglu.microglu_app/android_classic_bt');
  static const EventChannel _events =
      EventChannel('com.microglu.microglu_app/android_classic_events');

  Stream<ClassicAdapterEvent>? _cachedEventStream;

  @override
  bool get isPlatformSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Stream<ClassicAdapterEvent> get eventStream {
    if (!isPlatformSupported) {
      return const Stream<ClassicAdapterEvent>.empty();
    }
    return _cachedEventStream ??=
        _events.receiveBroadcastStream().map((dynamic raw) {
      if (raw is! Map) {
        return const ClassicAdapterEvent(type: 'unknown');
      }
      final type = (raw['type'] as String?) ?? 'unknown';
      final rawDevices = raw['devices'];
      final devices = <ClassicBluetoothDeviceModel>[];
      if (rawDevices is List) {
        for (final item in rawDevices) {
          if (item is Map) {
            devices.add(ClassicBluetoothDeviceModel.fromMap(item));
          }
        }
      }
      return ClassicAdapterEvent(
        type: type,
        devices: devices,
        isDiscovering: (raw['isDiscovering'] as bool?) ?? false,
        address: raw['address'] as String?,
        text: raw['text'] as String?,
        reason: raw['reason'] as String?,
      );
    });
  }

  @override
  Future<ClassicEnvironmentStatus> getStatus() async {
    if (kIsWeb) {
      return const ClassicEnvironmentStatus(
        supported: false,
        enabled: false,
        isDiscovering: false,
        reason:
            'Web Bluetooth API only supports Bluetooth Low Energy (GATT). '
            'Bluetooth Classic (BR/EDR / SPP) requires the MicroGlu Android APK.',
      );
    }
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const ClassicEnvironmentStatus(
        supported: false,
        enabled: false,
        isDiscovering: false,
        reason: 'Bluetooth Classic is only implemented for the Android APK.',
      );
    }
    try {
      final raw = await _method.invokeMapMethod<String, Object?>('getStatus');
      return ClassicEnvironmentStatus(
        supported: (raw?['supported'] as bool?) ?? false,
        enabled: (raw?['enabled'] as bool?) ?? false,
        isDiscovering: (raw?['isDiscovering'] as bool?) ?? false,
        connectedAddress: raw?['connectedAddress'] as String?,
        connectedName: raw?['connectedName'] as String?,
      );
    } on MissingPluginException {
      return const ClassicEnvironmentStatus(
        supported: false,
        enabled: false,
        isDiscovering: false,
        reason: 'Native Classic Bluetooth channel unavailable in this host.',
      );
    }
  }

  @override
  Future<List<ClassicBluetoothDeviceModel>> getBondedDevices() async {
    if (!isPlatformSupported) return const <ClassicBluetoothDeviceModel>[];
    final raw = await _method.invokeListMethod<dynamic>('getBondedDevices');
    if (raw == null) return const <ClassicBluetoothDeviceModel>[];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(ClassicBluetoothDeviceModel.fromMap)
        .toList(growable: false);
  }

  @override
  Future<bool> startDiscovery() async {
    if (!isPlatformSupported) return false;
    final res = await _method.invokeMethod<bool>('startDiscovery');
    return res ?? false;
  }

  @override
  Future<void> stopDiscovery() async {
    if (!isPlatformSupported) return;
    await _method.invokeMethod<void>('stopDiscovery');
  }

  @override
  Future<List<String>> connectSpp(String address) async {
    final raw = await _method.invokeMapMethod<String, Object?>(
      'connect',
      <String, Object?>{'address': address},
    );
    final uuids = <String>[];
    final list = raw?['serviceUuids'];
    if (list is List) {
      for (final u in list) {
        if (u != null) uuids.add(u.toString().toLowerCase());
      }
    }
    return uuids;
  }

  @override
  Future<int> sendText(String payload) async {
    final sent = await _method.invokeMethod<int>(
      'sendText',
      <String, Object?>{'payload': payload},
    );
    return sent ?? payload.length;
  }

  @override
  Future<void> disconnect() async {
    if (!isPlatformSupported) return;
    await _method.invokeMethod<void>('disconnect');
  }

  @override
  Future<void> dispose() async {}
}

/// Manages Bluetooth Classic (BR/EDR & RFCOMM SPP) device discovery, pairing
/// listing, socket connections, and RX/TX streams completely independently from
/// the BLE (`BleService`) pipeline.
class ClassicBluetoothService {
  /// Creates a [ClassicBluetoothService].
  ClassicBluetoothService({
    ClassicBluetoothAdapter? adapter,
    Future<BlePermissionResult> Function()? requestPermissions,
    bool enablePlatformEvents = true,
  })  : _adapter = adapter ?? MethodChannelClassicBluetoothAdapter(),
        _requestPermissions =
            requestPermissions ?? BlePermissionHelper.requestBlePermissions {
    if (kIsWeb) {
      _status = ClassicConnectionStatus.unsupportedWeb;
    } else if (enablePlatformEvents && _adapter.isPlatformSupported) {
      _eventSub = _adapter.eventStream.listen(_handleAdapterEvent);
      unawaited(refreshStatus());
    }
  }

  static const int _maxLogs = 80;
  static const int _maxRxLines = 100;

  final ClassicBluetoothAdapter _adapter;
  final Future<BlePermissionResult> Function() _requestPermissions;

  final StreamController<ClassicConnectionStatus> _statusController =
      StreamController<ClassicConnectionStatus>.broadcast();
  final StreamController<List<ClassicBluetoothDeviceModel>> _devicesController =
      StreamController<List<ClassicBluetoothDeviceModel>>.broadcast();
  final StreamController<String?> _errorController =
      StreamController<String?>.broadcast();
  final StreamController<List<BleLogEntry>> _logsController =
      StreamController<List<BleLogEntry>>.broadcast();
  final StreamController<List<String>> _rxLinesController =
      StreamController<List<String>>.broadcast();

  StreamSubscription<ClassicAdapterEvent>? _eventSub;

  ClassicConnectionStatus _status = ClassicConnectionStatus.idle;
  List<ClassicBluetoothDeviceModel> _devices =
      const <ClassicBluetoothDeviceModel>[];
  ClassicBluetoothDeviceModel? _activeDevice;
  List<String> _connectedServiceUuids = const <String>[];
  String? _lastError;
  final List<BleLogEntry> _logs = <BleLogEntry>[];
  final List<String> _rxLines = <String>[];
  String _rxRemainder = '';
  bool _disposed = false;

  Stream<ClassicConnectionStatus> get statusStream => _statusController.stream;
  Stream<List<ClassicBluetoothDeviceModel>> get devicesStream =>
      _devicesController.stream;
  Stream<String?> get errorStream => _errorController.stream;
  Stream<List<BleLogEntry>> get logsStream => _logsController.stream;
  Stream<List<String>> get rxLinesStream => _rxLinesController.stream;

  bool get isSupported => _adapter.isPlatformSupported;
  ClassicConnectionStatus get currentStatus => _status;
  List<ClassicBluetoothDeviceModel> get devices => _devices;
  ClassicBluetoothDeviceModel? get activeDevice => _activeDevice;
  List<String> get connectedServiceUuids => _connectedServiceUuids;
  String? get lastError => _lastError;
  List<BleLogEntry> get logs => List.unmodifiable(_logs);
  List<String> get rxLines => List.unmodifiable(_rxLines);

  Future<ClassicEnvironmentStatus> refreshStatus() async {
    final env = await _adapter.getStatus();
    if (_disposed) return env;
    if (!env.supported) {
      _setStatus(ClassicConnectionStatus.unsupportedWeb);
      _lastError = env.reason;
      _errorController.add(_lastError);
      return env;
    }
    if (!env.enabled) {
      _setStatus(ClassicConnectionStatus.adapterOff);
      _setError('Bluetooth is turned off. Enable Bluetooth on Android to scan Classic devices.');
      return env;
    }
    if (_status == ClassicConnectionStatus.unsupportedWeb ||
        _status == ClassicConnectionStatus.adapterOff) {
      _setStatus(ClassicConnectionStatus.idle);
      _clearError();
    }
    try {
      final bonded = await _adapter.getBondedDevices();
      _setDevices(bonded);
    } catch (_) {}
    return env;
  }

  Future<void> startDiscovery() async {
    if (_disposed) return;
    if (!isSupported) {
      _setStatus(ClassicConnectionStatus.unsupportedWeb);
      _setError(
        'Bluetooth Classic (BR/EDR / SPP) is not supported by Web Bluetooth browsers. '
        'Use the native Android APK on an Android device.',
      );
      return;
    }

    final perm = await _requestPermissions();
    if (!perm.granted) {
      _setError(perm.message);
      _setStatus(ClassicConnectionStatus.permissionRequired);
      return;
    }

    final env = await _adapter.getStatus();
    if (!env.enabled) {
      _setStatus(ClassicConnectionStatus.adapterOff);
      _setError('Bluetooth adapter is turned off on this Android phone.');
      return;
    }

    _clearError();
    _setStatus(ClassicConnectionStatus.discovering);
    _addLog(
      BleLogLevel.info,
      'Starting native Android Bluetooth Classic discovery + bonded listing...',
    );

    try {
      final bonded = await _adapter.getBondedDevices();
      _setDevices(bonded);
      final started = await _adapter.startDiscovery();
      if (!started) {
        _setStatus(ClassicConnectionStatus.error);
        _setError('Android BluetoothAdapter.startDiscovery() did not start.');
      }
    } catch (e) {
      _setStatus(ClassicConnectionStatus.error);
      _setError('Classic discovery failed: $e');
    }
  }

  Future<void> stopDiscovery() async {
    if (!isSupported) return;
    await _adapter.stopDiscovery();
    if (_status == ClassicConnectionStatus.discovering) {
      _setStatus(
        _activeDevice != null
            ? ClassicConnectionStatus.connected
            : ClassicConnectionStatus.idle,
      );
    }
  }

  Future<bool> connect(ClassicBluetoothDeviceModel device) async {
    if (_disposed) return false;
    if (!isSupported) {
      _setStatus(ClassicConnectionStatus.unsupportedWeb);
      _setError('Bluetooth Classic is only supported in the Android APK.');
      return false;
    }

    final perm = await _requestPermissions();
    if (!perm.granted) {
      _setError(perm.message);
      _setStatus(ClassicConnectionStatus.permissionRequired);
      return false;
    }

    _clearError();
    _activeDevice = device;
    _rxRemainder = '';
    _setStatus(ClassicConnectionStatus.connecting);
    _addLog(
      BleLogLevel.info,
      'Opening RFCOMM SPP socket (00001101) to ${device.displayName} (${device.address})...',
    );

    try {
      final uuids = await _adapter.connectSpp(device.address);
      if (_disposed) return false;
      _connectedServiceUuids = uuids;
      _setStatus(ClassicConnectionStatus.connected);
      _addLog(
        BleLogLevel.info,
        'Classic SPP connected to ${device.displayName} (${uuids.length} profile UUIDs).',
      );
      return true;
    } catch (e) {
      _setStatus(ClassicConnectionStatus.error);
      _setError(e.toString().replaceFirst('PlatformException(', '').replaceFirst('Exception: ', ''));
      return false;
    }
  }

  Future<bool> reconnect() async {
    final target = _activeDevice;
    if (target == null) {
      _setError('No previous Bluetooth Classic device selected to reconnect.');
      return false;
    }
    return connect(target);
  }

  Future<bool> sendText(String command) async {
    if (_status != ClassicConnectionStatus.connected) {
      _setError('Connect a Bluetooth Classic SPP device before writing data.');
      return false;
    }
    final trimmed = command.trim();
    if (trimmed.isEmpty) return false;
    try {
      final payload = '$trimmed\n';
      final bytes = await _adapter.sendText(payload);
      _addLog(BleLogLevel.tx, 'TX ($bytes bytes): $trimmed');
      return true;
    } catch (e) {
      _setError('Classic SPP write failed: $e');
      return false;
    }
  }

  Future<void> disconnect() async {
    await _adapter.disconnect();
    _connectedServiceUuids = const <String>[];
    _clearError();
    _setStatus(ClassicConnectionStatus.disconnected);
    _addLog(BleLogLevel.info, 'Disconnected from Bluetooth Classic device.');
  }

  void clearLogs() {
    _logs.clear();
    _rxLines.clear();
    if (!_disposed) {
      _logsController.add(const <BleLogEntry>[]);
      _rxLinesController.add(const <String>[]);
    }
  }

  void _handleAdapterEvent(ClassicAdapterEvent event) {
    if (_disposed) return;
    switch (event.type) {
      case 'devices':
        _setDevices(event.devices);
        break;
      case 'discoveryFinished':
        _setDevices(event.devices);
        if (_status == ClassicConnectionStatus.discovering) {
          _setStatus(
            _activeDevice != null && _connectedServiceUuids.isNotEmpty
                ? ClassicConnectionStatus.connected
                : ClassicConnectionStatus.idle,
          );
        }
        _addLog(
          BleLogLevel.info,
          'Classic discovery completed (${_devices.length} unique BR/EDR & Dual-Mode devices).',
        );
        break;
      case 'data':
        final chunk = event.text ?? '';
        if (chunk.isNotEmpty) {
          _ingestRxChunk(chunk);
        }
        break;
      case 'disconnected':
        _connectedServiceUuids = const <String>[];
        if (_status == ClassicConnectionStatus.connected) {
          _setStatus(ClassicConnectionStatus.disconnected);
          _setError(event.reason ?? 'Classic Bluetooth connection closed.');
        }
        break;
    }
  }

  void _ingestRxChunk(String chunk) {
    _rxRemainder += chunk;
    final parts = _rxRemainder.split('\n');
    _rxRemainder = parts.removeLast();
    for (final line in parts) {
      final clean = line.trim();
      if (clean.isEmpty) continue;
      _rxLines.insert(0, clean);
      if (_rxLines.length > _maxRxLines) {
        _rxLines.removeRange(_maxRxLines, _rxLines.length);
      }
      _addLog(BleLogLevel.rx, 'RX SPP: $clean');
    }
    if (parts.isEmpty && _rxRemainder.length > 160) {
      final fragment = _rxRemainder.trim();
      _rxRemainder = '';
      if (fragment.isNotEmpty) {
        _rxLines.insert(0, fragment);
        _addLog(BleLogLevel.rx, 'RX SPP: $fragment');
      }
    }
    if (!_disposed) {
      _rxLinesController.add(List.unmodifiable(_rxLines));
    }
  }

  void _setDevices(List<ClassicBluetoothDeviceModel> list) {
    final deduped = <String, ClassicBluetoothDeviceModel>{};
    for (final item in list) {
      if (item.address.trim().isEmpty) continue;
      deduped[item.address] = item;
    }
    final sorted = deduped.values.toList()
      ..sort((a, b) {
        if (a.isBonded != b.isBonded) return a.isBonded ? -1 : 1;
        return a.displayName.compareTo(b.displayName);
      });
    _devices = List<ClassicBluetoothDeviceModel>.unmodifiable(sorted);
    if (!_disposed) {
      _devicesController.add(_devices);
    }
  }

  void _setStatus(ClassicConnectionStatus next) {
    _status = next;
    if (!_disposed) {
      _statusController.add(next);
    }
  }

  void _setError(String message) {
    _lastError = message;
    _addLog(BleLogLevel.error, message);
    if (!_disposed) {
      _errorController.add(message);
    }
  }

  void _clearError() {
    _lastError = null;
    if (!_disposed) {
      _errorController.add(null);
    }
  }

  void _addLog(BleLogLevel level, String message) {
    _logs.insert(
      0,
      BleLogEntry(timestamp: DateTime.now(), level: level, message: message),
    );
    if (_logs.length > _maxLogs) {
      _logs.removeRange(_maxLogs, _logs.length);
    }
    if (!_disposed) {
      _logsController.add(List.unmodifiable(_logs));
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _eventSub?.cancel();
    await _adapter.dispose();
    await _statusController.close();
    await _devicesController.close();
    await _errorController.close();
    await _logsController.close();
    await _rxLinesController.close();
  }
}
