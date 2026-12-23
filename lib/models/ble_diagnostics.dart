/// Explicit BLE finite-state machine lifecycle states covering browser/host
/// support, discovery, GATT negotiation, active telemetry, and errors.
enum BleLifecycleState {
  unsupported('UNSUPPORTED', 'Unsupported'),
  bluetoothUnavailable('BLUETOOTH_UNAVAILABLE', 'Bluetooth Unavailable'),
  idle('IDLE', 'Ready (Idle)'),
  scanning('SCANNING', 'Scanning'),
  deviceSelected('DEVICE_SELECTED', 'Device Selected'),
  connecting('CONNECTING', 'Connecting'),
  discoveringServices('DISCOVERING_SERVICES', 'Discovering Services'),
  connected('CONNECTED', 'Connected'),
  receivingData('RECEIVING_DATA', 'Receiving Data'),
  disconnected('DISCONNECTED', 'Disconnected'),
  error('ERROR', 'Error');

  const BleLifecycleState(this.code, this.label);

  /// Machine-readable canonical identifier (e.g., `DISCOVERING_SERVICES`).
  final String code;

  /// Human-readable label shown in UI badges.
  final String label;
}

/// Diagnostic snapshot of the browser/host Bluetooth Low Energy environment.
class BleEnvironmentDiagnostics {
  /// Creates a [BleEnvironmentDiagnostics] snapshot.
  const BleEnvironmentDiagnostics({
    required this.browserName,
    required this.isWeb,
    required this.isSecureContext,
    required this.hasNavigatorBluetooth,
    required this.isBrowserSupported,
    required this.bluetoothAvailable,
    required this.permissionBlocked,
    required this.permissionState,
    required this.statusSummary,
    this.locationServiceRequired = false,
    this.locationServiceEnabled = true,
    this.fallbackInstructions,
  });

  /// Safe initial/default diagnostic snapshot for non-Web or headless builds.
  const BleEnvironmentDiagnostics.initial({
    this.browserName = 'Native Runtime',
    this.isWeb = false,
    this.isSecureContext = true,
    this.hasNavigatorBluetooth = true,
    this.isBrowserSupported = true,
    this.bluetoothAvailable,
    this.permissionBlocked = false,
    this.permissionState = 'prompt',
    this.statusSummary = 'Initializing Bluetooth adapter diagnostics...',
    this.locationServiceRequired = false,
    this.locationServiceEnabled = true,
    this.fallbackInstructions,
  });

  /// Detected browser or runtime host name.
  final String browserName;

  /// Whether the app is running inside a web browser.
  final bool isWeb;

  /// Whether the current origin is a secure context (HTTPS or localhost/127.0.0.1).
  final bool isSecureContext;

  /// Whether `navigator.bluetooth` is exposed by the browser engine.
  final bool hasNavigatorBluetooth;

  /// Whether this browser & context support Web Bluetooth / native BLE.
  final bool isBrowserSupported;

  /// Result of `navigator.bluetooth.getAvailability()` (`null` if unknown).
  final bool? bluetoothAvailable;

  /// Whether browser Permissions-Policy or user settings block Bluetooth.
  final bool permissionBlocked;

  /// Browser/platform permission status (`granted`, `prompt`, `denied`, etc.).
  final String permissionState;

  /// Human-readable adapter readiness summary (never raw `UNKNOWN`).
  final String statusSummary;

  /// Whether Android Location Services (GPS) must be ON for BLE scans
  /// (`true` on Android 11 / API <= 30; `false` on Android 12+ with `neverForLocation`).
  final bool locationServiceRequired;

  /// Whether Location Services is currently enabled on the host when required.
  final bool locationServiceEnabled;

  /// Optional troubleshooting or fallback instructions when unavailable.
  final String? fallbackInstructions;
}

/// GATT service and characteristic capabilities verified upon connection.
class BleCharacteristicCapabilities {
  /// Creates a [BleCharacteristicCapabilities] record.
  const BleCharacteristicCapabilities({
    this.supportsBroadcast = false,
    this.supportsRead = false,
    this.supportsWriteWithoutResponse = false,
    this.supportsWrite = false,
    this.supportsNotify = false,
    this.supportsIndicate = false,
    this.notificationsEnabled = false,
    this.serviceDiscovered = false,
    this.characteristicDiscovered = false,
    this.discoveredServiceCount = 0,
    this.discoveredCharacteristicCount = 0,
    this.serviceStatus = 'Not discovered',
    this.characteristicStatus = 'Not discovered',
    this.subscriptionStatus = 'Not Subscribed',
    this.discoveredServices = const <DiscoveredGattService>[],
    this.activeServiceUuid,
    this.activeCharacteristicUuid,
    this.isMicroGluService = false,
  });

  /// Empty baseline before GATT discovery completes.
  const BleCharacteristicCapabilities.empty() : this();

  final bool supportsBroadcast;
  final bool supportsRead;
  final bool supportsWriteWithoutResponse;
  final bool supportsWrite;
  final bool supportsNotify;
  final bool supportsIndicate;
  final bool notificationsEnabled;
  final bool serviceDiscovered;
  final bool characteristicDiscovered;
  final int discoveredServiceCount;
  final int discoveredCharacteristicCount;
  final String serviceStatus;
  final String characteristicStatus;
  final String subscriptionStatus;

  /// Full list of discovered primary GATT services and their characteristics.
  final List<DiscoveredGattService> discoveredServices;

  /// UUID of the currently selected primary GATT service.
  final String? activeServiceUuid;

  /// UUID of the currently selected characteristic for telemetry/inspection.
  final String? activeCharacteristicUuid;

  /// Whether the active characteristic belongs to the configured MicroGlu service.
  final bool isMicroGluService;

  /// Whether any write mode (`write` or `writeWithoutResponse`) is supported.
  bool get supportsAnyWrite => supportsWrite || supportsWriteWithoutResponse;

  /// Compact summary list of GATT property flags (e.g. `['READ', 'NOTIFY']`).
  List<String> get propertyLabels {
    final labels = <String>[];
    if (supportsRead) labels.add('READ');
    if (supportsNotify) labels.add('NOTIFY');
    if (supportsIndicate) labels.add('INDICATE');
    if (supportsWrite) labels.add('WRITE');
    if (supportsWriteWithoutResponse) labels.add('WRITE_NO_RESPONSE');
    if (supportsBroadcast) labels.add('BROADCAST');
    return labels;
  }

  BleCharacteristicCapabilities copyWith({
    bool? supportsBroadcast,
    bool? supportsRead,
    bool? supportsWriteWithoutResponse,
    bool? supportsWrite,
    bool? supportsNotify,
    bool? supportsIndicate,
    bool? notificationsEnabled,
    bool? serviceDiscovered,
    bool? characteristicDiscovered,
    int? discoveredServiceCount,
    int? discoveredCharacteristicCount,
    String? serviceStatus,
    String? characteristicStatus,
    String? subscriptionStatus,
    List<DiscoveredGattService>? discoveredServices,
    String? activeServiceUuid,
    String? activeCharacteristicUuid,
    bool? isMicroGluService,
  }) {
    return BleCharacteristicCapabilities(
      supportsBroadcast: supportsBroadcast ?? this.supportsBroadcast,
      supportsRead: supportsRead ?? this.supportsRead,
      supportsWriteWithoutResponse:
          supportsWriteWithoutResponse ?? this.supportsWriteWithoutResponse,
      supportsWrite: supportsWrite ?? this.supportsWrite,
      supportsNotify: supportsNotify ?? this.supportsNotify,
      supportsIndicate: supportsIndicate ?? this.supportsIndicate,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      serviceDiscovered: serviceDiscovered ?? this.serviceDiscovered,
      characteristicDiscovered:
          characteristicDiscovered ?? this.characteristicDiscovered,
      discoveredServiceCount:
          discoveredServiceCount ?? this.discoveredServiceCount,
      discoveredCharacteristicCount:
          discoveredCharacteristicCount ?? this.discoveredCharacteristicCount,
      serviceStatus: serviceStatus ?? this.serviceStatus,
      characteristicStatus: characteristicStatus ?? this.characteristicStatus,
      subscriptionStatus: subscriptionStatus ?? this.subscriptionStatus,
      discoveredServices: discoveredServices ?? this.discoveredServices,
      activeServiceUuid: activeServiceUuid ?? this.activeServiceUuid,
      activeCharacteristicUuid:
          activeCharacteristicUuid ?? this.activeCharacteristicUuid,
      isMicroGluService: isMicroGluService ?? this.isMicroGluService,
    );
  }
}

/// Discovered GATT characteristic metadata within a connected peripheral.
class DiscoveredGattCharacteristic {
  /// Creates a [DiscoveredGattCharacteristic].
  const DiscoveredGattCharacteristic({
    required this.serviceUuid,
    required this.uuid,
    this.supportsRead = false,
    this.supportsWrite = false,
    this.supportsWriteWithoutResponse = false,
    this.supportsNotify = false,
    this.supportsIndicate = false,
    this.isSelected = false,
  });

  final String serviceUuid;
  final String uuid;
  final bool supportsRead;
  final bool supportsWrite;
  final bool supportsWriteWithoutResponse;
  final bool supportsNotify;
  final bool supportsIndicate;
  final bool isSelected;

  bool get supportsAnyWrite => supportsWrite || supportsWriteWithoutResponse;
  bool get supportsAnyNotify => supportsNotify || supportsIndicate;

  List<String> get propertyBadges => <String>[
        if (supportsRead) 'READ',
        if (supportsNotify) 'NOTIFY',
        if (supportsIndicate) 'INDICATE',
        if (supportsWrite) 'WRITE',
        if (supportsWriteWithoutResponse) 'WRITE_NR',
      ];
}

/// Discovered primary GATT service containing its characteristics.
class DiscoveredGattService {
  /// Creates a [DiscoveredGattService].
  const DiscoveredGattService({
    required this.uuid,
    required this.label,
    required this.isMicroGluService,
    required this.characteristics,
  });

  final String uuid;
  final String label;
  final bool isMicroGluService;
  final List<DiscoveredGattCharacteristic> characteristics;
}

/// Runtime snapshot of native Android BLE Peripheral + GATT Server test mode.
class AndroidPeripheralServerStatus {
  /// Creates an [AndroidPeripheralServerStatus].
  const AndroidPeripheralServerStatus({
    this.supported = false,
    this.isAdvertising = false,
    this.serverRunning = false,
    this.deviceName = 'MICROGLU_ANDROID',
    this.serviceUuid = '',
    this.characteristicUuid = '',
    this.subscribedCentralsCount = 0,
    this.packetsSent = 0,
    this.statusMessage = 'Native Android peripheral mode only runs in the Android APK.',
  });

  final bool supported;
  final bool isAdvertising;
  final bool serverRunning;
  final String deviceName;
  final String serviceUuid;
  final String characteristicUuid;
  final int subscribedCentralsCount;
  final int packetsSent;
  final String statusMessage;

  AndroidPeripheralServerStatus copyWith({
    bool? supported,
    bool? isAdvertising,
    bool? serverRunning,
    String? deviceName,
    String? serviceUuid,
    String? characteristicUuid,
    int? subscribedCentralsCount,
    int? packetsSent,
    String? statusMessage,
  }) {
    return AndroidPeripheralServerStatus(
      supported: supported ?? this.supported,
      isAdvertising: isAdvertising ?? this.isAdvertising,
      serverRunning: serverRunning ?? this.serverRunning,
      deviceName: deviceName ?? this.deviceName,
      serviceUuid: serviceUuid ?? this.serviceUuid,
      characteristicUuid: characteristicUuid ?? this.characteristicUuid,
      subscribedCentralsCount:
          subscribedCentralsCount ?? this.subscribedCentralsCount,
      packetsSent: packetsSent ?? this.packetsSent,
      statusMessage: statusMessage ?? this.statusMessage,
    );
  }
}

/// Severity category for timestamped BLE & GATT communication logs.
enum BleLogLevel {
  info('INFO'),
  rx('RX'),
  tx('TX'),
  warning('WARN'),
  error('ERR');

  const BleLogLevel(this.tag);

  /// Short log badge label.
  final String tag;
}

/// Timestamped BLE lifecycle or GATT communication log entry.
class BleLogEntry {
  /// Creates a [BleLogEntry].
  const BleLogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
  });

  final DateTime timestamp;
  final BleLogLevel level;
  final String message;
}
