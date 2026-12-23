import '../config/ble_config.dart';

/// Qualitative BLE signal strength classification derived from RSSI (dBm).
enum SignalQuality {
  excellent('Excellent'),
  good('Good'),
  fair('Fair'),
  weak('Weak');

  const SignalQuality(this.label);

  /// Human-readable description of signal quality.
  final String label;
}

/// Hardware category classification for discovered BLE peripherals.
enum BleDeviceCategory {
  esp32('ESP32', 'ESP32'),
  androidPhone('Android Phone', 'Android Phone'),
  other('Other BLE Peripheral', 'Other BLE');

  const BleDeviceCategory(this.label, this.shortLabel);

  /// Full category label.
  final String label;

  /// Compact badge label.
  final String shortLabel;
}

/// Filter tabs for the unified BLE Device Selection Dashboard.
enum BleDiscoveryFilterTab {
  all('All BLE Devices'),
  androidPhone('Android Phone Devices'),
  esp32('ESP32 Devices'),
  other('Other BLE Devices');

  const BleDiscoveryFilterTab(this.label);

  /// Tab display label.
  final String label;
}

/// Immutable representation of a scanned or browser-selected BLE peripheral.
class BleDeviceModel {
  /// Creates a [BleDeviceModel].
  const BleDeviceModel({
    required this.remoteId,
    required this.name,
    required this.rssi,
    required this.isMicroGluTarget,
    required this.advertisedServiceUuids,
    required this.lastSeen,
    this.rssiAvailable = true,
    this.autoSelectConnect = false,
    this.category = BleDeviceCategory.other,
    this.identificationBasis = 'Discovered BLE peripheral',
    this.manufacturerIds = const <int>[],
  });

  /// Well-known Espressif MAC OUI prefixes (upper-case colon notation).
  static const List<String> _espressifOuiPrefixes = <String>[
    '24:0A:C4',
    '24:62:AB',
    '24:6F:28',
    '30:AE:A4',
    '3C:61:05',
    '3C:71:BF',
    '40:22:D8',
    '48:E7:29',
    '58:BF:25',
    '7C:9E:BD',
    '84:CC:A8',
    '8C:AA:B5',
    '94:B9:7E',
    'A4:CF:12',
    'B4:E6:2D',
    'C4:4F:33',
    'CC:50:E3',
    'D8:BF:C0',
    'DC:54:75',
    'E0:E2:E6',
    'EC:62:60',
    'F0:08:D1',
  ];

  /// Classifies a discovered peripheral conservatively without trusting an
  /// unverified name alone as authoritative ESP32 hardware proof.
  static ({
    BleDeviceCategory category,
    String basis,
    bool isMicroGluTarget,
  }) classifyPeripheral({
    required String remoteId,
    required String name,
    required List<String> advertisedServiceUuids,
    required RuntimeBleSettings settings,
    List<int> manufacturerIds = const <int>[],
    BleDeviceCategory? manualOverride,
  }) {
    final trimmedName = name.trim();
    final lowerName = trimmedName.toLowerCase();
    final targetNameLower = settings.targetDeviceName.trim().toLowerCase();
    final targetServiceLower =
        BleConfig.toCanonicalUuid128(settings.serviceUuid);
    final normalizedUuids = advertisedServiceUuids
        .map(BleConfig.toCanonicalUuid128)
        .toSet();

    final matchesService = normalizedUuids.contains(targetServiceLower);
    final matchesNameExact = targetNameLower.isNotEmpty &&
        lowerName == targetNameLower;
    final matchesTargetNameContains = targetNameLower.isNotEmpty &&
        lowerName.contains(targetNameLower);
    final isAndroidNamedTest = lowerName.contains('android') ||
        lowerName.contains('microglu_phone') ||
        lowerName.contains('pixel') ||
        lowerName.contains('galaxy') ||
        lowerName.contains('oneplus') ||
        lowerName.contains('redmi') ||
        lowerName.contains('xiaomi') ||
        lowerName.contains('realme') ||
        lowerName.contains('vivo') ||
        lowerName.contains('oppo') ||
        lowerName.contains('phone');
    final isEspNamed = lowerName.contains('esp32') || matchesTargetNameContains;

    final upperId = remoteId.trim().toUpperCase();
    final matchesEspressifOui =
        _espressifOuiPrefixes.any((oui) => upperId.startsWith(oui));
    final hasGoogleMsd = manufacturerIds.contains(0x00E0);
    final hasEspressifMsd = manufacturerIds.contains(0x02E5);

    if (manualOverride != null) {
      return (
        category: manualOverride,
        basis: 'Manual category selection (${manualOverride.shortLabel})',
        isMicroGluTarget: matchesService || matchesTargetNameContains,
      );
    }

    // Android phone identification (explicit phone cues + optional MicroGlu service).
    if (isAndroidNamedTest || hasGoogleMsd) {
      final signals = <String>[];
      if (matchesService) signals.add('MicroGlu Service UUID');
      if (isAndroidNamedTest) signals.add('Advertised phone name cue');
      if (hasGoogleMsd) signals.add('Google/Android MSD (0x00E0)');
      return (
        category: BleDeviceCategory.androidPhone,
        basis: signals.join(' + '),
        isMicroGluTarget: matchesService || isAndroidNamedTest,
      );
    }

    // Strong multi-signal ESP32 identification (Service UUID / OUI / MSD + Name).
    if ((matchesService && (isEspNamed || matchesEspressifOui || hasEspressifMsd)) ||
        (matchesEspressifOui && (isEspNamed || matchesService)) ||
        hasEspressifMsd) {
      final signals = <String>[];
      if (matchesService) signals.add('MicroGlu Service UUID');
      if (matchesNameExact || isEspNamed) signals.add('Device name');
      if (matchesEspressifOui) signals.add('Espressif OUI');
      if (hasEspressifMsd) signals.add('Espressif MSD');
      return (
        category: BleDeviceCategory.esp32,
        basis: signals.join(' + '),
        isMicroGluTarget: true,
      );
    }

    // Service UUID alone: compatible MicroGlu peripheral (could be ESP32 OR phone).
    if (matchesService) {
      return (
        category: BleDeviceCategory.esp32,
        basis: 'MicroGlu Service UUID (${settings.serviceUuid}) — verify device role manually',
        isMicroGluTarget: true,
      );
    }

    // Name only without service UUID or MAC OUI: do NOT assume true ESP32 blindly.
    if (isEspNamed) {
      return (
        category: BleDeviceCategory.esp32,
        basis: 'Name hint only ("$trimmedName") — unverified until GATT discovery',
        isMicroGluTarget: true,
      );
    }

    return (
      category: BleDeviceCategory.other,
      basis: trimmedName.isEmpty
          ? 'Unnamed BLE peripheral (inspect GATT manually)'
          : 'Generic BLE advertisement',
      isMicroGluTarget: false,
    );
  }

  /// Platform-specific device identifier (MAC on Android, Web BT ID on Web).
  final String remoteId;

  /// Advertised or platform-cached device name (may be empty).
  final String name;

  /// Received signal strength indicator in dBm (`0` if unavailable on Web).
  final int rssi;

  /// Whether this device matches the configured MicroGlu name or service UUID.
  final bool isMicroGluTarget;

  /// Lowercase UUID strings advertised in the BLE advertisement packet.
  final List<String> advertisedServiceUuids;

  /// Local timestamp of the most recent advertisement or selection event.
  final DateTime lastSeen;

  /// Whether [rssi] was supplied by the platform scanner (`false` on standard
  /// Web Bluetooth `requestDevice()`).
  final bool rssiAvailable;

  /// Whether selecting this device (e.g. from browser Web Bluetooth chooser)
  /// should immediately proceed to GATT connection.
  final bool autoSelectConnect;

  /// Identified or manually assigned hardware category.
  final BleDeviceCategory category;

  /// Explanation of which signals produced [category].
  final String identificationBasis;

  /// Bluetooth SIG manufacturer IDs advertised in manufacturer specific data.
  final List<int> manufacturerIds;

  /// User-facing name falling back to `'Unknown BLE Device'` when unnamed.
  String get displayName =>
      name.trim().isEmpty ? 'Unknown BLE Device' : name.trim();

  /// Derives signal quality category from [rssi].
  SignalQuality get signalQuality {
    if (rssi >= -60) return SignalQuality.excellent;
    if (rssi >= -75) return SignalQuality.good;
    if (rssi >= -88) return SignalQuality.fair;
    return SignalQuality.weak;
  }

  /// Number of signal bars (`1..4`) corresponding to [signalQuality].
  int get signalBars {
    return switch (signalQuality) {
      SignalQuality.excellent => 4,
      SignalQuality.good => 3,
      SignalQuality.fair => 2,
      SignalQuality.weak => 1,
    };
  }

  /// Returns a copy of this device model with updated classification or fields.
  BleDeviceModel copyWith({
    String? remoteId,
    String? name,
    int? rssi,
    bool? isMicroGluTarget,
    List<String>? advertisedServiceUuids,
    DateTime? lastSeen,
    bool? rssiAvailable,
    bool? autoSelectConnect,
    BleDeviceCategory? category,
    String? identificationBasis,
    List<int>? manufacturerIds,
  }) {
    return BleDeviceModel(
      remoteId: remoteId ?? this.remoteId,
      name: name ?? this.name,
      rssi: rssi ?? this.rssi,
      isMicroGluTarget: isMicroGluTarget ?? this.isMicroGluTarget,
      advertisedServiceUuids:
          advertisedServiceUuids ?? this.advertisedServiceUuids,
      lastSeen: lastSeen ?? this.lastSeen,
      rssiAvailable: rssiAvailable ?? this.rssiAvailable,
      autoSelectConnect: autoSelectConnect ?? this.autoSelectConnect,
      category: category ?? this.category,
      identificationBasis: identificationBasis ?? this.identificationBasis,
      manufacturerIds: manufacturerIds ?? this.manufacturerIds,
    );
  }
}
