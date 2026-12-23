/// Bluetooth Low Energy configuration and runtime-overridable GATT contract.
///
/// Confirm [defaultServiceUuid] and [defaultCharacteristicUuid] with the
/// ESP32 firmware team before hardware integration.
class BleConfig {
  BleConfig._();

  /// Expected BLE advertised local name of the MicroGlu ESP32 peripheral.
  static const String expectedDeviceName = 'MICROGLU_ESP32';

  /// Placeholder primary GATT service UUID for MicroGlu telemetry.
  ///
  /// Replace or override in Settings once finalized with the ESP32 firmware team.
  static const String defaultServiceUuid =
      '12345678-1234-1234-1234-123456789000';

  /// Placeholder GATT notify/write characteristic UUID carrying UTF-8 JSON readings
  /// and remote configuration commands (`set_interval`).
  static const String defaultCharacteristicUuid =
      '12345678-1234-1234-1234-123456789001';

  /// Formats the UTF-8 JSON command written to the ESP32 telemetry/control
  /// characteristic to update its sensor measurement interval.
  static String formatSetIntervalCommand(int intervalSeconds) =>
      '{"cmd":"set_interval","interval_seconds":$intervalSeconds}';

  /// Standard Bluetooth SIG Battery Service UUID (`0x180F`).
  ///
  /// Only read if the connected peripheral actually exposes this service.
  static const String batteryServiceUuid =
      '0000180f-0000-1000-8000-00805f9b34fb';

  /// Standard Bluetooth SIG Battery Level Characteristic UUID (`0x2A19`).
  static const String batteryLevelCharacteristicUuid =
      '00002a19-0000-1000-8000-00805f9b34fb';

  /// Standard and common third-party GATT service UUIDs included in Web
  /// Bluetooth `optionalServices` so universal `acceptAllDevices: true` scans
  /// can inspect ESP32, Android phone GATT servers, medical sensors, and general BLE peripherals.
  static const List<String> universalOptionalServices = <String>[
    defaultServiceUuid,
    batteryServiceUuid,
    '00001800-0000-1000-8000-00805f9b34fb', // Generic Access
    '00001801-0000-1000-8000-00805f9b34fb', // Generic Attribute
    '00001802-0000-1000-8000-00805f9b34fb', // Immediate Alert
    '00001803-0000-1000-8000-00805f9b34fb', // Link Loss
    '00001804-0000-1000-8000-00805f9b34fb', // Tx Power
    '00001805-0000-1000-8000-00805f9b34fb', // Current Time
    '00001808-0000-1000-8000-00805f9b34fb', // Glucose Profile
    '00001809-0000-1000-8000-00805f9b34fb', // Health Thermometer
    '0000180a-0000-1000-8000-00805f9b34fb', // Device Information
    '0000180d-0000-1000-8000-00805f9b34fb', // Heart Rate
    '00001810-0000-1000-8000-00805f9b34fb', // Blood Pressure
    '00001815-0000-1000-8000-00805f9b34fb', // Automation IO
    '0000181a-0000-1000-8000-00805f9b34fb', // Environmental Sensing
    '0000181b-0000-1000-8000-00805f9b34fb', // Body Composition
    '0000181d-0000-1000-8000-00805f9b34fb', // Weight Scale
    '0000181f-0000-1000-8000-00805f9b34fb', // Continuous Glucose Monitoring
    '00001822-0000-1000-8000-00805f9b34fb', // Pulse Oximeter
    '0000ffe0-0000-1000-8000-00805f9b34fb', // HM-10 / Serial BLE
    '6e400001-b5a3-f393-e0a9-e50e24dcca9e', // Nordic UART Service
  ];

  /// Maps well-known 128-bit GATT service UUIDs to readable labels.
  static String describeServiceUuid(String uuid) {
    final norm = toCanonicalUuid128(uuid);
    return switch (norm) {
      defaultServiceUuid => 'MicroGlu Biosensor Service',
      batteryServiceUuid => 'Battery Service (0x180F)',
      '00001800-0000-1000-8000-00805f9b34fb' => 'Generic Access (0x1800)',
      '00001801-0000-1000-8000-00805f9b34fb' => 'Generic Attribute (0x1801)',
      '00001802-0000-1000-8000-00805f9b34fb' => 'Immediate Alert (0x1802)',
      '00001803-0000-1000-8000-00805f9b34fb' => 'Link Loss (0x1803)',
      '00001804-0000-1000-8000-00805f9b34fb' => 'Tx Power (0x1804)',
      '00001805-0000-1000-8000-00805f9b34fb' => 'Current Time (0x1805)',
      '00001808-0000-1000-8000-00805f9b34fb' => 'Glucose Profile (0x1808)',
      '00001809-0000-1000-8000-00805f9b34fb' => 'Health Thermometer (0x1809)',
      '0000180a-0000-1000-8000-00805f9b34fb' => 'Device Information (0x180A)',
      '0000180d-0000-1000-8000-00805f9b34fb' => 'Heart Rate (0x180D)',
      '00001810-0000-1000-8000-00805f9b34fb' => 'Blood Pressure (0x1810)',
      '00001815-0000-1000-8000-00805f9b34fb' => 'Automation IO (0x1815)',
      '0000181a-0000-1000-8000-00805f9b34fb' => 'Environmental Sensing (0x181A)',
      '0000181b-0000-1000-8000-00805f9b34fb' => 'Body Composition (0x181B)',
      '0000181d-0000-1000-8000-00805f9b34fb' => 'Weight Scale (0x181D)',
      '0000181f-0000-1000-8000-00805f9b34fb' => 'CGM Profile (0x181F)',
      '00001822-0000-1000-8000-00805f9b34fb' => 'Pulse Oximeter (0x1822)',
      '0000ffe0-0000-1000-8000-00805f9b34fb' => 'Serial UART / HM-10 (0xFFE0)',
      '6e400001-b5a3-f393-e0a9-e50e24dcca9e' => 'Nordic UART Service (NUS)',
      _ => 'Custom GATT Service',
    };
  }

  /// Maximum duration of a single BLE discovery scan.
  static const Duration scanTimeout = Duration(seconds: 12);

  /// Maximum time to wait for a BLE GATT connection attempt.
  static const Duration connectionTimeout = Duration(seconds: 15);

  /// Delay before attempting automatic reconnection after unexpected drop.
  static const Duration reconnectDelay = Duration(seconds: 3);

  /// Maximum consecutive automatic reconnection attempts.
  static const int maxAutoReconnectAttempts = 3;

  /// Maximum size (in bytes) for the incoming notification framing buffer.
  static const int maxFramingBufferBytes = 4096;

  /// Validates whether [uuid] matches a standard 16-bit, 32-bit, or 128-bit UUID.
  static bool isValidUuid(String uuid) {
    final trimmed = uuid.trim();
    final fullUuid = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    );
    final shortUuid = RegExp(r'^[0-9a-fA-F]{4}([0-9a-fA-F]{4})?$');
    return fullUuid.hasMatch(trimmed) || shortUuid.hasMatch(trimmed);
  }

  /// Normalizes a 16-bit, 32-bit, or 128-bit UUID to lowercase canonical
  /// 128-bit format required by Web Bluetooth (`optionalServices` and GATT).
  static String toCanonicalUuid128(String uuid) {
    final trimmed = uuid.trim().toLowerCase();
    final shortHex = RegExp(r'^[0-9a-f]{4}([0-9a-f]{4})?$');
    if (shortHex.hasMatch(trimmed)) {
      final padded = trimmed.padLeft(8, '0');
      return '$padded-0000-1000-8000-00805f9b34fb';
    }
    return trimmed;
  }
}

/// User-configurable runtime BLE parameters persisted across app launches.
class RuntimeBleSettings {
  /// Creates a [RuntimeBleSettings] configuration instance.
  const RuntimeBleSettings({
    this.targetDeviceName = BleConfig.expectedDeviceName,
    this.serviceUuid = BleConfig.defaultServiceUuid,
    this.characteristicUuid = BleConfig.defaultCharacteristicUuid,
    this.autoReconnect = true,
    this.filterTargetInScan = false,
  });

  /// Expected advertised peripheral name highlighted in scan results.
  final String targetDeviceName;

  /// Target GATT service UUID used during service discovery.
  final String serviceUuid;

  /// Target GATT characteristic UUID subscribed for notifications.
  final String characteristicUuid;

  /// Whether unexpected disconnections trigger automatic reconnect retries.
  final bool autoReconnect;

  /// Whether the scan view filters strictly to MicroGlu candidates.
  final bool filterTargetInScan;

  /// Returns a copy of these settings with updated fields.
  RuntimeBleSettings copyWith({
    String? targetDeviceName,
    String? serviceUuid,
    String? characteristicUuid,
    bool? autoReconnect,
    bool? filterTargetInScan,
  }) {
    return RuntimeBleSettings(
      targetDeviceName: targetDeviceName ?? this.targetDeviceName,
      serviceUuid: serviceUuid ?? this.serviceUuid,
      characteristicUuid: characteristicUuid ?? this.characteristicUuid,
      autoReconnect: autoReconnect ?? this.autoReconnect,
      filterTargetInScan: filterTargetInScan ?? this.filterTargetInScan,
    );
  }
}
