import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../config/app_config.dart';
import '../models/ble_device_model.dart';
import '../models/ble_diagnostics.dart';
import '../services/ble_service.dart';
import 'app_surface_card.dart';

/// Displays ESP32 BLE connection or Demo simulation status with quick actions.
class ConnectionStatusCard extends StatelessWidget {
  /// Creates a [ConnectionStatusCard].
  const ConnectionStatusCard({
    super.key,
    required this.bleStatus,
    required this.adapterState,
    required this.isDemoMode,
    this.lifecycleState,
    this.activeDevice,
    this.errorMessage,
    this.reconnectAttempt = 0,
    this.maxReconnectAttempts = 3,
    this.onManageDeviceTap,
    this.onReconnectTap,
    this.onDisconnectTap,
  });

  /// Current BLE connection lifecycle state.
  final BleConnectionStatus bleStatus;

  /// Optional granular BLE state (`UNSUPPORTED` .. `RECEIVING_DATA`).
  final BleLifecycleState? lifecycleState;

  /// Current Bluetooth adapter state.
  final BluetoothAdapterState adapterState;

  /// Whether simulated demo mode is active.
  final bool isDemoMode;

  /// Currently connected or last selected peripheral, if any.
  final BleDeviceModel? activeDevice;

  /// Most recent BLE error message, if any.
  final String? errorMessage;

  /// Current auto-reconnection attempt (`0` when not actively retrying).
  final int reconnectAttempt;

  /// Maximum auto-reconnection attempts configured.
  final int maxReconnectAttempts;

  /// Callback to open the BLE device scan/connection page.
  final VoidCallback? onManageDeviceTap;

  /// Callback to trigger reconnection to [activeDevice].
  final VoidCallback? onReconnectTap;

  /// Callback to disconnect from the active ESP32 peripheral.
  final VoidCallback? onDisconnectTap;

  @override
  Widget build(BuildContext context) {
    final statusStyle = _resolveStyle();

    return AppSurfaceCard(
      backgroundColor: statusStyle.backgroundColor,
      borderColor: statusStyle.borderColor,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: statusStyle.accentColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    statusStyle.icon,
                    color: statusStyle.accentColor,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        statusStyle.title,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppConfig.darkNavyText,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        statusStyle.subtitle,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: AppConfig.mutedText,
                            ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: statusStyle.accentColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    statusStyle.badgeText,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: statusStyle.accentColor,
                    ),
                  ),
                ),
              ],
            ),
            if (errorMessage != null && errorMessage!.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppConfig.errorRedBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppConfig.errorRed.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline,
                      size: 18,
                      color: AppConfig.errorRed,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        errorMessage!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppConfig.errorRed,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (onManageDeviceTap != null ||
                onReconnectTap != null ||
                onDisconnectTap != null) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onManageDeviceTap != null)
                    FilledButton.tonalIcon(
                      onPressed: onManageDeviceTap,
                      icon: const Icon(Icons.bluetooth_searching, size: 18),
                      label: Text(
                        bleStatus == BleConnectionStatus.connected
                            ? 'Manage Bluetooth'
                            : 'Connect Device',
                      ),
                    ),
                  if (bleStatus != BleConnectionStatus.connected &&
                      activeDevice != null &&
                      onReconnectTap != null)
                    OutlinedButton.icon(
                      onPressed: onReconnectTap,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Reconnect'),
                    ),
                  if (bleStatus == BleConnectionStatus.connected &&
                      onDisconnectTap != null)
                    OutlinedButton.icon(
                      onPressed: onDisconnectTap,
                      icon: const Icon(Icons.link_off, size: 18),
                      label: const Text('Disconnect'),
                    ),
                ],
              ),
            ],
          ],
        ),
    );
  }

  _StatusVisual _resolveStyle() {
    if (bleStatus == BleConnectionStatus.connected) {
      final isReceiving = lifecycleState == BleLifecycleState.receivingData;
      final isAndroidPhone =
          activeDevice?.category == BleDeviceCategory.androidPhone;
      final categoryPrefix = activeDevice != null
          ? '${activeDevice!.category.shortLabel} • '
          : '';
      return _StatusVisual(
        title: activeDevice?.displayName ?? 'MICROGLU_ESP32',
        subtitle:
            '${categoryPrefix}GATT Connected${activeDevice != null ? ' • ${activeDevice!.remoteId}' : ''}',
        badgeText: isReceiving ? 'RECEIVING DATA' : 'BLE HARDWARE',
        icon: isAndroidPhone ? Icons.smartphone : Icons.bluetooth_connected,
        accentColor: AppConfig.liveGreen,
        backgroundColor: AppConfig.liveGreenBg,
        borderColor: AppConfig.liveGreen.withValues(alpha: 0.28),
      );
    }

    if (bleStatus == BleConnectionStatus.connecting ||
        bleStatus == BleConnectionStatus.discovering ||
        bleStatus == BleConnectionStatus.reconnecting) {
      final isReconnecting = bleStatus == BleConnectionStatus.reconnecting;
      final retryLabel = isReconnecting && reconnectAttempt > 0
          ? 'Reconnecting (Attempt $reconnectAttempt/$maxReconnectAttempts)'
          : bleStatus.label;
      return _StatusVisual(
        title: retryLabel,
        subtitle: activeDevice != null
            ? (isReconnecting
                ? 'Attempting to restore BLE link with ${activeDevice!.displayName}'
                : 'Negotiating GATT with ${activeDevice!.displayName}')
            : 'Establishing BLE session...',
        badgeText: isReconnecting ? 'RETRYING' : 'CONNECTING',
        icon: Icons.sync,
        accentColor: AppConfig.primaryBlue,
        backgroundColor: const Color(0xFFEFF6FF),
        borderColor: AppConfig.primaryBlue.withValues(alpha: 0.28),
      );
    }

    if (lifecycleState == BleLifecycleState.unsupported) {
      return const _StatusVisual(
        title: 'Web Bluetooth Unsupported',
        subtitle: 'Open in Chrome/Edge on localhost/HTTPS or review Old Data',
        badgeText: 'UNSUPPORTED',
        icon: Icons.web_asset_off_outlined,
        accentColor: AppConfig.errorRed,
        backgroundColor: AppConfig.errorRedBg,
        borderColor: Color(0x40D92D20),
      );
    }

    if (isDemoMode) {
      return _StatusVisual(
        title: 'No Hardware Connected',
        subtitle: 'Showing OLD DATA sample records (not live hardware)',
        badgeText: 'OLD DATA',
        icon: Icons.history_toggle_off,
        accentColor: AppConfig.demoAmber,
        backgroundColor: AppConfig.demoAmberBg,
        borderColor: AppConfig.demoAmber.withValues(alpha: 0.28),
      );
    }

    if (lifecycleState == BleLifecycleState.bluetoothUnavailable ||
        (adapterState != BluetoothAdapterState.on &&
            adapterState != BluetoothAdapterState.unknown)) {
      return const _StatusVisual(
        title: 'Bluetooth Unavailable',
        subtitle: 'Enable Bluetooth & permissions to scan MEDINEXUS device',
        badgeText: 'BT UNAVAILABLE',
        icon: Icons.bluetooth_disabled,
        accentColor: AppConfig.errorRed,
        backgroundColor: AppConfig.errorRedBg,
        borderColor: Color(0x40D92D20),
      );
    }

    return const _StatusVisual(
      title: 'Device Disconnected',
      subtitle: 'Tap Connect Device to scan & pair your MEDINEXUS patch',
      badgeText: 'OFFLINE',
      icon: Icons.bluetooth,
      accentColor: AppConfig.mutedText,
      backgroundColor: AppConfig.cardSurface,
      borderColor: AppConfig.borderTint,
    );
  }
}

class _StatusVisual {
  const _StatusVisual({
    required this.title,
    required this.subtitle,
    required this.badgeText,
    required this.icon,
    required this.accentColor,
    required this.backgroundColor,
    required this.borderColor,
  });

  final String title;
  final String subtitle;
  final String badgeText;
  final IconData icon;
  final Color accentColor;
  final Color backgroundColor;
  final Color borderColor;
}
