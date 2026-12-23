/// High-level lifecycle states for native Android Bluetooth Classic (BR/EDR / SPP).
enum ClassicConnectionStatus {
  unsupportedWeb('UNSUPPORTED_WEB', 'Unsupported on Web'),
  permissionRequired('PERMISSION_REQUIRED', 'Permission Required'),
  adapterOff('BT_OFF', 'Bluetooth Disabled'),
  idle('IDLE', 'Ready'),
  discovering('DISCOVERING', 'Discovering Classic'),
  connecting('CONNECTING', 'Connecting (RFCOMM)'),
  connected('CONNECTED', 'Connected (SPP)'),
  disconnected('DISCONNECTED', 'Disconnected'),
  error('ERROR', 'Error');

  const ClassicConnectionStatus(this.code, this.label);

  final String code;
  final String label;
}

/// Represents a paired or discovered Bluetooth Classic / Dual-Mode device.
///
/// Kept strictly separated from [BleDeviceModel] so BR/EDR RFCOMM devices and
/// BLE GATT peripherals never mix protocols.
class ClassicBluetoothDeviceModel {
  /// Creates a [ClassicBluetoothDeviceModel].
  const ClassicBluetoothDeviceModel({
    required this.address,
    required this.name,
    required this.deviceTypeLabel,
    required this.deviceClassLabel,
    required this.isBonded,
    this.rssi,
    this.serviceUuids = const <String>[],
  });

  /// Classic Serial Port Profile (SPP) UUID (`0x1101`).
  static const String sppUuid = '00001101-0000-1000-8000-00805f9b34fb';

  /// Bluetooth MAC address (e.g. `AA:BB:CC:DD:EE:FF`).
  final String address;

  /// Friendly Classic device name (may be empty if unnamed).
  final String name;

  /// Profile classification (`Classic (BR/EDR)` or `Dual-Mode (Classic + BLE)`).
  final String deviceTypeLabel;

  /// Android Bluetooth Major Device Class description (`Phone`, `Computer`, `Audio / Video`, etc.).
  final String deviceClassLabel;

  /// Whether the device is already paired/bonded in Android Bluetooth settings.
  final bool isBonded;

  /// Discovery RSSI in dBm if reported by `ACTION_FOUND`.
  final int? rssi;

  /// Lowercase SDP service UUIDs reported by Android, if cached.
  final List<String> serviceUuids;

  /// User-facing name falling back cleanly for unnamed Bluetooth peripherals.
  String get displayName =>
      name.trim().isEmpty ? 'Unknown Classic Device' : name.trim();

  /// Whether SDP records explicitly include Serial Port Profile (`0x1101`).
  bool get hasExplicitSppUuid => serviceUuids.any(
        (u) => u.toLowerCase() == sppUuid || u.toLowerCase() == '1101',
      );

  /// Reconstructs a [ClassicBluetoothDeviceModel] from native platform maps.
  factory ClassicBluetoothDeviceModel.fromMap(Map<Object?, Object?> map) {
    final rawUuids = map['serviceUuids'];
    final uuids = <String>[];
    if (rawUuids is List) {
      for (final item in rawUuids) {
        if (item != null) uuids.add(item.toString().toLowerCase());
      }
    }
    return ClassicBluetoothDeviceModel(
      address: (map['address'] as String?) ?? '',
      name: (map['name'] as String?) ?? '',
      deviceTypeLabel:
          (map['deviceTypeLabel'] as String?) ?? 'Classic / Unclassified',
      deviceClassLabel:
          (map['deviceClassLabel'] as String?) ?? 'General Bluetooth Device',
      isBonded: (map['isBonded'] as bool?) ?? false,
      rssi: (map['rssi'] as num?)?.toInt(),
      serviceUuids: uuids,
    );
  }
}

/// Platform availability snapshot for native Bluetooth Classic.
class ClassicEnvironmentStatus {
  /// Creates a [ClassicEnvironmentStatus].
  const ClassicEnvironmentStatus({
    required this.supported,
    required this.enabled,
    required this.isDiscovering,
    this.connectedAddress,
    this.connectedName,
    this.reason,
  });

  final bool supported;
  final bool enabled;
  final bool isDiscovering;
  final String? connectedAddress;
  final String? connectedName;
  final String? reason;
}
