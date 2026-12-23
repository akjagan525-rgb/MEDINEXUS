import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/ble_diagnostics.dart';
import '../models/classic_bluetooth_device.dart';
import '../services/classic_bluetooth_service.dart';

/// State provider exposing strictly-separated native Android Bluetooth Classic
/// (`BR/EDR` & `RFCOMM SPP`) discovery, connection lifecycle, and streams.
class ClassicBluetoothProvider extends ChangeNotifier {
  /// Creates a [ClassicBluetoothProvider] bound to [service].
  ClassicBluetoothProvider({required ClassicBluetoothService service})
      : _service = service {
    _bindStreams();
  }

  final ClassicBluetoothService _service;

  StreamSubscription<ClassicConnectionStatus>? _statusSub;
  StreamSubscription<List<ClassicBluetoothDeviceModel>>? _devicesSub;
  StreamSubscription<String?>? _errorSub;
  StreamSubscription<List<BleLogEntry>>? _logsSub;
  StreamSubscription<List<String>>? _rxSub;

  ClassicConnectionStatus _status = ClassicConnectionStatus.idle;
  List<ClassicBluetoothDeviceModel> _devices =
      const <ClassicBluetoothDeviceModel>[];
  String? _errorMessage;
  List<BleLogEntry> _logs = const <BleLogEntry>[];
  List<String> _rxLines = const <String>[];
  bool _disposed = false;

  bool get isSupported => _service.isSupported;
  ClassicConnectionStatus get status => _status;
  bool get isDiscovering => _status == ClassicConnectionStatus.discovering;
  bool get isConnected => _status == ClassicConnectionStatus.connected;
  List<ClassicBluetoothDeviceModel> get devices => _devices;
  ClassicBluetoothDeviceModel? get activeDevice => _service.activeDevice;
  List<String> get connectedServiceUuids => _service.connectedServiceUuids;
  String? get errorMessage => _errorMessage;
  List<BleLogEntry> get logs => _logs;
  List<String> get rxLines => _rxLines;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _sync() {
    _status = _service.currentStatus;
    _devices = _service.devices;
    _errorMessage = _service.lastError;
    _logs = _service.logs;
    _rxLines = _service.rxLines;
    _safeNotify();
  }

  void _bindStreams() {
    _status = _service.currentStatus;
    _devices = _service.devices;
    _errorMessage = _service.lastError;
    _logs = _service.logs;
    _rxLines = _service.rxLines;

    _statusSub = _service.statusStream.listen((s) {
      _status = s;
      _safeNotify();
    });
    _devicesSub = _service.devicesStream.listen((list) {
      _devices = list;
      _safeNotify();
    });
    _errorSub = _service.errorStream.listen((err) {
      _errorMessage = err;
      _safeNotify();
    });
    _logsSub = _service.logsStream.listen((entries) {
      _logs = entries;
      _safeNotify();
    });
    _rxSub = _service.rxLinesStream.listen((lines) {
      _rxLines = lines;
      _safeNotify();
    });
  }

  Future<ClassicEnvironmentStatus> refreshStatus() async {
    final env = await _service.refreshStatus();
    _sync();
    return env;
  }

  Future<void> startDiscovery() async {
    await _service.startDiscovery();
    _sync();
  }

  Future<void> stopDiscovery() async {
    await _service.stopDiscovery();
    _sync();
  }

  Future<bool> connect(ClassicBluetoothDeviceModel device) async {
    final ok = await _service.connect(device);
    _sync();
    return ok;
  }

  Future<bool> reconnect() async {
    final ok = await _service.reconnect();
    _sync();
    return ok;
  }

  Future<bool> sendText(String command) async {
    final ok = await _service.sendText(command);
    _sync();
    return ok;
  }

  Future<void> disconnect() async {
    await _service.disconnect();
    _sync();
  }

  void clearLogs() {
    _service.clearLogs();
    _sync();
  }

  @override
  void dispose() {
    _disposed = true;
    _statusSub?.cancel();
    _devicesSub?.cancel();
    _errorSub?.cancel();
    _logsSub?.cancel();
    _rxSub?.cancel();
    super.dispose();
  }
}
