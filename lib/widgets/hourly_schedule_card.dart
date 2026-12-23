import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/app_config.dart';
import '../providers/ble_provider.dart';
import '../providers/sensor_provider.dart';
import 'app_surface_card.dart';

/// Displays the 1-hour automatic BLE hardware reading schedule, live countdown,
/// latest official BLE reading, disconnection warning ("DEVICE DISCONNECTED"),
/// and missed hourly interval summary.
class HourlyScheduleCard extends StatelessWidget {
  /// Creates an [HourlyScheduleCard].
  const HourlyScheduleCard({
    super.key,
    required this.ble,
    required this.sensor,
    this.onOpenDevicesTab,
    this.onOpenHistoryTab,
  });

  /// Active BLE connection state provider.
  final BleProvider ble;

  /// Active sensor data and hourly scheduler provider.
  final SensorProvider sensor;

  /// Optional callback to open the Device Connection screen.
  final VoidCallback? onOpenDevicesTab;

  /// Optional callback to open the Reading History screen (for missed logs).
  final VoidCallback? onOpenHistoryTab;

  @override
  Widget build(BuildContext context) {
    final connected = ble.isConnected;
    final acc = sensor.activeAccumulator;
    final lastOfficial = sensor.lastOfficialHardwareReading;
    final nextSaveAt = connected
        ? sensor.nextScheduledReadingAt
        : sensor.nextOldDataStorageSaveAt;
    final missedCount = sensor.missedIntervals.length;

    final statusColor = connected
        ? AppConfig.liveGreen
        : (sensor.isOldDataGenerating ? AppConfig.demoAmber : AppConfig.errorRed);
    final statusBg = connected
        ? AppConfig.liveGreenBg
        : (sensor.isOldDataGenerating ? AppConfig.demoAmberBg : AppConfig.errorRedBg);
    final borderColor =
        connected ? AppConfig.borderTint : statusColor.withAlpha(80);

    final intervalLabel = sensor.readingInterval.label;
    final intervalSeconds = sensor.readingInterval.seconds;
    final statusBadgeText = connected
        ? '3-MIN BLE • SAVE EVERY ${sensor.readingInterval.shortLabel.toUpperCase()}'
        : (sensor.isOldDataGenerating
            ? '3-MIN OLD DATA • SAVE ${sensor.readingInterval.shortLabel.toUpperCase()}'
            : 'DEVICE DISCONNECTED');

    return AppSurfaceCard(
      backgroundColor: connected ? null : AppConfig.errorRedBg.withAlpha(110),
      borderColor: borderColor,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, headerConstraints) {
              final titleRow = Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: statusBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      connected
                          ? Icons.schedule_rounded
                          : Icons.bluetooth_disabled_rounded,
                      size: 18,
                      color: statusColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Scheduled Storage Summary ($intervalLabel)',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppConfig.darkNavyText,
                          ),
                        ),
                        Text(
                          'Measures every 3 min (${sensor.sensorMeasurementInterval.inSeconds}s) • Saves 1 History summary every $intervalLabel ($intervalSeconds s)',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppConfig.mutedText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final badge = Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: statusColor.withAlpha(90)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      connected
                          ? Icons.check_circle_outline_rounded
                          : Icons.warning_amber_rounded,
                      size: 14,
                      color: statusColor,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        statusBadgeText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                          color: statusColor,
                        ),
                      ),
                    ),
                  ],
                ),
              );

              if (headerConstraints.maxWidth < 540) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleRow,
                    const SizedBox(height: 8),
                    badge,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: titleRow),
                  const SizedBox(width: 10),
                  badge,
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          if (!connected)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppConfig.errorRed.withAlpha(70)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline_rounded,
                    size: 17,
                    color: AppConfig.errorRed,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'DEVICE DISCONNECTED — Live BLE measurements are paused '
                      'and no simulated hardware readings are fabricated. Reconnect '
                      'your device to resume the 3-minute schedule. Manual entry '
                      'and 3-min OLD DATA remain available anytime.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppConfig.darkNavyText,
                        height: 1.35,
                      ),
                    ),
                  ),
                  if (onOpenDevicesTab != null) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: onOpenDevicesTab,
                      child: const Text('Connect'),
                    ),
                  ],
                ],
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final tileWidth = constraints.maxWidth >= 720
                  ? (constraints.maxWidth - 24) / 3
                  : constraints.maxWidth >= 460
                      ? (constraints.maxWidth - 12) / 2
                      : constraints.maxWidth;
              return Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: tileWidth,
                    child: _ScheduleMetricTile(
                      label: 'Next DB Summary Save',
                      value: connected
                          ? sensor.formattedCountdown
                          : (nextSaveAt != null
                              ? DateFormat('hh:mm:ss a').format(nextSaveAt)
                              : 'DEVICE DISCONNECTED'),
                      subtitle: nextSaveAt != null
                          ? 'Storage Due: ${DateFormat('hh:mm:ss a, dd MMM').format(nextSaveAt)}'
                          : 'Waiting for active 3-minute stream',
                      accent: connected
                          ? AppConfig.primaryTeal
                          : (sensor.isOldDataGenerating
                              ? AppConfig.demoAmber
                              : AppConfig.errorRed),
                    ),
                  ),
                  SizedBox(
                    width: tileWidth,
                    child: _ScheduleMetricTile(
                      label: 'In-Window Temp Buffer (${acc.sampleCount} pts)',
                      value: acc.averageValue != null
                          ? 'Avg ${acc.averageValue!.toStringAsFixed(1)} | Latest ${acc.latestValue?.toStringAsFixed(1) ?? '--'}'
                          : '0 valid samples buffered',
                      subtitle: acc.sampleCount > 0
                          ? 'High: ${acc.maxValue?.toStringAsFixed(1) ?? '--'} • Low: ${acc.minValue?.toStringAsFixed(1) ?? '--'}${acc.missedCount > 0 ? ' • ${acc.missedCount} missed' : ''}'
                          : '3-min samples held in memory until $intervalLabel save',
                      accent: AppConfig.secondaryBlue,
                    ),
                  ),
                  SizedBox(
                    width: tileWidth,
                    child: _ScheduleMetricTile(
                      label: 'Last Saved BLE Summary & Missed Log',
                      value: lastOfficial != null
                          ? '${lastOfficial.sensorValue.toStringAsFixed(1)} ${lastOfficial.unit}'
                          : (missedCount == 0
                              ? '0 missed slots'
                              : '$missedCount missed slot${missedCount == 1 ? '' : 's'}'),
                      subtitle: lastOfficial != null
                          ? '${lastOfficial.sampleCount ?? 1} pts • ${DateFormat('hh:mm a, dd MMM').format(lastOfficial.timestamp)}${missedCount > 0 ? ' ($missedCount missed)' : ''}'
                          : (missedCount > 0
                              ? 'Missed while disconnected (no fake fill)'
                              : 'Summary saved every $intervalLabel'),
                      accent: missedCount > 0
                          ? AppConfig.demoAmber
                          : AppConfig.mutedText,
                      onTap: missedCount > 0 ? onOpenHistoryTab : null,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ScheduleMetricTile extends StatelessWidget {
  const _ScheduleMetricTile({
    required this.label,
    required this.value,
    required this.subtitle,
    required this.accent,
    this.onTap,
  });

  final String label;
  final String value;
  final String subtitle;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final child = Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppConfig.subtleCardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppConfig.borderTint),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppConfig.mutedText,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: accent,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              color: AppConfig.mutedText,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return child;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: child,
    );
  }
}
