import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../config/ble_config.dart';
import '../providers/ble_provider.dart';
import '../providers/sensor_provider.dart';
import '../services/database_service.dart';
import '../widgets/app_surface_card.dart';
import '../widgets/microglu_brand_logo.dart';

/// Application settings screen for configurable BLE GATT contract, Demo Mode,
/// stale-data timeout, light medical-tech theme style, profile management,
/// SQLite data management, About MicroGlu, and hardware troubleshooting info.
class SettingsScreen extends StatefulWidget {
  /// Creates a [SettingsScreen].
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _studyController;
  late final TextEditingController _deviceNameController;
  late final TextEditingController _serviceUuidController;
  late final TextEditingController _charUuidController;
  late final TextEditingController _lowerThresholdController;
  late final TextEditingController _upperThresholdController;
  bool _syncedControllers = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _studyController = TextEditingController();
    _deviceNameController = TextEditingController();
    _serviceUuidController = TextEditingController();
    _charUuidController = TextEditingController();
    _lowerThresholdController = TextEditingController();
    _upperThresholdController = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_syncedControllers) {
      final sensor = context.read<SensorProvider>();
      final ble = context.read<BleProvider>();
      _nameController.text = sensor.userName;
      _studyController.text = sensor.studyProfileId;
      _deviceNameController.text = ble.settings.targetDeviceName;
      _serviceUuidController.text = ble.settings.serviceUuid;
      _charUuidController.text = ble.settings.characteristicUuid;
      _lowerThresholdController.text =
          sensor.lowerThreshold.toStringAsFixed(1);
      _upperThresholdController.text =
          sensor.upperThreshold.toStringAsFixed(1);
      _syncedControllers = true;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _studyController.dispose();
    _deviceNameController.dispose();
    _serviceUuidController.dispose();
    _charUuidController.dispose();
    _lowerThresholdController.dispose();
    _upperThresholdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ble = context.watch<BleProvider>();
    final sensor = context.watch<SensorProvider>();
    final active = ble.activeDevice;
    final battery = sensor.hardwareBatteryPercent;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final isTwoCol = constraints.maxWidth >= 920;

            final leftColumn = Column(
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
                          Expanded(
                            child: Text(
                              'Configurable BLE GATT Contract',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppConfig.demoAmberBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppConfig.demoAmber.withValues(alpha: 0.3),
                              ),
                            ),
                            child: const Text(
                              'PROVISIONAL',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: AppConfig.demoAmber,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Placeholder UUIDs remain editable here until confirmed with the ESP32 firmware team.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppConfig.mutedText,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _deviceNameController,
                        decoration: const InputDecoration(
                          labelText: 'Expected BLE Device Name',
                          prefixIcon: Icon(Icons.memory_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _serviceUuidController,
                        decoration: const InputDecoration(
                          labelText: 'GATT Service UUID',
                          prefixIcon: Icon(Icons.hub_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _charUuidController,
                        decoration: const InputDecoration(
                          labelText: 'GATT Notify Characteristic UUID',
                          prefixIcon: Icon(Icons.notifications_active_outlined),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Auto-Reconnect on Unexpected Drop',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        value: ble.settings.autoReconnect,
                        onChanged: (value) {
                          sensor.updateBleSettings(
                            ble.settings.copyWith(autoReconnect: value),
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton(
                            onPressed: () => _saveBleConfig(context, ble, sensor),
                            child: const Text('Apply BLE Config'),
                          ),
                          OutlinedButton(
                            onPressed: () =>
                                _confirmResetBleConfig(context, ble, sensor),
                            child: const Text('Reset Defaults'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                AppSurfaceCard(
                  backgroundColor: AppConfig.primaryBackground,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Application Preferences',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 10),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Old Data Playback (OLD DATA)',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: const Text(
                          'Generates one live simulated reading every 3 minutes for Live Monitoring, and saves one OLD DATA summary per History Storage Interval.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppConfig.mutedText,
                          ),
                        ),
                        value: sensor.isOldDataGenerating,
                        onChanged: (enabled) => enabled
                            ? sensor.startOldData()
                            : sensor.pauseOldData(),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: sensor.isOldDataGenerating
                                ? null
                                : sensor.startOldData,
                            icon: const Icon(Icons.play_arrow, size: 17),
                            label: const Text('Start'),
                          ),
                          OutlinedButton.icon(
                            onPressed: sensor.isOldDataGenerating
                                ? sensor.pauseOldData
                                : null,
                            icon: const Icon(Icons.pause, size: 17),
                            label: const Text('Pause'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              await sensor.resetOldData();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Old Data reset cleanly.'),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.refresh, size: 17),
                            label: const Text('Reset'),
                          ),
                        ],
                      ),
                      const Divider(height: 20),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: AppConfig.liveGreenBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppConfig.primaryTeal.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.sensors,
                              size: 18,
                              color: AppConfig.primaryTeal,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Live Sensor Monitoring: Fixed 3 Minutes (180s)',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppConfig.darkNavyText,
                                    ),
                                  ),
                                  Text(
                                    'ESP32 and OLD DATA measure once every ${sensor.sensorMeasurementInterval.inSeconds}s, updating Live Monitoring, Graph, and High/Low Alerts immediately.',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppConfig.mutedText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'History Storage Interval',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          _IntervalSyncBadge(
                            status: sensor.intervalSyncStatus,
                            intervalLabel: sensor.readingInterval.shortLabel,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Selected: ${sensor.readingInterval.label} '
                        '(${sensor.readingInterval.seconds} s). Controls ONLY when '
                        'accumulated 3-minute readings (Latest, Avg, High, Low, Samples, Start & End times) '
                        'are permanently saved to History.',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppConfig.mutedText,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: SensorReadingInterval.values.map((interval) {
                          final selected = sensor.readingInterval == interval;
                          return ChoiceChip(
                            avatar: selected
                                ? const Icon(
                                    Icons.check_circle,
                                    size: 16,
                                    color: AppConfig.primaryTeal,
                                  )
                                : const Icon(
                                    Icons.schedule,
                                    size: 16,
                                    color: AppConfig.mutedText,
                                  ),
                            label: Text(
                              '${interval.shortLabel} (${interval.seconds}s)',
                              style: TextStyle(
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                            selected: selected,
                            selectedColor: AppConfig.liveGreenBg,
                            onSelected: (_) async {
                              await sensor.updateReadingInterval(interval);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      sensor.lastIntervalSyncMessage,
                                    ),
                                  ),
                                );
                              }
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppConfig.subtleCardBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppConfig.borderTint),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Applied Storage Interval: ${sensor.readingInterval.label} '
                                    '(${sensor.readingInterval.seconds} seconds)',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppConfig.darkNavyText,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    sensor.lastIntervalSyncMessage,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppConfig.mutedText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (ble.isConnected)
                              OutlinedButton(
                                onPressed: () async {
                                  await sensor.syncReadingIntervalWithEsp32();
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          sensor.lastIntervalSyncMessage,
                                        ),
                                      ),
                                    );
                                  }
                                },
                                child: const Text('Sync ESP32'),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 24),
                      const Text(
                        'Workspace Surface Theme',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: MicroGluThemeStyle.values.map((style) {
                          return ChoiceChip(
                            label: Text(style.label),
                            selected: sensor.themeStyle == style,
                            onSelected: (_) => sensor.updateThemeStyle(style),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                AppSurfaceCard(
                  backgroundColor: AppConfig.primaryBackground,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Reading Range & Alerts',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Checks every new reading (OLD DATA, MANUAL, and BLE HARDWARE) against Lower & Upper limits in ${sensor.activeDisplayUnit}. Initial 100 and 150 limits are example values only and are not medically validated glucose ranges.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppConfig.mutedText,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Enable Reading Range Alerts',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        value: sensor.thresholdAlertsEnabled,
                        onChanged: (enabled) => sensor.updateThresholds(
                          lower: sensor.lowerThreshold,
                          upper: sensor.upperThreshold,
                          alertsEnabled: enabled,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _lowerThresholdController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: InputDecoration(
                                labelText:
                                    'Lower Limit (${sensor.activeDisplayUnit})',
                                hintText: '100.0',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _upperThresholdController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: InputDecoration(
                                labelText:
                                    'Upper Limit (${sensor.activeDisplayUnit})',
                                hintText: '150.0',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton(
                            onPressed: () => _saveThresholds(context, sensor),
                            child: const Text('Save Limits'),
                          ),
                          OutlinedButton(
                            onPressed: () => _resetThresholds(context, sensor),
                            child: const Text('Reset (100 / 150)'),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () => sensor.triggerTestAlarm(high: true),
                            icon: const Icon(Icons.notifications_active, size: 17),
                            label: const Text('Test Alarm'),
                          ),
                          if (sensor.isAlarmPlaying)
                            OutlinedButton.icon(
                              onPressed: sensor.stopAlarm,
                              icon: const Icon(Icons.volume_off, size: 17),
                              label: const Text('Stop Alarm'),
                            ),
                          if (sensor.thresholdAlertLevel !=
                                  ThresholdAlertLevel.normal &&
                              !sensor.isAlertAcknowledged)
                            OutlinedButton.icon(
                              onPressed: sensor.acknowledgeAlert,
                              icon: const Icon(Icons.check, size: 17),
                              label: const Text('Acknowledge'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                AppSurfaceCard(
                  backgroundColor: AppConfig.primaryBackground,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'User Profile Settings',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          labelText: 'Display Name',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _studyController,
                        decoration: const InputDecoration(
                          labelText: 'Profile Label',
                          prefixIcon: Icon(Icons.badge_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () async {
                          await sensor.updateUserProfile(
                            userName: _nameController.text,
                            studyProfileId: _studyController.text,
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Profile settings saved.'),
                              ),
                            );
                          }
                        },
                        child: const Text('Save Profile'),
                      ),
                    ],
                  ),
                ),
              ],
            );

            final rightColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSurfaceCard(
                  backgroundColor: AppConfig.primaryBackground,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Connected Hardware & Bluetooth',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 10),
                      _KeyValueRow(
                        label: 'Bluetooth Adapter',
                        value: ble.adapterState == BluetoothAdapterState.on
                            ? 'Enabled'
                            : ble.adapterState.name.toUpperCase(),
                      ),
                      _KeyValueRow(
                        label: 'BLE Permissions',
                        value: ble.permissionGranted ? 'Granted' : 'Missing',
                      ),
                      _KeyValueRow(
                        label: 'Connection State',
                        value: ble.status.label,
                      ),
                      _KeyValueRow(
                        label: 'ESP32 Device',
                        value: active?.displayName ?? 'None connected',
                      ),
                      if (active != null)
                        _KeyValueRow(
                          label: 'Device Address',
                          value: active.remoteId,
                        ),
                      if (battery != null)
                        _KeyValueRow(
                          label: 'Battery (Hardware)',
                          value: '$battery%',
                        ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (!ble.isBluetoothOn)
                            FilledButton.tonalIcon(
                              onPressed: ble.turnOnBluetooth,
                              icon: const Icon(Icons.bluetooth),
                              label: const Text('Enable Bluetooth'),
                            ),
                          if (!ble.permissionGranted)
                            FilledButton.tonalIcon(
                              onPressed: ble.requestPermissions,
                              icon: const Icon(Icons.security),
                              label: const Text('Grant Permissions'),
                            ),
                          if (ble.isConnected)
                            OutlinedButton.icon(
                              onPressed: ble.disconnect,
                              icon: const Icon(Icons.link_off),
                              label: const Text('Disconnect Device'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                AppSurfaceCard(
                  backgroundColor: AppConfig.primaryBackground,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Data Management',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Total readings stored locally in SQLite: ${sensor.totalStoredCount}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppConfig.mutedText,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () async {
                              final removed =
                                  await sensor.clearLegacyRapidOldData();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      removed == 0
                                          ? 'No legacy 2-second OLD DATA samples found.'
                                          : 'Removed $removed legacy 2-second OLD DATA sample(s). MANUAL and BLE HARDWARE records preserved.',
                                    ),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.auto_fix_high_outlined),
                            label: const Text('Replace 2s Old Data'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _confirmClear(
                              context,
                              sensor,
                              ReadingSourceFilter.oldData,
                              'Delete all OLD DATA records from Old Data History?',
                            ),
                            icon: const Icon(Icons.cleaning_services_outlined),
                            label: const Text('Clear Old Data History'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              await sensor.clearAlertHistory();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Cleared Alert History.'),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.notifications_off_outlined),
                            label: const Text('Clear Alert History'),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppConfig.errorRed,
                            ),
                            onPressed: () => _confirmClear(
                              context,
                              sensor,
                              ReadingSourceFilter.all,
                              'Delete ALL stored readings (BLE hardware, manual, and old data) permanently?',
                            ),
                            icon: const Icon(Icons.delete_forever_outlined),
                            label: const Text('Clear All History'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const AppSurfaceCard(
                  backgroundColor: AppConfig.primaryBackground,
                  padding: EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          MicroGluBrandLogo(size: 38, borderRadius: 10),
                          SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'About MEDINEXUS',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  AppConfig.appIdentity,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppConfig.primaryTeal,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  AppConfig.projectAttribution,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppConfig.mutedText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Divider(height: 20),
                      _KeyValueRow(label: 'Version', value: AppConfig.appVersion),
                      _KeyValueRow(
                        label: 'Project Scope',
                        value: 'Complete Team Project',
                      ),
                      SizedBox(height: 10),
                      Text(
                        AppConfig.nonClinicalNotice,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppConfig.mutedText,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const AppSurfaceCard(
                  backgroundColor: AppConfig.primaryBackground,
                  padding: EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Bluetooth Setup & Troubleshooting',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 10),
                      _KeyValueRow(
                        label: 'Target Device Name',
                        value: BleConfig.expectedDeviceName,
                      ),
                      _KeyValueRow(
                        label: 'Communication',
                        value: 'Bluetooth Low Energy (GATT Notifications)',
                      ),
                      SizedBox(height: 8),
                      Text(
                        '• If no devices appear during scan, verify Location is enabled on Android 11 and below, and Nearby Devices permission is granted on Android 12+.\n'
                        '• Ensure the MEDINEXUS biosensor notifies UTF-8 JSON readings over the configured service and characteristic UUIDs.\n'
                        '• Old Data playback provides labelled OLD DATA sample records separately from MANUAL and BLE HARDWARE readings.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppConfig.mutedText,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );

            if (isTwoCol) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: leftColumn),
                  const SizedBox(width: 18),
                  Expanded(child: rightColumn),
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                leftColumn,
                const SizedBox(height: 16),
                rightColumn,
              ],
            );
          },
        ),
      ],
    );
  }

  Future<void> _saveBleConfig(
    BuildContext context,
    BleProvider ble,
    SensorProvider sensor,
  ) async {
    final serviceUuid = _serviceUuidController.text.trim();
    final charUuid = _charUuidController.text.trim();
    final deviceName = _deviceNameController.text.trim();

    if (deviceName.isEmpty ||
        !BleConfig.isValidUuid(serviceUuid) ||
        !BleConfig.isValidUuid(charUuid)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter a non-empty device name and valid 16/32/128-bit UUIDs.',
          ),
        ),
      );
      return;
    }

    await sensor.updateBleSettings(
      ble.settings.copyWith(
        targetDeviceName: deviceName,
        serviceUuid: serviceUuid,
        characteristicUuid: charUuid,
      ),
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('BLE configuration updated. Reconnect to apply.'),
        ),
      );
    }
  }

  Future<void> _confirmResetBleConfig(
    BuildContext context,
    BleProvider ble,
    SensorProvider sensor,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Reset BLE Configuration'),
        content: const Text(
          'Restore provisional default device name and GATT UUIDs?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    const defaults = RuntimeBleSettings();
    _deviceNameController.text = defaults.targetDeviceName;
    _serviceUuidController.text = defaults.serviceUuid;
    _charUuidController.text = defaults.characteristicUuid;
    await sensor.updateBleSettings(defaults);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('BLE configuration reset to defaults.')),
      );
    }
  }

  Future<void> _confirmClear(
    BuildContext context,
    SensorProvider sensor,
    ReadingSourceFilter filter,
    String prompt,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm Deletion'),
        content: Text(prompt),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      final count = await sensor.clearHistory(sourceFilter: filter);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Removed $count reading(s) from storage.')),
        );
      }
    }
  }

  Future<void> _saveThresholds(
    BuildContext context,
    SensorProvider sensor,
  ) async {
    final lower = double.tryParse(_lowerThresholdController.text.trim());
    final upper = double.tryParse(_upperThresholdController.text.trim());
    if (lower == null || upper == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter valid numbers for lower and upper thresholds.'),
        ),
      );
      return;
    }

    final error = await sensor.updateThresholds(
      lower: lower,
      upper: upper,
      alertsEnabled: sensor.thresholdAlertsEnabled,
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error ??
              'Reading Range & Alerts limits saved (${lower.toStringAsFixed(1)} – ${upper.toStringAsFixed(1)} ${sensor.activeDisplayUnit}).',
        ),
      ),
    );
  }

  Future<void> _resetThresholds(
    BuildContext context,
    SensorProvider sensor,
  ) async {
    _lowerThresholdController.text =
        AppConfig.defaultLowerThreshold.toStringAsFixed(1);
    _upperThresholdController.text =
        AppConfig.defaultUpperThreshold.toStringAsFixed(1);
    await sensor.updateThresholds(
      lower: AppConfig.defaultLowerThreshold,
      upper: AppConfig.defaultUpperThreshold,
      alertsEnabled: true,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Alert thresholds reset to defaults.')),
      );
    }
  }
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12.5, color: AppConfig.mutedText),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _IntervalSyncBadge extends StatelessWidget {
  const _IntervalSyncBadge({
    required this.status,
    required this.intervalLabel,
  });

  final IntervalSyncStatus status;
  final String intervalLabel;

  @override
  Widget build(BuildContext context) {
    final (String text, Color fg, Color bg) = switch (status) {
      IntervalSyncStatus.confirmed => (
          'Confirmed ($intervalLabel)',
          AppConfig.liveGreen,
          AppConfig.liveGreenBg,
        ),
      IntervalSyncStatus.syncing => (
          'Syncing...',
          AppConfig.secondaryBlue,
          AppConfig.subtleCardBg,
        ),
      IntervalSyncStatus.unsupportedOrFailed => (
          'Sync Issue',
          AppConfig.errorRed,
          AppConfig.errorRedBg,
        ),
      IntervalSyncStatus.notConnected => (
          'Local ($intervalLabel)',
          AppConfig.demoAmber,
          AppConfig.demoAmberBg,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
