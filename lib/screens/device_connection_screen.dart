import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../models/ble_device_model.dart';
import '../models/ble_diagnostics.dart';
import '../providers/ble_provider.dart';
import '../providers/sensor_provider.dart';
import '../services/ble_service.dart';
import '../widgets/app_surface_card.dart';
import '../widgets/connection_status_card.dart';

/// Unified MicroGlu BLE Device Selection, Universal Discovery, GATT Services
/// Explorer, Android Phone Peripheral Test Mode, Diagnostics, and Logs screen
/// supporting both Android phones advertising as BLE peripherals and ESP32 units.
class DeviceConnectionScreen extends StatefulWidget {
  /// Creates a [DeviceConnectionScreen].
  const DeviceConnectionScreen({super.key});

  @override
  State<DeviceConnectionScreen> createState() => _DeviceConnectionScreenState();
}

class _DeviceConnectionScreenState extends State<DeviceConnectionScreen> {
  final TextEditingController _commandController = TextEditingController();

  @override
  void dispose() {
    _commandController.dispose();
    super.dispose();
  }

  Future<void> _sendWriteCommand(BleProvider ble) async {
    final text = _commandController.text.trim();
    if (text.isEmpty) return;
    final ok = await ble.writeCommand(text);
    if (!mounted) return;
    if (ok) {
      _commandController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sent command "$text" over GATT.')),
      );
    } else if (ble.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ble.errorMessage!)),
      );
    }
  }

  Future<void> _readCharacteristicNow(
    BleProvider ble, {
    String? serviceUuid,
    String? characteristicUuid,
  }) async {
    final bytes = await ble.readCharacteristic(
      serviceUuid: serviceUuid,
      characteristicUuid: characteristicUuid,
    );
    if (!mounted) return;
    if (bytes != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Read ${bytes.length} byte(s) from characteristic.'),
        ),
      );
    } else if (ble.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ble.errorMessage!)),
      );
    }
  }

  Future<void> _handleScanAll(BleProvider ble, SensorProvider sensor) async {
    if (ble.settings.filterTargetInScan) {
      sensor.updateBleSettings(
        ble.settings.copyWith(filterTargetInScan: false),
      );
    }
    await ble.startScan();
  }

  String _formatAdapterStatus(BleProvider ble) {
    final diag = ble.diagnostics;
    if (!diag.isBrowserSupported) {
      return diag.isSecureContext
          ? 'Unsupported Browser (${diag.browserName})'
          : 'Insecure Origin (HTTPS / localhost required)';
    }
    if (diag.permissionBlocked) {
      return 'Blocked by Browser Policy';
    }
    if (diag.bluetoothAvailable == false ||
        ble.adapterState == BluetoothAdapterState.off ||
        ble.adapterState == BluetoothAdapterState.unavailable) {
      return 'Disabled / Unavailable';
    }
    if (ble.adapterState == BluetoothAdapterState.on ||
        diag.bluetoothAvailable == true) {
      return kIsWeb ? 'Available (Web Bluetooth Ready)' : 'Powered On';
    }
    if (diag.isWeb && diag.hasNavigatorBluetooth && diag.isSecureContext) {
      return 'Ready (${diag.browserName})';
    }
    return diag.statusSummary;
  }

  @override
  Widget build(BuildContext context) {
    final ble = context.watch<BleProvider>();
    final sensor = context.watch<SensorProvider>();
    final diag = ble.diagnostics;
    final filteredDevices = ble.scanResults;
    final isBtDisabled =
        ble.lifecycleState == BleLifecycleState.bluetoothUnavailable ||
        diag.bluetoothAvailable == false ||
        (ble.adapterState != BluetoothAdapterState.on &&
            ble.adapterState != BluetoothAdapterState.unknown);
    final isUnsupported =
        !diag.isBrowserSupported ||
        ble.lifecycleState == BleLifecycleState.unsupported;
    final isConnectingOrDiscovering =
        ble.status == BleConnectionStatus.connecting ||
        ble.status == BleConnectionStatus.discovering ||
        ble.status == BleConnectionStatus.reconnecting;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (isUnsupported) ...[
          AppSurfaceCard(
            backgroundColor: AppConfig.errorRedBg,
            borderColor: AppConfig.errorRed.withValues(alpha: 0.35),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.web_asset_off_outlined,
                      color: AppConfig.errorRed,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        diag.statusSummary,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppConfig.errorRed,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: ble.refreshDiagnostics,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Recheck'),
                    ),
                  ],
                ),
                if (diag.fallbackInstructions != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    diag.fallbackInstructions!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppConfig.darkNavyText,
                      height: 1.4,
                    ),
                  ),
                ],
                if (!sensor.isOldDataGenerating) ...[
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: sensor.startOldData,
                    icon: const Icon(Icons.history_toggle_off, size: 18),
                    label: const Text('Start Old Data Playback'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
        ] else if (isBtDisabled) ...[
          AppSurfaceCard(
            backgroundColor: AppConfig.errorRedBg,
            borderColor: AppConfig.errorRed.withValues(alpha: 0.3),
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const Icon(
                  Icons.bluetooth_disabled,
                  color: AppConfig.errorRed,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    kIsWeb
                        ? diag.statusSummary
                        : 'Bluetooth is turned off. Enable Bluetooth on your device to scan Android Phone or ESP32 BLE peripherals.',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppConfig.errorRed,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (!kIsWeb)
                  FilledButton(
                    onPressed: ble.turnOnBluetooth,
                    child: const Text('Turn On'),
                  )
                else
                  OutlinedButton(
                    onPressed: ble.refreshDiagnostics,
                    child: const Text('Refresh'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        if ((!ble.permissionGranted || ble.locationServiceDisabled) && !kIsWeb) ...[
          AppSurfaceCard(
            backgroundColor: AppConfig.demoAmberBg,
            borderColor: AppConfig.demoAmber.withValues(alpha: 0.35),
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(
                  ble.locationServiceDisabled
                      ? Icons.location_off_outlined
                      : Icons.lock_outline,
                  color: AppConfig.demoAmber,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    ble.locationServiceDisabled
                        ? 'Location Services (GPS) are OFF. Android 11 and earlier require Location Services enabled so BluetoothLeScanner returns BLE peripherals.'
                        : (ble.permissionPermanentlyDenied
                            ? 'Nearby Devices permission was permanently denied. Open App Settings to allow BLE scanning.'
                            : 'Bluetooth permissions are required on Android.'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppConfig.demoAmber,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: ble.locationServiceDisabled
                      ? ble.openLocationSettings
                      : (ble.permissionPermanentlyDenied
                          ? ble.openAppSettings
                          : ble.requestPermissions),
                  child: Text(
                    ble.locationServiceDisabled
                        ? 'Enable Location'
                        : (ble.permissionPermanentlyDenied
                            ? 'Settings'
                            : 'Allow'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final isTwoCol = constraints.maxWidth >= 920;

            final discoveryColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSurfaceCard(
                  backgroundColor: AppConfig.primaryBackground,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.bluetooth_searching,
                            color: AppConfig.primaryTeal,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'MEDINEXUS Bluetooth Connection',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          _LifecycleStateChip(state: ble.lifecycleState),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        kIsWeb
                            ? 'Discover compatible ESP32 sensors or Android phones advertising as BLE peripherals via navigator.bluetooth.requestDevice(). Use "Scan All BLE Devices" (acceptAllDevices: true) for general discovery with MEDINEXUS & standard optionalServices.'
                            : 'Scan nearby Android phone BLE peripherals, ESP32 nodes, or other compatible GATT devices without locking discovery to a single name.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppConfig.mutedText,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton.icon(
                            onPressed: (ble.isScanning ||
                                    isConnectingOrDiscovering)
                                ? null
                                : () => _handleScanAll(ble, sensor),
                            icon: ble.isScanning
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.radar, size: 18),
                            label: Text(
                              ble.isScanning
                                  ? (kIsWeb
                                      ? 'Waiting for Browser Chooser...'
                                      : 'Scanning...')
                                  : 'Scan BLE Devices',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: (ble.isScanning ||
                                    isConnectingOrDiscovering)
                                ? null
                                : () async {
                                    await ble.refreshDiagnostics();
                                    await ble.refreshAndroidPeripheralStatus();
                                  },
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Refresh'),
                          ),
                          if (ble.isScanning && !kIsWeb)
                            OutlinedButton.icon(
                              onPressed: ble.stopScan,
                              icon: const Icon(Icons.stop, size: 18),
                              label: const Text('Stop Scan'),
                            ),
                        ],
                      ),
                      const Divider(height: 24),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Filter to MEDINEXUS Device Only',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          ble.settings.filterTargetInScan
                              ? 'Filtered ON: Prioritizes "${ble.settings.targetDeviceName}" or service ${ble.settings.serviceUuid}.'
                              : 'All nearby BLE peripherals (including unnamed devices) are shown.',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppConfig.mutedText,
                          ),
                        ),
                        value: ble.settings.filterTargetInScan,
                        onChanged: (value) {
                          sensor.updateBleSettings(
                            ble.settings.copyWith(filterTargetInScan: value),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (filteredDevices.isEmpty)
                  AppSurfaceCard(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Icon(
                          ble.filteredOutCount > 0
                              ? Icons.filter_alt_outlined
                              : Icons.bluetooth_searching,
                          size: 38,
                          color: ble.filteredOutCount > 0
                              ? AppConfig.demoAmber
                              : AppConfig.mutedText,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          ble.filteredOutCount > 0
                              ? 'Detected ${ble.rawDiscoveredCount} nearby BLE peripheral(s) — hidden by MEDINEXUS Target Filter'
                              : (ble.scanResults.isNotEmpty
                                  ? 'No devices in "${ble.selectedFilterTab.label}"'
                                  : (ble.hasCompletedScan
                                      ? 'Scan finished — no BLE peripherals detected nearby'
                                      : 'No BLE devices selected or discovered yet')),
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          ble.filteredOutCount > 0
                              ? 'Disable the MEDINEXUS Target filter to inspect all ${ble.rawDiscoveredCount} nearby BLE peripherals (including Android phones and unnamed devices).'
                              : (ble.scanResults.isNotEmpty
                                  ? 'Switch back to "All BLE Devices" or manually categorize a discovered peripheral using its category selector.'
                                  : (kIsWeb
                                      ? 'Click "Scan BLE Devices" in Microsoft Edge or Chrome to select your MEDINEXUS peripheral or compatible BLE device.'
                                      : 'Tap "Scan BLE Devices" to detect nearby MEDINEXUS hardware or compatible Bluetooth Low Energy devices.')),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppConfig.mutedText,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            if (ble.filteredOutCount > 0)
                              FilledButton.icon(
                                onPressed: () {
                                  sensor.updateBleSettings(
                                    ble.settings.copyWith(
                                      filterTargetInScan: false,
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.visibility_outlined,
                                  size: 16,
                                ),
                                label: const Text('Show All Nearby Devices'),
                              )
                            else if (ble.scanResults.isNotEmpty)
                              OutlinedButton.icon(
                                onPressed: () =>
                                    ble.setFilterTab(BleDiscoveryFilterTab.all),
                                icon: const Icon(Icons.list_alt, size: 16),
                                label: const Text('View All Devices'),
                              )
                            else if (ble.hasCompletedScan && !ble.isScanning)
                              OutlinedButton.icon(
                                onPressed: () => _handleScanAll(ble, sensor),
                                icon: const Icon(Icons.refresh, size: 16),
                                label: const Text('Retry Scan'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  )
                else
                  ...filteredDevices.map(
                    (device) => _BleDeviceTile(
                      device: device,
                      isConnectedDevice:
                          ble.isConnected &&
                          ble.activeDevice?.remoteId == device.remoteId,
                      isBusy: isConnectingOrDiscovering,
                      onCategoryChanged: (cat) =>
                          ble.setDeviceCategory(device.remoteId, cat),
                      onConnect: () async {
                        final ok = await ble.connectToDevice(device);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                ok
                                    ? 'Connected to ${device.category.shortLabel} (${device.displayName}). GATT services discovered.'
                                    : (ble.errorMessage ?? 'Connection failed.'),
                              ),
                            ),
                          );
                        }
                      },
                      onDisconnect: ble.disconnect,
                    ),
                  ),
                const SizedBox(height: 16),
                _CommunicationLogsCard(
                  logs: ble.logs,
                  packetCount: sensor.packetCount,
                  parseErrorCount: sensor.parseErrorCount,
                  storageErrorCount: sensor.storageErrorCount,
                  onClearLogs: ble.clearLogs,
                ),
              ],
            );

            final inspectorColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConnectionStatusCard(
                  bleStatus: ble.status,
                  lifecycleState: ble.lifecycleState,
                  adapterState: ble.adapterState,
                  isDemoMode: sensor.isDemoMode,
                  activeDevice: ble.activeDevice,
                  errorMessage: ble.errorMessage,
                  reconnectAttempt: ble.reconnectAttempts,
                  maxReconnectAttempts: ble.maxReconnectAttempts,
                  onReconnectTap:
                      ble.activeDevice != null ? ble.reconnect : null,
                  onDisconnectTap: ble.isConnected ? ble.disconnect : null,
                ),
                if (isConnectingOrDiscovering) ...[
                  const SizedBox(height: 12),
                  AppSurfaceCard(
                    backgroundColor: const Color(0xFFEFF6FF),
                    borderColor:
                        AppConfig.secondaryBlue.withValues(alpha: 0.35),
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: AppConfig.secondaryBlue,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            ble.status == BleConnectionStatus.discovering
                                ? 'Discovering GATT services & characteristics...'
                                : (ble.status ==
                                        BleConnectionStatus.reconnecting
                                    ? 'Reconnecting (Attempt ${ble.reconnectAttempts}/${ble.maxReconnectAttempts})...'
                                    : 'Connecting via device.gatt.connect()...'),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppConfig.secondaryBlue,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _ConnectedGattDetailsCard(
                  ble: ble,
                  sensor: sensor,
                  adapterLabel: _formatAdapterStatus(ble),
                  commandController: _commandController,
                  onReadTap: () => _readCharacteristicNow(ble),
                  onSendCommand: () => _sendWriteCommand(ble),
                ),
                if (ble.isConnected &&
                    ble.capabilities.discoveredServices.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _GattServicesExplorerCard(
                    capabilities: ble.capabilities,
                    onSelectCharacteristic: (svc, ch) =>
                        ble.selectGattCharacteristic(svc, ch),
                    onReadCharacteristic: (svc, ch) => _readCharacteristicNow(
                      ble,
                      serviceUuid: svc,
                      characteristicUuid: ch,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _BleDiagnosticsCard(
                  ble: ble,
                  adapterLabel: _formatAdapterStatus(ble),
                ),
              ],
            );

            if (isTwoCol) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 7, child: discoveryColumn),
                  const SizedBox(width: 18),
                  Expanded(flex: 5, child: inspectorColumn),
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                inspectorColumn,
                const SizedBox(height: 16),
                discoveryColumn,
              ],
            );
          },
        ),
      ],
    );
  }
}

class _GattServicesExplorerCard extends StatelessWidget {
  const _GattServicesExplorerCard({
    required this.capabilities,
    required this.onSelectCharacteristic,
    required this.onReadCharacteristic,
  });

  final BleCharacteristicCapabilities capabilities;
  final Future<bool> Function(String serviceUuid, String charUuid)
      onSelectCharacteristic;
  final Future<void> Function(String serviceUuid, String charUuid)
      onReadCharacteristic;

  @override
  Widget build(BuildContext context) {
    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.account_tree_outlined,
                size: 18,
                color: AppConfig.primaryTeal,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Available GATT Services (${capabilities.discoveredServices.length})',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 18),
          ...capabilities.discoveredServices.map((svc) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: svc.isMicroGluService
                      ? AppConfig.liveGreenBg
                      : AppConfig.primaryBackground,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: svc.isMicroGluService
                        ? AppConfig.primaryTeal.withValues(alpha: 0.4)
                        : AppConfig.borderTint,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      svc.label,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppConfig.darkNavyText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      svc.uuid,
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: AppConfig.mutedText,
                      ),
                    ),
                    if (svc.characteristics.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      ...svc.characteristics.map((ch) {
                        return Container(
                          margin: const EdgeInsets.only(top: 6),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: ch.isSelected
                                  ? AppConfig.primaryTeal
                                  : AppConfig.borderTint,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: SelectableText(
                                      ch.uuid,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (ch.isSelected)
                                    const Text(
                                      'ACTIVE',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: AppConfig.primaryTeal,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  ...ch.propertyBadges.map(
                                    (b) => _MiniMetricChip(label: b),
                                  ),
                                  if (ch.supportsRead)
                                    TextButton(
                                      onPressed: () => onReadCharacteristic(
                                        ch.serviceUuid,
                                        ch.uuid,
                                      ),
                                      child: const Text('Read'),
                                    ),
                                  if (ch.supportsAnyNotify && !ch.isSelected)
                                    TextButton(
                                      onPressed: () => onSelectCharacteristic(
                                        ch.serviceUuid,
                                        ch.uuid,
                                      ),
                                      child: const Text('Subscribe'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _LifecycleStateChip extends StatelessWidget {
  const _LifecycleStateChip({required this.state});

  final BleLifecycleState state;

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg) = switch (state) {
      BleLifecycleState.connected ||
      BleLifecycleState.receivingData => (
          AppConfig.liveGreenBg,
          AppConfig.primaryTeal,
        ),
      BleLifecycleState.scanning ||
      BleLifecycleState.deviceSelected ||
      BleLifecycleState.connecting ||
      BleLifecycleState.discoveringServices => (
          const Color(0xFFEFF6FF),
          AppConfig.secondaryBlue,
        ),
      BleLifecycleState.error ||
      BleLifecycleState.unsupported ||
      BleLifecycleState.bluetoothUnavailable => (
          AppConfig.errorRedBg,
          AppConfig.errorRed,
        ),
      BleLifecycleState.idle || BleLifecycleState.disconnected => (
          AppConfig.cardSurface,
          AppConfig.mutedText,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Text(
        state.code,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }
}

class _ConnectedGattDetailsCard extends StatelessWidget {
  const _ConnectedGattDetailsCard({
    required this.ble,
    required this.sensor,
    required this.adapterLabel,
    required this.commandController,
    required this.onReadTap,
    required this.onSendCommand,
  });

  final BleProvider ble;
  final SensorProvider sensor;
  final String adapterLabel;
  final TextEditingController commandController;
  final VoidCallback onReadTap;
  final VoidCallback onSendCommand;

  @override
  Widget build(BuildContext context) {
    final active = ble.activeDevice;
    final caps = ble.capabilities;
    final subStatus = ble.isConnected
        ? caps.subscriptionStatus
        : (ble.status == BleConnectionStatus.discovering
            ? 'Discovering...'
            : 'Not Subscribed');
    final subColor = (ble.isConnected && caps.notificationsEnabled)
        ? AppConfig.primaryTeal
        : (ble.isConnected ? AppConfig.demoAmber : AppConfig.mutedText);

    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.settings_input_antenna,
                size: 18,
                color: AppConfig.secondaryBlue,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Device & GATT Contract Inspector',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: (ble.isConnected && caps.notificationsEnabled)
                      ? AppConfig.liveGreenBg
                      : AppConfig.primaryBackground,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: subColor.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  subStatus,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: subColor,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 22),
          _InspectorRow(label: 'Bluetooth Adapter', value: adapterLabel),
          _InspectorRow(
            label: 'Selected Device',
            value: active?.displayName ?? 'None selected',
          ),
          if (active != null) ...[
            _InspectorRow(label: 'Peripheral ID', value: active.remoteId),
            _InspectorRow(
              label: 'Device Category',
              value: '${active.category.label} (${active.identificationBasis})',
            ),
          ],
          if (sensor.hardwareBatteryPercent != null)
            _InspectorRow(
              label: 'Hardware Battery',
              value: '${sensor.hardwareBatteryPercent}%',
            ),
          _InspectorRow(
            label: 'Target Name',
            value: ble.settings.targetDeviceName,
          ),
          _InspectorRow(
            label: 'Active Service',
            value: caps.activeServiceUuid ?? ble.settings.serviceUuid,
            monospace: true,
          ),
          _InspectorRow(
            label: 'Active Char',
            value:
                caps.activeCharacteristicUuid ?? ble.settings.characteristicUuid,
            monospace: true,
          ),
          _InspectorRow(
            label: 'Packets Validated',
            value:
                '${sensor.packetCount} (parse err: ${sensor.parseErrorCount}, storage err: ${sensor.storageErrorCount})',
          ),
          if (ble.isConnected && caps.characteristicDiscovered) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: caps.propertyLabels
                  .map(
                    (prop) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppConfig.primaryTeal.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppConfig.primaryTeal.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        prop,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppConfig.primaryTeal,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const Divider(height: 20),
            Row(
              children: [
                if (caps.supportsRead)
                  OutlinedButton.icon(
                    onPressed: onReadTap,
                    icon: const Icon(Icons.download_outlined, size: 16),
                    label: const Text('Read Value'),
                  ),
                if (caps.supportsRead) const SizedBox(width: 8),
                if (ble.isConnected)
                  OutlinedButton.icon(
                    onPressed: ble.disconnect,
                    icon: const Icon(Icons.link_off, size: 16),
                    label: const Text('Disconnect'),
                  ),
              ],
            ),
            if (caps.supportsAnyWrite) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: commandController,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'GATT Command (UTF-8)',
                        hintText: 'e.g. START or STATUS',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => onSendCommand(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: onSendCommand,
                    child: const Text('Send'),
                  ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 8),
              const Text(
                'Active characteristic is read/notify only (WRITE disabled by peripheral GATT profile).',
                style: TextStyle(fontSize: 11.5, color: AppConfig.mutedText),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _BleDiagnosticsCard extends StatelessWidget {
  const _BleDiagnosticsCard({
    required this.ble,
    required this.adapterLabel,
  });

  final BleProvider ble;
  final String adapterLabel;

  @override
  Widget build(BuildContext context) {
    final diag = ble.diagnostics;
    final caps = ble.capabilities;

    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.fact_check_outlined,
                size: 18,
                color: AppConfig.primaryTeal,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Bluetooth Environment Diagnostics',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: 'Refresh Browser / Adapter Diagnostics',
                onPressed: ble.refreshDiagnostics,
                icon: const Icon(Icons.refresh, size: 18),
              ),
            ],
          ),
          const Divider(height: 16),
          _InspectorRow(
            label: 'Browser / Runtime',
            value:
                '${diag.browserName} (${diag.isBrowserSupported ? 'Supported' : 'Unsupported'})',
          ),
          _InspectorRow(
            label: 'Secure Context',
            value: diag.isSecureContext
                ? 'Yes (HTTPS / localhost / 127.0.0.1)'
                : 'No (Insecure HTTP blocked)',
          ),
          _InspectorRow(
            label: 'Bluetooth API',
            value: diag.isWeb
                ? (diag.hasNavigatorBluetooth
                    ? 'navigator.bluetooth available'
                    : 'navigator.bluetooth missing')
                : 'Native Android BLE API',
          ),
          _InspectorRow(label: 'Bluetooth Adapter', value: adapterLabel),
          _InspectorRow(
            label: 'Location Services',
            value: diag.isWeb
                ? 'Not Required (Web Bluetooth)'
                : (diag.locationServiceRequired
                    ? (diag.locationServiceEnabled
                        ? 'Enabled (Required Android <= 11)'
                        : 'Disabled (Enable GPS for Android <= 11)')
                    : 'Not Required (Android 12+ neverForLocation)'),
          ),
          _InspectorRow(
            label: 'Selected Device',
            value: ble.activeDevice != null
                ? '${ble.activeDevice!.displayName} (${ble.activeDevice!.remoteId})'
                : 'None selected',
          ),
          _InspectorRow(
            label: 'GATT Link Status',
            value: '${ble.lifecycleState.code} (${ble.status.label})',
          ),
          _InspectorRow(label: 'Service Discovery', value: caps.serviceStatus),
          _InspectorRow(
            label: 'Characteristic',
            value: caps.characteristicStatus,
          ),
          _InspectorRow(
            label: 'Latest Error',
            value: ble.errorMessage ?? 'None',
          ),
        ],
      ),
    );
  }
}

class _CommunicationLogsCard extends StatelessWidget {
  const _CommunicationLogsCard({
    required this.logs,
    required this.packetCount,
    required this.parseErrorCount,
    required this.storageErrorCount,
    required this.onClearLogs,
  });

  final List<BleLogEntry> logs;
  final int packetCount;
  final int parseErrorCount;
  final int storageErrorCount;
  final VoidCallback onClearLogs;

  @override
  Widget build(BuildContext context) {
    final timeFmt = DateFormat('HH:mm:ss.SSS');

    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.terminal_outlined,
                size: 18,
                color: AppConfig.secondaryBlue,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Live BLE Communication Logs',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
              if (logs.isNotEmpty)
                TextButton(
                  onPressed: onClearLogs,
                  child: const Text('Clear'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _MiniMetricChip(label: 'Validated: $packetCount'),
              _MiniMetricChip(label: 'Parse Err: $parseErrorCount'),
              _MiniMetricChip(label: 'Storage Err: $storageErrorCount'),
            ],
          ),
          const Divider(height: 18),
          if (logs.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No BLE events logged yet. Click "Scan All BLE Devices" to inspect nearby Android phones and ESP32 units.',
                style: TextStyle(fontSize: 12, color: AppConfig.mutedText),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: logs.length,
                separatorBuilder: (_, __) => const Divider(height: 10),
                itemBuilder: (context, index) {
                  final entry = logs[index];
                  final Color tagColor = switch (entry.level) {
                    BleLogLevel.rx => AppConfig.primaryTeal,
                    BleLogLevel.tx => AppConfig.secondaryBlue,
                    BleLogLevel.warning => AppConfig.demoAmber,
                    BleLogLevel.error => AppConfig.errorRed,
                    BleLogLevel.info => AppConfig.mutedText,
                  };
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        timeFmt.format(entry.timestamp),
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          color: AppConfig.mutedText,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: tagColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          entry.level.tag,
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: tagColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          entry.message,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppConfig.darkNavyText,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _MiniMetricChip extends StatelessWidget {
  const _MiniMetricChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppConfig.primaryBackground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConfig.borderTint),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppConfig.darkNavyText,
        ),
      ),
    );
  }
}

class _InspectorRow extends StatelessWidget {
  const _InspectorRow({
    required this.label,
    required this.value,
    this.monospace = false,
  });

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 128,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: AppConfig.mutedText),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: monospace ? 11.5 : 12.5,
                fontWeight: FontWeight.w600,
                fontFamily: monospace ? 'monospace' : null,
                color: AppConfig.darkNavyText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BleDeviceTile extends StatelessWidget {
  const _BleDeviceTile({
    required this.device,
    required this.isConnectedDevice,
    required this.isBusy,
    required this.onCategoryChanged,
    required this.onConnect,
    required this.onDisconnect,
  });

  final BleDeviceModel device;
  final bool isConnectedDevice;
  final bool isBusy;
  final ValueChanged<BleDeviceCategory> onCategoryChanged;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final (Color catColor, IconData catIcon) = switch (device.category) {
      BleDeviceCategory.esp32 => (AppConfig.primaryTeal, Icons.memory),
      BleDeviceCategory.androidPhone => (
          AppConfig.secondaryBlue,
          Icons.smartphone,
        ),
      BleDeviceCategory.other => (AppConfig.mutedText, Icons.bluetooth),
    };

    return AppSurfaceCard(
      margin: const EdgeInsets.only(bottom: 10),
      backgroundColor: AppConfig.primaryBackground,
      borderColor: isConnectedDevice
          ? AppConfig.primaryTeal
          : (device.isMicroGluTarget ? catColor : AppConfig.borderTint),
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: catColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(catIcon, color: catColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      device.displayName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: catColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        device.category.shortLabel.toUpperCase(),
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: catColor,
                        ),
                      ),
                    ),
                    if (isConnectedDevice)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppConfig.liveGreenBg,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'CONNECTED',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: AppConfig.liveGreen,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  'ID: ${device.remoteId}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppConfig.mutedText,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  device.identificationBasis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppConfig.mutedText,
                  ),
                ),
                const SizedBox(height: 4),
                if (device.rssiAvailable)
                  Row(
                    children: [
                      _SignalBars(bars: device.signalBars),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${device.rssi} dBm (${device.signalQuality.label})',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppConfig.mutedText,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  )
                else
                  const Text(
                    'RSSI: N/A (Web Bluetooth API)',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppConfig.mutedText,
                    ),
                  ),
              ],
            ),
          ),
          PopupMenuButton<BleDeviceCategory>(
            tooltip: 'Set Device Category',
            icon: const Icon(Icons.tune, size: 18, color: AppConfig.mutedText),
            onSelected: onCategoryChanged,
            itemBuilder: (context) => BleDeviceCategory.values
                .map(
                  (c) => PopupMenuItem<BleDeviceCategory>(
                    value: c,
                    child: Text('Mark as ${c.label}'),
                  ),
                )
                .toList(),
          ),
          const SizedBox(width: 4),
          if (isConnectedDevice)
            OutlinedButton(
              onPressed: onDisconnect,
              child: const Text('Disconnect'),
            )
          else
            FilledButton(
              onPressed: isBusy ? null : onConnect,
              child: const Text('Connect'),
            ),
        ],
      ),
    );
  }
}

class _SignalBars extends StatelessWidget {
  const _SignalBars({required this.bars});

  final int bars;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: List.generate(4, (index) {
        final active = index < bars;
        return Container(
          width: 3.5,
          height: 5.0 + (index * 3.0),
          margin: const EdgeInsets.only(right: 2),
          decoration: BoxDecoration(
            color: active ? AppConfig.primaryTeal : AppConfig.borderTint,
            borderRadius: BorderRadius.circular(2),
          ),
        );
      }),
    );
  }
}
