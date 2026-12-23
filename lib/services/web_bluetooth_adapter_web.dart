import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:web/web.dart' as web;

import '../config/ble_config.dart';
import '../models/ble_device_model.dart';
import '../models/ble_diagnostics.dart';
import 'ble_service.dart';

// ---------------------------------------------------------------------------
// Minimal self-contained Web Bluetooth JS interop bindings (`dart:js_interop`)
// ---------------------------------------------------------------------------

extension type _BluetoothPermissionDescriptor._(JSObject _) implements JSObject {
  external factory _BluetoothPermissionDescriptor({String name});
}

extension type _WebPermissions._(JSObject _) implements JSObject {
  external JSPromise<JSObject> query(_BluetoothPermissionDescriptor descriptor);
}

extension type _WebBluetoothApi._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> getAvailability();
  external JSPromise<_WebBluetoothDevice> requestDevice([
    _RequestDeviceOptions options,
  ]);
  external void addEventListener(String type, JSFunction listener);
  external void removeEventListener(String type, JSFunction listener);
}

extension type _RequestDeviceOptions._(JSObject _) implements JSObject {
  external factory _RequestDeviceOptions({
    JSArray<_BluetoothLEScanFilterInit> filters,
    JSArray<JSString> optionalServices,
    bool acceptAllDevices,
  });
}

extension type _BluetoothLEScanFilterInit._(JSObject _) implements JSObject {
  external factory _BluetoothLEScanFilterInit({
    JSArray<JSString> services,
    String name,
  });
}

extension type _WebBluetoothDevice._(JSObject _) implements JSObject {
  external String get id;
  external String? get name;
  external _WebBluetoothRemoteGattServer? get gatt;
  external void addEventListener(String type, JSFunction listener);
  external void removeEventListener(String type, JSFunction listener);
}

extension type _WebBluetoothRemoteGattServer._(JSObject _)
    implements JSObject {
  external bool get connected;
  external JSPromise<_WebBluetoothRemoteGattServer> connect();
  external void disconnect();
  external JSPromise<_WebBluetoothRemoteGattService> getPrimaryService(
    String serviceUuid,
  );
  external JSPromise<JSArray<_WebBluetoothRemoteGattService>>
      getPrimaryServices();
}

extension type _WebBluetoothRemoteGattService._(JSObject _)
    implements JSObject {
  external String get uuid;
  external JSPromise<_WebBluetoothRemoteGattCharacteristic> getCharacteristic(
    String characteristicUuid,
  );
  external JSPromise<JSArray<_WebBluetoothRemoteGattCharacteristic>>
      getCharacteristics();
}

extension type _WebBluetoothRemoteGattCharacteristic._(JSObject _)
    implements JSObject {
  external String get uuid;
  external JSDataView? get value;
  external _WebBluetoothCharacteristicProperties get properties;
  external JSPromise<JSDataView> readValue();
  external JSPromise<JSAny?> writeValueWithResponse(JSUint8Array value);
  external JSPromise<JSAny?> writeValueWithoutResponse(JSUint8Array value);
  external JSPromise<_WebBluetoothRemoteGattCharacteristic>
      startNotifications();
  external JSPromise<_WebBluetoothRemoteGattCharacteristic>
      stopNotifications();
  external void addEventListener(String type, JSFunction listener);
  external void removeEventListener(String type, JSFunction listener);
}

extension type _WebBluetoothCharacteristicProperties._(JSObject _)
    implements JSObject {
  external bool get broadcast;
  external bool get read;
  external bool get writeWithoutResponse;
  external bool get write;
  external bool get notify;
  external bool get indicate;
}

/// Instantiates the Web Bluetooth adapter on browser builds.
BleAdapter? createPlatformWebBleAdapter({
  void Function(String message)? onDebugLog,
}) {
  return WebBluetoothBleAdapter(onDebugLog: onDebugLog);
}

/// Browser Web Bluetooth implementation of [BleAdapter].
///
/// Supports universal peripheral discovery (`acceptAllDevices: true` with
/// configured MicroGlu + standard GATT `optionalServices`), target-filtered
/// discovery, full multi-service GATT discovery, notifications/read/write across
/// any accessible characteristic, and `gattserverdisconnected` handling.
class WebBluetoothBleAdapter implements BleAdapter {
  WebBluetoothBleAdapter({this.onDebugLog});

  final void Function(String message)? onDebugLog;

  final Map<String, _WebBluetoothDevice> _selectedDevices =
      <String, _WebBluetoothDevice>{};

  final StreamController<BluetoothAdapterState> _adapterStateController =
      StreamController<BluetoothAdapterState>.broadcast();
  final StreamController<bool> _isScanningController =
      StreamController<bool>.broadcast();
  final StreamController<List<BleDeviceModel>> _scanResultsController =
      StreamController<List<BleDeviceModel>>.broadcast();
  final StreamController<BleEnvironmentDiagnostics> _diagnosticsController =
      StreamController<BleEnvironmentDiagnostics>.broadcast();

  BluetoothAdapterState _adapterState = BluetoothAdapterState.unknown;
  BleEnvironmentDiagnostics _diagnostics =
      const BleEnvironmentDiagnostics.initial(
    browserName: 'Web Browser',
    isWeb: true,
  );

  bool _isScanning = false;
  bool _isRequestingDevice = false;
  bool _disposed = false;
  bool _availabilityListenerAttached = false;
  JSFunction? _availabilityJsListener;
  RuntimeBleSettings _lastSettings = const RuntimeBleSettings();

  @override
  bool get isWeb => true;

  @override
  bool get requiresUserGestureForScan => true;

  @override
  bool get supportsPlatformStreams => true;

  @override
  bool get isAndroid => false;

  @override
  BluetoothAdapterState get adapterStateNow => _adapterState;

  @override
  Stream<BluetoothAdapterState> get adapterStateStream =>
      _adapterStateController.stream;

  @override
  bool get isScanningNow => _isScanning;

  @override
  Stream<bool> get isScanningStream => _isScanningController.stream;

  @override
  BleEnvironmentDiagnostics get currentDiagnostics => _diagnostics;

  @override
  Stream<BleEnvironmentDiagnostics> get diagnosticsStream =>
      _diagnosticsController.stream;

  _WebBluetoothApi? _getNavigatorBluetooth() {
    try {
      final nav = web.window.navigator as JSObject;
      if (!nav.has('bluetooth')) return null;
      final bt = nav.getProperty('bluetooth'.toJS);
      if (bt == null || bt.isUndefinedOrNull) return null;
      return bt as _WebBluetoothApi;
    } catch (_) {
      return null;
    }
  }

  String _detectBrowserName() {
    try {
      final ua = web.window.navigator.userAgent;
      if (ua.contains('Edg/')) return 'Microsoft Edge';
      if (ua.contains('OPR/') || ua.contains('Opera')) return 'Opera';
      if (ua.contains('Firefox/')) return 'Mozilla Firefox';
      if (ua.contains('Chrome/')) {
        final nav = web.window.navigator as JSObject;
        if (nav.has('brave')) return 'Brave Browser';
        return 'Google Chrome';
      }
      if (ua.contains('Safari/')) return 'Apple Safari';
      return 'Web Browser';
    } catch (_) {
      return 'Web Browser';
    }
  }

  String _extractDomErrorName(Object error) {
    try {
      if (error.isA<JSObject>()) {
        final obj = error as JSObject;
        if (obj.has('name')) {
          final raw = obj.getProperty('name'.toJS);
          if (raw != null && raw.isA<JSString>()) {
            return (raw as JSString).toDart;
          }
        }
      }
    } catch (_) {}
    final text = error.toString();
    for (final name in const <String>[
      'NotFoundError',
      'SecurityError',
      'NotAllowedError',
      'NotSupportedError',
      'NetworkError',
      'InvalidStateError',
      'AbortError',
      'TypeError',
    ]) {
      if (text.contains(name)) return name;
    }
    return '';
  }

  String _extractDomErrorMessage(Object error) {
    try {
      if (error.isA<JSObject>()) {
        final obj = error as JSObject;
        if (obj.has('message')) {
          final raw = obj.getProperty('message'.toJS);
          if (raw != null && raw.isA<JSString>()) {
            return (raw as JSString).toDart;
          }
        }
      }
    } catch (_) {}
    return error.toString();
  }

  void _attachAvailabilityListener(_WebBluetoothApi bt) {
    if (_availabilityListenerAttached || _disposed) return;
    try {
      _availabilityJsListener = ((web.Event event) {
        if (_disposed) return;
        unawaited(diagnoseEnvironment());
      }).toJS;
      bt.addEventListener('availabilitychanged', _availabilityJsListener!);
      _availabilityListenerAttached = true;
    } catch (_) {}
  }

  @override
  Future<BleEnvironmentDiagnostics> diagnoseEnvironment() async {
    final browserName = _detectBrowserName();
    final isSecure = web.window.isSecureContext;
    final bt = _getNavigatorBluetooth();
    final hasBt = bt != null;

    if (!isSecure) {
      _adapterState = BluetoothAdapterState.unavailable;
      _diagnostics = BleEnvironmentDiagnostics(
        browserName: browserName,
        isWeb: true,
        isSecureContext: false,
        hasNavigatorBluetooth: hasBt,
        isBrowserSupported: false,
        bluetoothAvailable: false,
        permissionBlocked: false,
        permissionState: 'insecure-origin',
        statusSummary:
            'Insecure origin: Web Bluetooth requires HTTPS or http://127.0.0.1 / http://localhost.',
        fallbackInstructions:
            'Open http://127.0.0.1:8080/ (or HTTPS) in Microsoft Edge or Google Chrome, '
            'enable Demo Mode for software testing, or install the MicroGlu Android APK.',
      );
      _publishDiagnostics();
      return _diagnostics;
    }

    if (!hasBt) {
      _adapterState = BluetoothAdapterState.unavailable;
      _diagnostics = BleEnvironmentDiagnostics(
        browserName: browserName,
        isWeb: true,
        isSecureContext: true,
        hasNavigatorBluetooth: false,
        isBrowserSupported: false,
        bluetoothAvailable: false,
        permissionBlocked: false,
        permissionState: 'unsupported',
        statusSummary:
            '$browserName does not expose navigator.bluetooth (Web Bluetooth unsupported).',
        fallbackInstructions:
            'Use Microsoft Edge or Google Chrome on localhost/HTTPS with Bluetooth enabled, '
            'or use the MicroGlu Android APK.',
      );
      _publishDiagnostics();
      return _diagnostics;
    }

    _attachAvailabilityListener(bt);

    var permissionState = 'prompt';
    var permissionBlocked = false;
    try {
      final nav = web.window.navigator as JSObject;
      if (nav.has('permissions')) {
        final permsRaw = nav.getProperty('permissions'.toJS);
        if (permsRaw != null && !permsRaw.isUndefinedOrNull) {
          final perms = permsRaw as _WebPermissions;
          final statusObj = await perms
              .query(_BluetoothPermissionDescriptor(name: 'bluetooth'))
              .toDart;
          if (statusObj.has('state')) {
            final stateJs = statusObj.getProperty('state'.toJS);
            if (stateJs != null && stateJs.isA<JSString>()) {
              permissionState = (stateJs as JSString).toDart;
              if (permissionState == 'denied') {
                permissionBlocked = true;
              }
            }
          }
        }
      }
    } catch (_) {}

    bool? btAvailable;
    try {
      btAvailable = (await bt.getAvailability().toDart).toDart;
    } catch (e) {
      final errName = _extractDomErrorName(e);
      if (errName == 'SecurityError' || errName == 'NotAllowedError') {
        permissionBlocked = true;
        permissionState = 'blocked-by-policy';
      }
      btAvailable = false;
    }

    if (permissionBlocked) {
      _adapterState = BluetoothAdapterState.unauthorized;
      _diagnostics = BleEnvironmentDiagnostics(
        browserName: browserName,
        isWeb: true,
        isSecureContext: true,
        hasNavigatorBluetooth: true,
        isBrowserSupported: true,
        bluetoothAvailable: btAvailable,
        permissionBlocked: true,
        permissionState: permissionState,
        statusSummary:
            'Bluetooth permission is blocked in $browserName site permissions or Permissions-Policy.',
        fallbackInstructions:
            'Click the site lock/info icon in the $browserName address bar, allow Bluetooth devices, and reload.',
      );
      _publishDiagnostics();
      return _diagnostics;
    }

    if (btAvailable == false) {
      _adapterState = BluetoothAdapterState.off;
      _diagnostics = BleEnvironmentDiagnostics(
        browserName: browserName,
        isWeb: true,
        isSecureContext: true,
        hasNavigatorBluetooth: true,
        isBrowserSupported: true,
        bluetoothAvailable: false,
        permissionBlocked: false,
        permissionState: permissionState,
        statusSummary:
            'No enabled Bluetooth adapter reported by $browserName (adapter off or missing).',
        fallbackInstructions:
            'Turn on Bluetooth in Windows/macOS settings and click Refresh or Scan BLE Devices.',
      );
      _publishDiagnostics();
      return _diagnostics;
    }

    _adapterState = BluetoothAdapterState.on;
    _diagnostics = BleEnvironmentDiagnostics(
      browserName: browserName,
      isWeb: true,
      isSecureContext: true,
      hasNavigatorBluetooth: true,
      isBrowserSupported: true,
      bluetoothAvailable: true,
      permissionBlocked: false,
      permissionState: permissionState,
      statusSummary:
          'Web Bluetooth ready ($browserName, Secure Context, Bluetooth available).',
      fallbackInstructions: null,
    );
    _publishDiagnostics();
    return _diagnostics;
  }

  void _publishDiagnostics() {
    if (_disposed) return;
    _adapterStateController.add(_adapterState);
    _diagnosticsController.add(_diagnostics);
  }

  @override
  Future<bool> isSupported() async {
    final diag = await diagnoseEnvironment();
    return diag.isBrowserSupported && !diag.permissionBlocked;
  }

  @override
  Stream<List<BleDeviceModel>> scanResultsStream(RuntimeBleSettings settings) {
    _lastSettings = settings;
    return _scanResultsController.stream;
  }

  @override
  Future<void> turnOn() async {
    throw UnsupportedError(
      'Web browsers cannot programmatically turn on the host Bluetooth adapter.',
    );
  }

  @override
  Future<void> startScan({required Duration timeout}) async {
    await startWebScan(settings: _lastSettings);
  }

  @override
  Future<void> startScanWithSettings(RuntimeBleSettings settings) async {
    await startWebScan(settings: settings);
  }

  /// Synchronous-gesture-safe Web Bluetooth device picker trigger supporting
  /// both universal (`acceptAllDevices: true`) and MicroGlu-targeted scans.
  Future<void> startWebScan({required RuntimeBleSettings settings}) async {
    _lastSettings = settings;
    if (_disposed || _isRequestingDevice) {
      throw StateError(
        'A browser Bluetooth device selection dialog is already open.',
      );
    }

    final browserName = _detectBrowserName();
    if (!web.window.isSecureContext) {
      unawaited(diagnoseEnvironment());
      throw UnsupportedError(
        'Insecure context: Web Bluetooth requires HTTPS or http://127.0.0.1 / http://localhost.',
      );
    }

    final bt = _getNavigatorBluetooth();
    if (bt == null) {
      unawaited(diagnoseEnvironment());
      throw UnsupportedError(
        '$browserName does not expose navigator.bluetooth. Open http://127.0.0.1:8080/ in Microsoft Edge or Google Chrome, or use Demo Mode.',
      );
    }

    _attachAvailabilityListener(bt);

    final targetName = settings.targetDeviceName.trim();
    final canonicalServiceUuid =
        BleConfig.toCanonicalUuid128(settings.serviceUuid);

    final optionalUuidSet = <String>{
      if (BleConfig.isValidUuid(settings.serviceUuid)) canonicalServiceUuid,
      ...BleConfig.universalOptionalServices.map(BleConfig.toCanonicalUuid128),
    };
    final optionalServices =
        optionalUuidSet.map((u) => u.toJS).toList(growable: false).toJS;

    final _RequestDeviceOptions options;
    if (settings.filterTargetInScan) {
      final filters = <_BluetoothLEScanFilterInit>[];
      if (targetName.isNotEmpty) {
        filters.add(_BluetoothLEScanFilterInit(name: targetName));
      }
      if (BleConfig.isValidUuid(settings.serviceUuid)) {
        filters.add(
          _BluetoothLEScanFilterInit(
            services: <JSString>[canonicalServiceUuid.toJS].toJS,
          ),
        );
      }

      options = filters.isNotEmpty
          ? _RequestDeviceOptions(
              filters: filters.toJS,
              optionalServices: optionalServices,
            )
          : _RequestDeviceOptions(
              acceptAllDevices: true,
              optionalServices: optionalServices,
            );
      onDebugLog?.call(
        'Opening Web Bluetooth chooser filtered to "$targetName" or MicroGlu service $canonicalServiceUuid.',
      );
    } else {
      options = _RequestDeviceOptions(
        acceptAllDevices: true,
        optionalServices: optionalServices,
      );
      onDebugLog?.call(
        'Opening Universal Web Bluetooth chooser (acceptAllDevices: true, ${optionalUuidSet.length} optionalServices).',
      );
    }

    _isRequestingDevice = true;
    _isScanning = true;
    if (!_disposed) _isScanningController.add(true);

    try {
      final jsDevice = await bt.requestDevice(options).toDart;
      if (_disposed) return;

      _selectedDevices[jsDevice.id] = jsDevice;

      final existingById = _selectedDevices.entries.map((entry) {
        final d = entry.value;
        final dName = (d.name ?? '').trim();
        final advertised = settings.filterTargetInScan
            ? <String>[canonicalServiceUuid]
            : const <String>[];
        final classification = BleDeviceModel.classifyPeripheral(
          remoteId: d.id,
          name: dName,
          advertisedServiceUuids: advertised,
          settings: settings,
        );
        return BleDeviceModel(
          remoteId: d.id,
          name: dName,
          rssi: 0,
          rssiAvailable: false,
          autoSelectConnect: entry.key == jsDevice.id,
          isMicroGluTarget: classification.isMicroGluTarget,
          category: classification.category,
          identificationBasis: classification.basis,
          advertisedServiceUuids: advertised,
          lastSeen: DateTime.now(),
        );
      }).toList(growable: false);

      final picked =
          existingById.firstWhere((e) => e.remoteId == jsDevice.id);
      onDebugLog?.call(
        'Selected ${picked.category.shortLabel} peripheral "${picked.displayName}" (ID: ${picked.remoteId}).',
      );
      _scanResultsController.add(existingById);
      unawaited(diagnoseEnvironment());
    } catch (error) {
      final errName = _extractDomErrorName(error);
      final errMsg = _extractDomErrorMessage(error);
      unawaited(diagnoseEnvironment());

      if (errName == 'NotFoundError') {
        if (settings.filterTargetInScan) {
          throw BleUserCancelledException(
            'No "$targetName" or MicroGlu-service peripheral was selected. '
            'Disable target-only filtering to scan Android phones and all other BLE devices.',
          );
        }
        throw const BleUserCancelledException(
          'Bluetooth device chooser closed without selecting a peripheral.',
        );
      }

      if (errName == 'SecurityError' || errName == 'NotAllowedError') {
        throw StateError(
          'Browser blocked Web Bluetooth access ($errMsg). Click "Scan All BLE Devices" directly and verify site permissions.',
        );
      }

      if (errName == 'NotSupportedError') {
        throw UnsupportedError(
          'Web Bluetooth is unavailable on this browser/adapter ($errMsg).',
        );
      }

      throw StateError('Web Bluetooth scan failed ($errName): $errMsg');
    } finally {
      _isRequestingDevice = false;
      _isScanning = false;
      if (!_disposed) _isScanningController.add(false);
    }
  }

  @override
  Future<void> stopScan() async {
    _isScanning = false;
    if (!_disposed) {
      _isScanningController.add(false);
    }
  }

  @override
  Future<BleGattConnection> connectAndDiscover({
    required String remoteId,
    required String displayName,
    required RuntimeBleSettings settings,
    required Duration timeout,
    required VoidCallback onDiscovering,
  }) async {
    final jsDevice = _selectedDevices[remoteId];
    if (jsDevice == null) {
      throw StateError(
        'Device handle for $displayName ($remoteId) is no longer available in this browser tab. '
        'Click "Scan All BLE Devices" to re-select it.',
      );
    }

    final gatt = jsDevice.gatt;
    if (gatt == null) {
      throw StateError(
        'Selected peripheral $displayName does not expose a Web Bluetooth GATT server.',
      );
    }

    onDebugLog?.call('Connecting via device.gatt.connect() to $displayName...');
    await gatt.connect().toDart.timeout(timeout);

    if (!gatt.connected) {
      throw StateError('GATT connection failed to stay open for $displayName.');
    }

    try {
      onDiscovering();
      final canonicalMicroGluService =
          BleConfig.toCanonicalUuid128(settings.serviceUuid);
      final canonicalMicroGluChar =
          BleConfig.toCanonicalUuid128(settings.characteristicUuid);

      onDebugLog?.call('Discovering accessible primary GATT services...');
      final primaryServices = <_WebBluetoothRemoteGattService>[];
      final seenServiceUuids = <String>{};

      try {
        final listed =
            (await gatt.getPrimaryServices().toDart.timeout(timeout)).toDart;
        for (final s in listed) {
          final norm = BleConfig.toCanonicalUuid128(s.uuid);
          if (seenServiceUuids.add(norm)) {
            primaryServices.add(s);
          }
        }
      } catch (_) {
        // Ignore SecurityError when probing broad primary services and try target directly.
      }

      if (!seenServiceUuids.contains(canonicalMicroGluService)) {
        try {
          final microGluSvc = await gatt
              .getPrimaryService(canonicalMicroGluService)
              .toDart
              .timeout(timeout);
          seenServiceUuids.add(canonicalMicroGluService);
          primaryServices.insert(0, microGluSvc);
        } catch (_) {}
      }

      if (primaryServices.isEmpty) {
        throw StateError(
          'No accessible GATT services found on $displayName. Ensure the peripheral '
          'exposes MicroGlu Service ${settings.serviceUuid} or standard GATT services '
          'authorized during Scan.',
        );
      }

      final charByKey = <String, _WebBluetoothRemoteGattCharacteristic>{};
      final discoveredServices = <DiscoveredGattService>[];

      String? initialServiceUuid;
      String? initialCharUuid;
      var matchedConfiguredMicroGlu = false;

      String? fallbackNotifyService;
      String? fallbackNotifyChar;
      String? fallbackReadService;
      String? fallbackReadChar;

      for (final svc in primaryServices) {
        final sUuid = BleConfig.toCanonicalUuid128(svc.uuid);
        final isMicroGluSvc = sUuid == canonicalMicroGluService;
        final charEntries = <DiscoveredGattCharacteristic>[];

        try {
          final chars = (await svc.getCharacteristics().toDart).toDart;
          for (final ch in chars) {
            final cUuid = BleConfig.toCanonicalUuid128(ch.uuid);
            final props = ch.properties;
            charByKey['$sUuid/$cUuid'] = ch;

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

            if (isMicroGluSvc && cUuid == canonicalMicroGluChar) {
              initialServiceUuid = sUuid;
              initialCharUuid = cUuid;
              matchedConfiguredMicroGlu = true;
            } else if (isMicroGluSvc &&
                initialCharUuid == null &&
                (props.notify || props.indicate || props.read)) {
              initialServiceUuid = sUuid;
              initialCharUuid = cUuid;
              matchedConfiguredMicroGlu = true;
            } else if (fallbackNotifyChar == null &&
                (props.notify || props.indicate)) {
              fallbackNotifyService = sUuid;
              fallbackNotifyChar = cUuid;
            } else if (fallbackReadChar == null && props.read) {
              fallbackReadService = sUuid;
              fallbackReadChar = cUuid;
            }
          }
        } catch (_) {}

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
          'but none expose readable or notifiable characteristics accessible to Web Bluetooth.',
        );
      }

      if (!matchedConfiguredMicroGlu) {
        onDebugLog?.call(
          'Note: Configured MicroGlu UUID (${settings.serviceUuid}) not found on $displayName; '
          'inspecting $initialServiceUuid / $initialCharUuid instead.',
        );
      }

      final session = _WebBluetoothGattConnection(
        device: jsDevice,
        gatt: gatt,
        microGluServiceUuid: canonicalMicroGluService,
        discoveredServices: discoveredServices,
        charByKey: charByKey,
        initialServiceUuid: initialServiceUuid,
        initialCharacteristicUuid: initialCharUuid,
        onDebugLog: onDebugLog,
      );
      await session.initialize();
      return session;
    } catch (_) {
      try {
        gatt.disconnect();
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final bt = _getNavigatorBluetooth();
    if (bt != null &&
        _availabilityListenerAttached &&
        _availabilityJsListener != null) {
      try {
        bt.removeEventListener('availabilitychanged', _availabilityJsListener!);
      } catch (_) {}
      _availabilityListenerAttached = false;
    }
    await _adapterStateController.close();
    await _isScanningController.close();
    await _scanResultsController.close();
    await _diagnosticsController.close();
  }
}

class _WebBluetoothGattConnection implements BleGattConnection {
  _WebBluetoothGattConnection({
    required this.device,
    required this.gatt,
    required this.microGluServiceUuid,
    required this.discoveredServices,
    required this.charByKey,
    required String initialServiceUuid,
    required String initialCharacteristicUuid,
    this.onDebugLog,
  })  : _activeServiceUuid = initialServiceUuid,
        _activeCharUuid = initialCharacteristicUuid;

  final _WebBluetoothDevice device;
  final _WebBluetoothRemoteGattServer gatt;
  final String microGluServiceUuid;
  final List<DiscoveredGattService> discoveredServices;
  final Map<String, _WebBluetoothRemoteGattCharacteristic> charByKey;
  final void Function(String message)? onDebugLog;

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
  _WebBluetoothRemoteGattCharacteristic? _activeChar;
  JSFunction? _valueChangedJsListener;
  JSFunction? _batteryChangedJsListener;
  JSFunction? _disconnectedJsListener;
  _WebBluetoothRemoteGattCharacteristic? _batteryChar;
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

  List<int> _dataViewToBytes(JSDataView? view) {
    if (view == null || view.isUndefinedOrNull) return const <int>[];
    final byteData = view.toDart;
    if (byteData.lengthInBytes <= 0) return const <int>[];
    return Uint8List.fromList(
      byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      ),
    );
  }

  Future<void> initialize() async {
    _disconnectedJsListener = ((web.Event _) {
      if (_closed) return;
      onDebugLog?.call(
        'Browser emitted gattserverdisconnected for ${device.name ?? device.id}.',
      );
      _disconnectController.add(
        const BleDisconnectEvent(
          reason: 'GATT server disconnected (gattserverdisconnected)',
        ),
      );
    }).toJS;
    device.addEventListener('gattserverdisconnected', _disconnectedJsListener!);

    await selectCharacteristic(_activeServiceUuid, _activeCharUuid);
    await _trySubscribeHardwareBattery();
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

    await _unsubscribeActiveCharacteristic();

    _activeServiceUuid = sNorm;
    _activeCharUuid = cNorm;
    _activeChar = nextChar;

    final props = nextChar.properties;
    final canNotify = props.notify || props.indicate;
    var notificationsActive = false;
    var subscriptionStatus = 'Notifications Unavailable';

    if (canNotify) {
      _valueChangedJsListener = ((web.Event event) {
        if (_closed) return;
        final target =
            event.target as _WebBluetoothRemoteGattCharacteristic?;
        final bytes = _dataViewToBytes(target?.value ?? nextChar.value);
        if (bytes.isNotEmpty) {
          _bytesController.add(bytes);
        }
      }).toJS;
      nextChar.addEventListener(
        'characteristicvaluechanged',
        _valueChangedJsListener!,
      );
      await nextChar.startNotifications().toDart;
      notificationsActive = true;
      subscriptionStatus =
          props.notify ? 'Subscribed (NOTIFY)' : 'Subscribed (INDICATE)';
      onDebugLog?.call(
        'Subscribed ($subscriptionStatus) to $sNorm / $cNorm.',
      );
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
      notificationsEnabled: notificationsActive,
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

    if (props.read && !notificationsActive) {
      final initial = await readCharacteristicValue();
      if (initial != null && initial.isNotEmpty && !_closed) {
        _bytesController.add(initial);
      }
    }
  }

  Future<void> _unsubscribeActiveCharacteristic() async {
    final prev = _activeChar;
    final listener = _valueChangedJsListener;
    _valueChangedJsListener = null;
    if (prev != null && listener != null) {
      try {
        await prev.stopNotifications().toDart;
      } catch (_) {}
      try {
        prev.removeEventListener('characteristicvaluechanged', listener);
      } catch (_) {}
    }
  }

  Future<void> _trySubscribeHardwareBattery() async {
    try {
      final batterySvc =
          BleConfig.toCanonicalUuid128(BleConfig.batteryServiceUuid);
      final batteryCharUuid =
          BleConfig.toCanonicalUuid128(BleConfig.batteryLevelCharacteristicUuid);

      var batteryChar = charByKey['$batterySvc/$batteryCharUuid'];
      if (batteryChar == null) {
        final svc = await gatt.getPrimaryService(batterySvc).toDart;
        batteryChar = await svc.getCharacteristic(batteryCharUuid).toDart;
      }
      _batteryChar = batteryChar;

      if (batteryChar.properties.read) {
        final dv = await batteryChar.readValue().toDart;
        final initial = _dataViewToBytes(dv);
        if (initial.isNotEmpty && !_closed) {
          _batteryController.add(initial.first.clamp(0, 100));
        }
      }

      if (batteryChar.properties.notify) {
        _batteryChangedJsListener = ((web.Event event) {
          if (_closed) return;
          final target =
              event.target as _WebBluetoothRemoteGattCharacteristic?;
          final bytes = _dataViewToBytes(target?.value ?? batteryChar?.value);
          if (bytes.isNotEmpty) {
            _batteryController.add(bytes.first.clamp(0, 100));
          }
        }).toJS;
        batteryChar.addEventListener(
          'characteristicvaluechanged',
          _batteryChangedJsListener!,
        );
        await batteryChar.startNotifications().toDart;
      }
    } catch (_) {}
  }

  @override
  Future<List<int>?> readCharacteristicValue() async {
    return readSpecificCharacteristic(_activeServiceUuid, _activeCharUuid);
  }

  @override
  Future<List<int>?> readSpecificCharacteristic(
    String serviceUuid,
    String characteristicUuid,
  ) async {
    if (_closed) {
      throw StateError('Cannot read characteristic: BLE connection closed.');
    }
    final sNorm = BleConfig.toCanonicalUuid128(serviceUuid);
    final cNorm = BleConfig.toCanonicalUuid128(characteristicUuid);
    final target = charByKey['$sNorm/$cNorm'];
    if (target == null) {
      throw StateError('Characteristic $cNorm not found in service $sNorm.');
    }
    if (!target.properties.read) {
      throw UnsupportedError('Characteristic $cNorm does not support GATT READ.');
    }
    final dv = await target.readValue().toDart;
    return _dataViewToBytes(dv);
  }

  @override
  Future<void> writeCharacteristicValue(
    List<int> bytes, {
    bool withResponse = true,
  }) {
    return writeSpecificCharacteristic(
      _activeServiceUuid,
      _activeCharUuid,
      bytes,
      withResponse: withResponse,
    );
  }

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
        'Characteristic $cNorm does not expose WRITE or WRITE_NO_RESPONSE.',
      );
    }
    final payload = Uint8List.fromList(bytes).toJS;
    if (withResponse && props.write) {
      await target.writeValueWithResponse(payload).toDart;
    } else if (props.writeWithoutResponse) {
      await target.writeValueWithoutResponse(payload).toDart;
    } else {
      await target.writeValueWithResponse(payload).toDart;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;

    if (_disconnectedJsListener != null) {
      try {
        device.removeEventListener(
          'gattserverdisconnected',
          _disconnectedJsListener!,
        );
      } catch (_) {}
      _disconnectedJsListener = null;
    }

    await _unsubscribeActiveCharacteristic();

    if (_batteryChar != null && _batteryChangedJsListener != null) {
      try {
        await _batteryChar!.stopNotifications().toDart;
      } catch (_) {}
      try {
        _batteryChar!.removeEventListener(
          'characteristicvaluechanged',
          _batteryChangedJsListener!,
        );
      } catch (_) {}
      _batteryChangedJsListener = null;
    }

    try {
      if (gatt.connected) {
        gatt.disconnect();
      }
    } catch (_) {}

    await _bytesController.close();
    await _batteryController.close();
    await _disconnectController.close();
    await _capsController.close();
  }
}
