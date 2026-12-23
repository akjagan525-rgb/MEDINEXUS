import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../config/ble_config.dart';
import '../models/ble_device_model.dart';
import '../models/ble_diagnostics.dart';
import '../services/ble_service.dart';
import '../utils/permissions.dart';

/// Connection alert events dispatched once per link drop or restoration.
enum BleAlertType {
  none,
  unexpectedDisconnect,
  reconnected,
}

/// State provider exposing Bluetooth adapter diagnostics, granular BLE
/// lifecycle state, scan results, GATT capabilities, communication logs,
/// reconnection progress, and hardware-supplied battery.
class BleProvider extends ChangeNotifier {
  /// Creates a [BleProvider] bound to [bleService].
  BleProvider({required BleService bleService}) : _bleService = bleService {
    _bindStreams();
  }

  final BleService _bleService;

  StreamSubscription<BleConnectionStatus>? _statusSub;
  StreamSubscription<BleLifecycleState>? _lifecycleSub;
  StreamSubscription<List<BleDeviceModel>>? _scanSub;
  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  StreamSubscription<bool>? _scanningSub;
  StreamSubscription<int?>? _batterySub;
  StreamSubscription<String?>? _errorSub;
  StreamSubscription<BlePermissionResult>? _permissionSub;
  StreamSubscription<BleEnvironmentDiagnostics>? _diagnosticsSub;
  StreamSubscription<BleCharacteristicCapabilities>? _capabilitiesSub;
  StreamSubscription<List<BleLogEntry>>? _logsSub;
  StreamSubscription<AndroidPeripheralServerStatus>? _peripheralSub;

  BleConnectionStatus _status = BleConnectionStatus.disconnected;
  BleLifecycleState _lifecycleState = BleLifecycleState.idle;
  BluetoothAdapterState _adapterState = BluetoothAdapterState.unknown;
  List<BleDeviceModel> _scanResults = const <BleDeviceModel>[];
  BleDiscoveryFilterTab _selectedFilterTab = BleDiscoveryFilterTab.all;
  bool _isScanning = false;
  int? _batteryPercent;
  String? _errorMessage;
  bool _permissionGranted = true;
  bool _permissionPermanentlyDenied = false;
  bool _locationServiceDisabled = false;
  bool _disposed = false;
  bool _wasConnected = false;
  bool _unexpectedDisconnectActive = false;
  bool _disconnectAlertDispatched = false;
  BleAlertType _lastConnectionAlert = BleAlertType.none;
  int _connectionAlertEventId = 0;
  RuntimeBleSettings _settings = const RuntimeBleSettings();
  BleEnvironmentDiagnostics _diagnostics =
      const BleEnvironmentDiagnostics.initial();
  BleCharacteristicCapabilities _capabilities =
      const BleCharacteristicCapabilities.empty();
  AndroidPeripheralServerStatus _androidPeripheralStatus =
      const AndroidPeripheralServerStatus();
  List<BleLogEntry> _logs = const <BleLogEntry>[];

  /// Current BLE connection status.
  BleConnectionStatus get status => _status;

  /// Current canonical BLE lifecycle state (`UNSUPPORTED` .. `ERROR`).
  BleLifecycleState get lifecycleState => _lifecycleState;

  /// Current Bluetooth adapter state.
  BluetoothAdapterState get adapterState => _adapterState;

  /// Host/browser Bluetooth diagnostic snapshot.
  BleEnvironmentDiagnostics get diagnostics => _diagnostics;

  /// Discovered characteristic capabilities and service/char statuses.
  BleCharacteristicCapabilities get capabilities => _capabilities;

  /// Timestamped BLE & GATT communication logs (newest-first).
  List<BleLogEntry> get logs => _logs;

  /// Native Android BLE Peripheral GATT server status snapshot.
  AndroidPeripheralServerStatus get androidPeripheralStatus =>
      _androidPeripheralStatus;

  /// Whether scheduled test notifications are enabled during Android Peripheral mode.
  bool get isAutoAndroidTestActive => _bleService.isAutoAndroidTestActive;

  /// Active category filter tab in the Device Selection Dashboard.
  BleDiscoveryFilterTab get selectedFilterTab => _selectedFilterTab;

  /// Discovered BLE peripherals sorted with MicroGlu targets first.
  List<BleDeviceModel> get scanResults => _scanResults;

  /// Discovered peripherals filtered by [selectedFilterTab].
  List<BleDeviceModel> get filteredScanResults {
    return switch (_selectedFilterTab) {
      BleDiscoveryFilterTab.all => _scanResults,
      BleDiscoveryFilterTab.androidPhone => _scanResults
          .where((d) => d.category == BleDeviceCategory.androidPhone)
          .toList(growable: false),
      BleDiscoveryFilterTab.esp32 => _scanResults
          .where((d) => d.category == BleDeviceCategory.esp32)
          .toList(growable: false),
      BleDiscoveryFilterTab.other => _scanResults
          .where((d) => d.category == BleDeviceCategory.other)
          .toList(growable: false),
    };
  }

  /// Counts of currently discovered devices per hardware category.
  int countForTab(BleDiscoveryFilterTab tab) {
    return switch (tab) {
      BleDiscoveryFilterTab.all => _scanResults.length,
      BleDiscoveryFilterTab.androidPhone => _scanResults
          .where((d) => d.category == BleDeviceCategory.androidPhone)
          .length,
      BleDiscoveryFilterTab.esp32 =>
        _scanResults.where((d) => d.category == BleDeviceCategory.esp32).length,
      BleDiscoveryFilterTab.other =>
        _scanResults.where((d) => d.category == BleDeviceCategory.other).length,
    };
  }

  /// Whether a BLE scan or browser chooser request is currently in progress.
  bool get isScanning => _isScanning;

  /// Hardware-supplied battery percentage (`null` unless supplied by ESP32).
  int? get batteryPercent => _batteryPercent;

  /// Active BLE error message, or `null` when healthy.
  String? get errorMessage => _errorMessage;

  /// Whether BLE permissions are currently granted.
  bool get permissionGranted => _permissionGranted;

  /// Whether the user permanently denied Bluetooth permissions.
  bool get permissionPermanentlyDenied => _permissionPermanentlyDenied;

  /// True on Android 11 and earlier when Location Services must be enabled for BLE scan.
  bool get locationServiceDisabled => _locationServiceDisabled;

  /// Raw count of BLE peripherals seen during the scan before target filtering.
  int get rawDiscoveredCount => _bleService.rawDiscoveredCount;

  /// Count of nearby peripherals hidden by `filterTargetInScan`.
  int get filteredOutCount => _bleService.filteredOutCount;

  /// Whether at least one BLE scan has finished in this session.
  bool get hasCompletedScan => _bleService.hasCompletedScan;

  /// Currently selected or connected BLE peripheral.
  BleDeviceModel? get activeDevice => _bleService.activeDevice;

  /// Current runtime BLE settings.
  RuntimeBleSettings get settings => _settings;

  /// Current automatic reconnection attempt number (`0` when not retrying).
  int get reconnectAttempts => _bleService.reconnectAttempts;

  /// Maximum automatic reconnection retries configured.
  int get maxReconnectAttempts => BleConfig.maxAutoReconnectAttempts;

  /// Whether a physical ESP32 peripheral is actively connected.
  bool get isConnected => _status == BleConnectionStatus.connected;

  /// Whether the most recent disconnection was triggered explicitly by the user.
  bool get isUserInitiatedDisconnect => _bleService.isUserInitiatedDisconnect;

  /// Whether Bluetooth is currently powered on / available.
  bool get isBluetoothOn => _adapterState == BluetoothAdapterState.on;

  /// Broadcast stream of raw notification/read bytes from the connected ESP32.
  Stream<List<int>> get incomingBytesStream => _bleService.incomingBytesStream;

  /// Whether an unexpected Bluetooth drop is currently active (banner state).
  bool get isUnexpectedlyDisconnected => _unexpectedDisconnectActive;

  /// Most recent connection alert event type.
  BleAlertType get lastConnectionAlert => _lastConnectionAlert;

  /// Monotonically incremented ID for one-shot disconnect/reconnect notifications.
  int get connectionAlertEventId => _connectionAlertEventId;

  /// Dismisses the persistent unexpected-disconnection banner without re-arming
  /// duplicate SnackBar alerts until a new connection succeeds.
  void dismissUnexpectedDisconnectAlert() {
    if (_unexpectedDisconnectActive) {
      _unexpectedDisconnectActive = false;
      _safeNotify();
    }
  }

  void _processConnectionTransition(BleConnectionStatus next) {
    if (next == BleConnectionStatus.connected) {
      if (_disconnectAlertDispatched) {
        _unexpectedDisconnectActive = false;
        _disconnectAlertDispatched = false;
        _lastConnectionAlert = BleAlertType.reconnected;
        _connectionAlertEventId++;
      }
      _wasConnected = true;
      return;
    }

    final isDropState = next == BleConnectionStatus.disconnected ||
        next == BleConnectionStatus.reconnecting ||
        next == BleConnectionStatus.error;
    if (!isDropState) return;

    if (_bleService.isUserInitiatedDisconnect) {
      _wasConnected = false;
      _unexpectedDisconnectActive = false;
      _disconnectAlertDispatched = false;
      _lastConnectionAlert = BleAlertType.none;
    } else if (_wasConnected && !_disconnectAlertDispatched) {
      _wasConnected = false;
      _unexpectedDisconnectActive = true;
      _disconnectAlertDispatched = true;
      _lastConnectionAlert = BleAlertType.unexpectedDisconnect;
      _connectionAlertEventId++;
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _syncFromService() {
    _status = _bleService.currentStatus;
    _processConnectionTransition(_status);
    _lifecycleState = _bleService.lifecycleState;
    _adapterState = _bleService.adapterState;
    _scanResults = _bleService.scanResults;
    _isScanning = _bleService.isScanning;
    _errorMessage = _bleService.lastErrorMessage;
    _diagnostics = _bleService.diagnostics;
    _capabilities = _bleService.capabilities;
    _androidPeripheralStatus = _bleService.androidPeripheralStatus;
    _logs = _bleService.logs;
    final perm = _bleService.lastPermissionResult;
    if (perm != null) {
      _permissionGranted = perm.granted;
      _permissionPermanentlyDenied = perm.permanentlyDenied;
      _locationServiceDisabled = perm.locationServiceDisabled;
    } else if (_diagnostics.locationServiceRequired) {
      _locationServiceDisabled = !_diagnostics.locationServiceEnabled;
    } else {
      _locationServiceDisabled = false;
    }
    _safeNotify();
  }

  void _bindStreams() {
    _status = _bleService.currentStatus;
    _lifecycleState = _bleService.lifecycleState;
    _adapterState = _bleService.adapterState;
    _diagnostics = _bleService.diagnostics;
    _capabilities = _bleService.capabilities;
    _androidPeripheralStatus = _bleService.androidPeripheralStatus;
    _logs = _bleService.logs;

    _statusSub = _bleService.statusStream.listen((status) {
      _status = status;
      _processConnectionTransition(status);
      _safeNotify();
    });
    _lifecycleSub = _bleService.lifecycleStream.listen((state) {
      _lifecycleState = state;
      _safeNotify();
    });
    _scanSub = _bleService.scanResultsStream.listen((results) {
      _scanResults = results;
      _safeNotify();
    });
    _adapterSub = _bleService.adapterStateStream.listen((state) {
      _adapterState = state;
      _safeNotify();
    });
    _scanningSub = _bleService.scanningStateStream.listen((scanning) {
      _isScanning = scanning;
      _safeNotify();
    });
    _batterySub = _bleService.batteryStream.listen((battery) {
      _batteryPercent = battery;
      _safeNotify();
    });
    _errorSub = _bleService.errorStream.listen((error) {
      _errorMessage = error;
      _safeNotify();
    });
    _permissionSub = _bleService.permissionResultStream.listen((result) {
      _permissionGranted = result.granted;
      _permissionPermanentlyDenied = result.permanentlyDenied;
      _locationServiceDisabled = result.locationServiceDisabled;
      _safeNotify();
    });
    _diagnosticsSub = _bleService.diagnosticsStream.listen((diag) {
      _diagnostics = diag;
      _locationServiceDisabled =
          diag.locationServiceRequired && !diag.locationServiceEnabled;
      _safeNotify();
    });
    _capabilitiesSub = _bleService.capabilitiesStream.listen((caps) {
      _capabilities = caps;
      _safeNotify();
    });
    _logsSub = _bleService.logsStream.listen((entries) {
      _logs = entries;
      _safeNotify();
    });
    _peripheralSub =
        _bleService.androidPeripheralStatusStream.listen((status) {
      _androidPeripheralStatus = status;
      _safeNotify();
    });
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      unawaited(refreshAndroidPeripheralStatus());
    }
  }

  /// Refreshes browser/platform Web Bluetooth diagnostics and availability state.
  Future<BleEnvironmentDiagnostics> refreshDiagnostics() async {
    final diag = await _bleService.refreshDiagnostics();
    _syncFromService();
    return diag;
  }

  /// Checks current BLE permission & location state without prompting.
  Future<void> refreshPermissionStatus() async {
    _permissionGranted = await BlePermissionHelper.hasRequiredPermissions();
    final info = await BlePermissionHelper.getAndroidSystemInfo();
    _locationServiceDisabled =
        info.requiresLocationServicesForScan && !info.locationEnabled;
    _safeNotify();
  }

  /// Requests Android runtime BLE permissions explicitly.
  Future<bool> requestPermissions() async {
    final result = await BlePermissionHelper.requestBlePermissions();
    _permissionGranted = result.granted;
    _permissionPermanentlyDenied = result.permanentlyDenied;
    _locationServiceDisabled = result.locationServiceDisabled;
    _errorMessage = (result.granted && !result.locationServiceDisabled)
        ? null
        : result.message;
    _safeNotify();
    return result.granted;
  }

  /// Opens Android App Settings when permissions are permanently denied.
  Future<void> openAppSettings() async {
    await BlePermissionHelper.openSettings();
  }

  /// Opens Android Location Services settings (Android <= 11 BLE scan requirement).
  Future<void> openLocationSettings() async {
    await BlePermissionHelper.openLocationSettings();
  }

  /// Opens Android Bluetooth system settings screen.
  Future<void> openBluetoothSettings() async {
    await BlePermissionHelper.openBluetoothSettings();
  }

  /// Applies updated runtime BLE configuration (device name, UUIDs, flags).
  void updateBleSettings(RuntimeBleSettings updated) {
    _settings = updated;
    _bleService.updateSettings(updated);
    _safeNotify();
  }

  /// Requests Android to turn on Bluetooth.
  Future<bool> turnOnBluetooth() async {
    final ok = await _bleService.requestEnableBluetooth();
    _syncFromService();
    return ok;
  }

  /// Initiates a BLE scan (or opens browser Web Bluetooth chooser on Web).
  Future<void> startScan() async {
    await _bleService.startScan();
    _syncFromService();
  }

  /// Stops an active BLE scan.
  Future<void> stopScan() async {
    await _bleService.stopScan();
    _syncFromService();
  }

  /// Switches the active dashboard device category filter tab.
  void setFilterTab(BleDiscoveryFilterTab tab) {
    _selectedFilterTab = tab;
    _safeNotify();
  }

  /// Manually sets/overrides the hardware category of a discovered/active device.
  void setDeviceCategory(String remoteId, BleDeviceCategory category) {
    _bleService.setDeviceCategory(remoteId, category);
    _syncFromService();
  }

  /// Connects to [device] and subscribes to notifications.
  Future<bool> connectToDevice(BleDeviceModel device) async {
    final ok = await _bleService.connectToDevice(device);
    _syncFromService();
    return ok;
  }

  /// Switches active GATT subscription/telemetry to another discovered characteristic.
  Future<bool> selectGattCharacteristic(
    String serviceUuid,
    String characteristicUuid,
  ) async {
    final ok =
        await _bleService.selectGattCharacteristic(serviceUuid, characteristicUuid);
    _syncFromService();
    return ok;
  }

  /// Triggers an explicit GATT characteristic read (for active or specified UUIDs).
  Future<List<int>?> readCharacteristic({
    String? serviceUuid,
    String? characteristicUuid,
  }) async {
    final bytes = await _bleService.readCharacteristic(
      serviceUuid: serviceUuid,
      characteristicUuid: characteristicUuid,
    );
    _syncFromService();
    return bytes;
  }

  /// Checks hardware & OS support for native Android BLE Peripheral Server Mode.
  Future<AndroidPeripheralServerStatus> refreshAndroidPeripheralStatus() async {
    final status = await _bleService.refreshAndroidPeripheralStatus();
    _syncFromService();
    return status;
  }

  /// Starts native Android BLE Peripheral advertising & GATT server.
  Future<bool> startAndroidPeripheralServer() async {
    final ok = await _bleService.startAndroidPeripheralServer();
    _syncFromService();
    return ok;
  }

  /// Stops native Android BLE Peripheral advertising & GATT server.
  Future<void> stopAndroidPeripheralServer() async {
    await _bleService.stopAndroidPeripheralServer();
    _syncFromService();
  }

  /// Emits one clearly labelled test notification from the Android Peripheral server.
  Future<void> sendAndroidTestPacket() async {
    await _bleService.sendAndroidTestPacket();
    _syncFromService();
  }

  /// Toggles scheduled test transmissions during Android Peripheral mode.
  void setAutoAndroidTest(bool enabled) {
    _bleService.setAutoAndroidTest(enabled);
    _syncFromService();
  }

  /// Configured interval (seconds) for Android Peripheral Server notifications.
  int get androidPeripheralIntervalSeconds =>
      _bleService.androidPeripheralIntervalSeconds;

  /// Updates the Android Peripheral Server notification interval.
  void setAndroidPeripheralInterval(int seconds) {
    _bleService.setAndroidPeripheralInterval(seconds);
    _syncFromService();
  }

  /// Sends a UTF-8 command string to the connected characteristic when writable.
  Future<bool> writeCommand(
    String command, {
    bool withResponse = true,
  }) async {
    final ok = await _bleService.writeCommand(
      command,
      withResponse: withResponse,
    );
    _syncFromService();
    return ok;
  }

  /// Attempts to reconnect to the last selected ESP32 device.
  Future<bool> reconnect() async {
    final ok = await _bleService.reconnect();
    _syncFromService();
    return ok;
  }

  /// Disconnects from the active ESP32 peripheral.
  Future<void> disconnect() async {
    await _bleService.disconnect();
    _syncFromService();
  }

  /// Clears accumulated timestamped BLE communication logs.
  void clearLogs() {
    _bleService.clearLogs();
    _syncFromService();
  }

  /// Clears any displayed BLE error banner.
  void clearError() {
    _errorMessage = null;
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    _statusSub?.cancel();
    _lifecycleSub?.cancel();
    _scanSub?.cancel();
    _adapterSub?.cancel();
    _scanningSub?.cancel();
    _batterySub?.cancel();
    _errorSub?.cancel();
    _permissionSub?.cancel();
    _diagnosticsSub?.cancel();
    _capabilitiesSub?.cancel();
    _logsSub?.cancel();
    _peripheralSub?.cancel();
    super.dispose();
  }
}
