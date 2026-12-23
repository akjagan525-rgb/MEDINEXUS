import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Native Android runtime metadata needed for accurate BLE scan permissions
/// and Location Service checks without false rejections.
class AndroidBleSystemInfo {
  /// Creates an [AndroidBleSystemInfo] record.
  const AndroidBleSystemInfo({
    required this.sdkInt,
    required this.locationEnabled,
    required this.hasBleFeature,
    this.bluetoothEnabled,
  });

  /// Safe fallback when running on non-Android hosts or headless unit tests.
  const AndroidBleSystemInfo.fallback()
      : sdkInt = 33,
        locationEnabled = true,
        hasBleFeature = true,
        bluetoothEnabled = null;

  /// Android API level (`Build.VERSION.SDK_INT`), e.g. `31` = Android 12.
  final int sdkInt;

  /// Whether system Location Services (GPS/network location) are enabled.
  final bool locationEnabled;

  /// Whether the device reports `PackageManager.FEATURE_BLUETOOTH_LE`.
  final bool hasBleFeature;

  /// Adapter enabled state when queryable without `SecurityException`.
  final bool? bluetoothEnabled;

  /// Android 11 (API 30) and earlier require both `ACCESS_FINE_LOCATION` and
  /// active system Location Services for BLE scan results to arrive.
  bool get requiresLocationServicesForScan => sdkInt <= 30;
}

/// Outcome of requesting Android BLE runtime permissions.
class BlePermissionResult {
  /// Creates a [BlePermissionResult].
  const BlePermissionResult({
    required this.granted,
    required this.permanentlyDenied,
    required this.message,
    this.locationServiceDisabled = false,
  });

  /// Whether all required BLE scan/connect permissions are granted.
  final bool granted;

  /// Whether the user permanently denied at least one required permission.
  final bool permanentlyDenied;

  /// User-facing status or remediation message.
  final String message;

  /// True on Android 11 (API <= 30) when runtime permission is granted but
  /// system Location Services (GPS) are turned off.
  final bool locationServiceDisabled;
}

/// Handles runtime Bluetooth & location checks across Android 6–15+ cleanly.
///
/// - **Android 12+ (API 31+):** Requests `BLUETOOTH_SCAN` and
///   `BLUETOOTH_CONNECT` (manifest sets `neverForLocation` so GPS need not be
///   enabled).
/// - **Android 11 & earlier (API <= 30):** Requests `ACCESS_FINE_LOCATION`
///   and verifies system Location Services are turned ON so `BluetoothLeScanner`
///   returns advertisements instead of silent empty results.
class BlePermissionHelper {
  BlePermissionHelper._();

  static const MethodChannel _androidInfoChannel =
      MethodChannel('com.microglu.microglu_app/android_ble_info');

  /// Fetches Android SDK level, Location Service state, and BLE hardware
  /// capability directly from Android system services.
  static Future<AndroidBleSystemInfo> getAndroidSystemInfo() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const AndroidBleSystemInfo.fallback();
    }
    try {
      final raw = await _androidInfoChannel.invokeMapMethod<String, Object?>(
        'getEnvironmentInfo',
      );
      if (raw == null) return const AndroidBleSystemInfo.fallback();
      return AndroidBleSystemInfo(
        sdkInt: (raw['sdkInt'] as int?) ?? 33,
        locationEnabled: (raw['locationEnabled'] as bool?) ?? true,
        hasBleFeature: (raw['hasBleFeature'] as bool?) ?? true,
        bluetoothEnabled: raw['bluetoothEnabled'] as bool?,
      );
    } on MissingPluginException {
      return const AndroidBleSystemInfo.fallback();
    } catch (_) {
      return const AndroidBleSystemInfo.fallback();
    }
  }

  /// Checks whether required BLE permissions are currently granted without
  /// prompting the user.
  static Future<bool> hasRequiredPermissions() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return true;

    final info = await getAndroidSystemInfo();
    if (info.sdkInt >= 31) {
      final scanGranted = await Permission.bluetoothScan.isGranted;
      final connectGranted = await Permission.bluetoothConnect.isGranted;
      return scanGranted && connectGranted;
    }

    // Android 11 and below: only runtime location permission applies;
    // legacy BLUETOOTH / BLUETOOTH_ADMIN are install-time manifest permissions.
    return Permission.locationWhenInUse.isGranted;
  }

  /// Requests Android BLE permissions tailored to the phone's Android API
  /// level (`>= 31` vs `<= 30`).
  static Future<BlePermissionResult> requestBlePermissions() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'BLE permissions not required on this platform.',
      );
    }

    final info = await getAndroidSystemInfo();

    if (info.sdkInt >= 31) {
      final statuses = await <Permission>[
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();

      final scanStatus = statuses[Permission.bluetoothScan];
      final connectStatus = statuses[Permission.bluetoothConnect];

      final modernGranted =
          (scanStatus?.isGranted ?? false) &&
          (connectStatus?.isGranted ?? false);

      if (modernGranted) {
        return const BlePermissionResult(
          granted: true,
          permanentlyDenied: false,
          message: 'Nearby Devices (BLUETOOTH_SCAN & BLUETOOTH_CONNECT) granted.',
        );
      }

      final permanentlyDenied =
          (scanStatus?.isPermanentlyDenied ?? false) ||
          (connectStatus?.isPermanentlyDenied ?? false);

      if (permanentlyDenied) {
        return const BlePermissionResult(
          granted: false,
          permanentlyDenied: true,
          message:
              'Nearby Devices permission is permanently denied. Open App Settings '
              'and allow Nearby Devices for MEDINEXUS to scan BLE devices.',
        );
      }

      return const BlePermissionResult(
        granted: false,
        permanentlyDenied: false,
        message:
            'Nearby Devices permission (Scan & Connect) is required on Android 12+ '
            'to discover and connect to MICROGLU_ESP32.',
      );
    }

    // Android 11 (API 30) and earlier path: do not fail on Android 12+
    // BLUETOOTH_SCAN / BLUETOOTH_CONNECT permissions which do not exist here.
    final locationStatus = await Permission.locationWhenInUse.request();
    if (locationStatus.isGranted) {
      if (!info.locationEnabled) {
        return const BlePermissionResult(
          granted: true,
          permanentlyDenied: false,
          locationServiceDisabled: true,
          message:
              'Location permission granted, but system Location Services (GPS) are OFF. '
              'Turn on Location Services so Android 11 and earlier can return BLE scan results.',
        );
      }
      return const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'Location permission granted for legacy Android BLE scanning.',
      );
    }

    if (locationStatus.isPermanentlyDenied) {
      return const BlePermissionResult(
        granted: false,
        permanentlyDenied: true,
        message:
            'Location permission is permanently denied. Android 11 and earlier require '
            'Location permission to detect nearby BLE devices.',
      );
    }

    return const BlePermissionResult(
      granted: false,
      permanentlyDenied: false,
      message:
          'Location permission is required on Android 11 and earlier for BLE device discovery.',
    );
  }

  /// Opens the Android system application settings screen.
  static Future<bool> openSettings() => openAppSettings();

  /// Opens Android Location Services settings (needed on Android <= 11 when off).
  static Future<bool> openLocationSettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      final res = await _androidInfoChannel.invokeMethod<bool>(
        'openLocationSettings',
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens Android Bluetooth settings screen.
  static Future<bool> openBluetoothSettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      final res = await _androidInfoChannel.invokeMethod<bool>(
        'openBluetoothSettings',
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Requests Android permissions required to advertise as a BLE peripheral and
  /// host a local GATT server (`BLUETOOTH_ADVERTISE` & `BLUETOOTH_CONNECT` on
  /// Android 12+ / API 31+).
  static Future<BlePermissionResult> requestPeripheralPermissions() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const BlePermissionResult(
        granted: false,
        permanentlyDenied: false,
        message: 'Native BLE peripheral mode is only supported on Android devices.',
      );
    }

    final info = await getAndroidSystemInfo();
    if (info.sdkInt < 31) {
      return const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'Legacy Android peripheral permissions granted via manifest.',
      );
    }

    final statuses = await <Permission>[
      Permission.bluetoothAdvertise,
      Permission.bluetoothConnect,
    ].request();

    final advGranted = statuses[Permission.bluetoothAdvertise]?.isGranted ?? false;
    final connGranted = statuses[Permission.bluetoothConnect]?.isGranted ?? false;
    if (advGranted && connGranted) {
      return const BlePermissionResult(
        granted: true,
        permanentlyDenied: false,
        message: 'BLE advertise & connect permissions granted.',
      );
    }

    final permDenied =
        (statuses[Permission.bluetoothAdvertise]?.isPermanentlyDenied ?? false) ||
        (statuses[Permission.bluetoothConnect]?.isPermanentlyDenied ?? false);

    return BlePermissionResult(
      granted: false,
      permanentlyDenied: permDenied,
      message: permDenied
          ? 'Nearby Devices advertise permission was permanently denied. Enable it in App Settings.'
          : 'Nearby Devices advertise permission is required to run Android BLE Peripheral mode.',
    );
  }
}
