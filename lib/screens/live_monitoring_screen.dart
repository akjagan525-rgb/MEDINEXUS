import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../providers/ble_provider.dart';
import '../providers/sensor_provider.dart';
import '../services/ble_service.dart';
import '../services/sensor_data_service.dart';
import '../widgets/app_surface_card.dart';
import '../widgets/hourly_schedule_card.dart';
import '../widgets/kpi_stat_card.dart';
import '../widgets/live_sensor_chart.dart';

/// Live telemetry screen showing large sensor output, unit, Start/Stop
/// monitoring controls, sampling interval, data freshness indicator, live
/// `fl_chart` waveform, and categorized parse/storage diagnostics.
class LiveMonitoringScreen extends StatelessWidget {
  /// Creates a [LiveMonitoringScreen].
  const LiveMonitoringScreen({
    super.key,
    required this.onOpenDevicesTab,
  });

  /// Navigates to the BLE Device Connection tab.
  final VoidCallback onOpenDevicesTab;

  @override
  Widget build(BuildContext context) {
    final ble = context.watch<BleProvider>();
    final sensor = context.watch<SensorProvider>();
    final latest = sensor.latestReading;
    final isSimulated = latest?.isOldData ?? sensor.isDemoMode;
    final sourceLabel =
        latest?.sourceTag ?? (sensor.isDemoMode ? 'OLD DATA' : 'BLE HARDWARE');
    final isActive = sensor.isMonitoringActive;
    final measuredInterval = sensor.measuredSamplingInterval;
    final measSec = sensor.sensorMeasurementInterval.inSeconds;

    final intervalLabel = measuredInterval != null
        ? '${(measuredInterval.inMilliseconds / 1000).toStringAsFixed(1)} s'
        : '3 min ($measSec s)';

    final rxTimeStr = sensor.lastPacketReceivedAt == null
        ? 'Awaiting packet'
        : DateFormat('HH:mm:ss').format(sensor.lastPacketReceivedAt!);

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _HeroTelemetryCard(
          sensor: sensor,
          ble: ble,
          sourceLabel: sourceLabel,
          isActive: isActive,
          onOpenDevicesTab: onOpenDevicesTab,
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final metrics = <Widget>[
              KpiStatCard(
                label: 'Measurement Interval',
                value: intervalLabel,
                subtitle: measuredInterval != null
                    ? 'Measured live cadence (Fixed 3 min target)'
                    : 'Fixed 3-min sensor cadence',
                icon: Icons.speed,
                accentColor: AppConfig.secondaryBlue,
              ),
              KpiStatCard(
                label: 'Last Packet Received',
                value: rxTimeStr,
                subtitle: sensor.secondsSinceLastPacket == null
                    ? 'No packets received yet'
                    : '${sensor.secondsSinceLastPacket}s ago',
                icon: Icons.access_time,
                accentColor: AppConfig.primaryTeal,
              ),
              KpiStatCard(
                label: 'Connection Status',
                value: ble.isConnected
                    ? (ble.activeDevice?.displayName ?? 'MICROGLU_ESP32')
                    : (ble.status == BleConnectionStatus.reconnecting
                        ? 'Reconnecting...'
                        : 'Disconnected'),
                    subtitle: ble.isConnected
                    ? 'Active BLE hardware link'
                    : (sensor.isDemoMode
                        ? 'No device connected (OLD DATA active)'
                        : (sensor.isMonitoringPaused
                            ? 'Monitoring paused by user'
                            : 'Tap to connect device')),
                icon: ble.isConnected
                    ? Icons.bluetooth_connected
                    : Icons.bluetooth_disabled,
                accentColor: ble.isConnected
                    ? AppConfig.primaryTeal
                    : AppConfig.mutedText,
                onTap: onOpenDevicesTab,
              ),
              KpiStatCard(
                label: 'Data Freshness',
                value: ble.isConnected
                    ? (sensor.isBleMeasurementOverdue
                        ? 'OVERDUE'
                        : 'ON SCHEDULE')
                    : (sensor.lastPacketReceivedAt == null
                        ? 'Waiting'
                        : (sensor.isDataStale ? 'STALE' : 'FRESH')),
                subtitle: ble.isConnected
                    ? '3-min live cadence (+${AppConfig.scheduledCommunicationGraceSeconds}s grace)'
                    : (sensor.isOldDataGenerating
                        ? '3-min OLD DATA cadence (+${AppConfig.scheduledCommunicationGraceSeconds}s grace)'
                        : 'Timeout: ${sensor.staleTimeoutSeconds}s'),
                icon: sensor.isDataStale
                    ? Icons.warning_amber_rounded
                    : Icons.verified_outlined,
                accentColor: sensor.isDataStale
                    ? AppConfig.errorRed
                    : AppConfig.primaryTeal,
              ),
            ];

            if (constraints.maxWidth >= 960) {
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < metrics.length; i++) ...[
                      Expanded(child: metrics[i]),
                      if (i < metrics.length - 1) const SizedBox(width: 12),
                    ],
                  ],
                ),
              );
            }
            if (constraints.maxWidth >= 560) {
              return Column(
                children: [
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: metrics[0]),
                        const SizedBox(width: 12),
                        Expanded(child: metrics[1]),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: metrics[2]),
                        const SizedBox(width: 12),
                        Expanded(child: metrics[3]),
                      ],
                    ),
                  ),
                ],
              );
            }
            return Column(
              children: [
                for (var i = 0; i < metrics.length; i++) ...[
                  metrics[i],
                  if (i < metrics.length - 1) const SizedBox(height: 12),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        HourlyScheduleCard(
          ble: ble,
          sensor: sensor,
          onOpenDevicesTab: onOpenDevicesTab,
        ),
        const SizedBox(height: 16),
        _DataFreshnessBanner(
          lastPacketReceivedAt: sensor.lastPacketReceivedAt,
          secondsSinceLastPacket: sensor.secondsSinceLastPacket,
          isDataStale: sensor.isDataStale,
          staleTimeoutSeconds: sensor.staleTimeoutSeconds,
          isMonitoringPaused: sensor.isMonitoringPaused,
          isBleConnected: ble.isConnected,
          isOldDataScheduled: !ble.isConnected && sensor.isOldDataGenerating,
          readingInterval: sensor.readingInterval,
          nextScheduledAt: ble.isConnected
              ? (sensor.nextBleMeasurementDueAt ?? sensor.nextScheduledReadingAt)
              : sensor.nextOldDataScheduledAt,
          deviceStatus: latest?.status,
        ),
        const SizedBox(height: 16),
        LiveSensorChart(
          readings: sensor.liveReadings,
          isSimulated: isSimulated,
          height: 270,
          title: 'Live 3-Minute Biosensor Waveform',
          subtitle:
              'Updates immediately on every 3-min reading (${sensor.liveReadings.length} of ${AppConfig.maxLiveChartPoints} in memory — independent of History storage)',
          badgeOverride: isSimulated
              ? 'LIVE OLD DATA (${sensor.liveReadings.length} pts)'
              : 'LIVE 3-MIN (${sensor.liveReadings.length} pts)',
        ),
        const SizedBox(height: 16),
        AppSurfaceCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.analytics_outlined,
                    size: 20,
                    color: AppConfig.secondaryBlue,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Stream & Framing Diagnostics',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  if (sensor.receptionErrors.isNotEmpty)
                    TextButton(
                      onPressed: sensor.clearReceptionErrors,
                      child: const Text('Clear'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  _DiagBadge(
                    label: 'Packets Validated',
                    value: '${sensor.packetCount}',
                  ),
                  _DiagBadge(
                    label: 'Parsing Errors',
                    value: '${sensor.parseErrorCount}',
                    isWarning: sensor.parseErrorCount > 0,
                  ),
                  _DiagBadge(
                    label: 'Storage Errors',
                    value: '${sensor.storageErrorCount}',
                    isWarning: sensor.storageErrorCount > 0,
                  ),
                  _DiagBadge(
                    label: 'Framing Buffer',
                    value: '${sensor.bufferedByteCount} B',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (sensor.receptionErrors.isEmpty)
                const Text(
                  'No JSON parsing, BLE framing, or SQLite storage errors recorded in this session.',
                  style: TextStyle(fontSize: 12.5, color: AppConfig.mutedText),
                )
              else
                ...sensor.receptionErrors.take(5).map((entry) {
                  final t = DateFormat('HH:mm:ss').format(entry.timestamp);
                  final prefix =
                      entry.category == SensorDiagnosticCategory.storage
                          ? 'DB'
                          : 'PARSE';
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppConfig.errorRedBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppConfig.errorRed.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      '[$t • $prefix] ${entry.message}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppConfig.errorRed,
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }
}

class _HeroTelemetryCard extends StatelessWidget {
  const _HeroTelemetryCard({
    required this.sensor,
    required this.ble,
    required this.sourceLabel,
    required this.isActive,
    required this.onOpenDevicesTab,
  });

  final SensorProvider sensor;
  final BleProvider ble;
  final String sourceLabel;
  final bool isActive;
  final VoidCallback onOpenDevicesTab;

  @override
  Widget build(BuildContext context) {
    final latest = sensor.latestReading;
    final hasReading = latest != null;
    final isOldData = sourceLabel == 'OLD DATA';
    final isManual = sourceLabel == 'MANUAL';
    final sourceFg = isOldData
        ? AppConfig.demoAmber
        : (isManual ? AppConfig.secondaryBlue : AppConfig.primaryTeal);
    final sourceBg = isOldData
        ? AppConfig.demoAmberBg
        : (isManual ? const Color(0xFFEFF6FF) : AppConfig.liveGreenBg);

    return AppSurfaceCard(
      backgroundColor: AppConfig.primaryBackground,
      padding: const EdgeInsets.all(22),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 680;
          final readoutColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: sourceBg,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: sourceFg.withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      sourceLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: sourceFg,
                      ),
                    ),
                  ),
                  Text(
                    latest?.signalClassification ??
                        'Raw Biosensor Signal (Uncalibrated)',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppConfig.mutedText,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (!hasReading && !ble.isConnected && !sensor.isDemoMode)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Disconnected — connect your Bluetooth device or start Old Data to view readings.',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppConfig.mutedText,
                    ),
                  ),
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      hasReading
                          ? latest.sensorValue.toStringAsFixed(2)
                          : '--',
                      style: const TextStyle(
                        fontSize: 44,
                        fontWeight: FontWeight.w800,
                        color: AppConfig.darkNavyText,
                        letterSpacing: -1.0,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        latest?.unit ?? AppConfig.defaultRawUnit,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppConfig.primaryTeal,
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (latest?.currentUa != null)
                    _SmallDetailPill(
                      icon: Icons.bolt,
                      label:
                          'Potentiostat: ${latest!.currentUa!.toStringAsFixed(3)} µA',
                    ),
                  if (latest != null)
                    _SmallDetailPill(
                      icon: Icons.sensors,
                      label: 'Status: ${latest.status}',
                    ),
                  if (latest != null)
                    _SmallDetailPill(
                      icon: Icons.schedule,
                      label:
                          'Sample: ${DateFormat('HH:mm:ss').format(latest.timestamp)}',
                    ),
                  _SmallDetailPill(
                    icon: sensor.thresholdAlertLevel == ThresholdAlertLevel.normal
                        ? Icons.verified_outlined
                        : Icons.warning_amber_rounded,
                    label: sensor.alertStatusHeadline,
                  ),
                ],
              ),
            ],
          );

          final controlColumn = Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: isNarrow ? WrapAlignment.start : WrapAlignment.end,
            children: [
              if (isActive)
                OutlinedButton.icon(
                  onPressed: sensor.stopMonitoring,
                  icon: const Icon(Icons.pause_circle_outline, size: 18),
                  label: const Text('Stop Monitoring'),
                )
              else
                FilledButton.icon(
                  onPressed: sensor.startMonitoring,
                  icon: const Icon(Icons.play_arrow_rounded, size: 20),
                  label: const Text('Start Monitoring'),
                ),
              OutlinedButton.icon(
                onPressed: onOpenDevicesTab,
                icon: const Icon(Icons.bluetooth_searching, size: 18),
                label: Text(ble.isConnected ? 'Manage Device' : 'Connect Device'),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                decoration: BoxDecoration(
                  color: AppConfig.subtleCardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppConfig.borderTint),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Old Data',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Switch.adaptive(
                      value: sensor.isDemoMode,
                      onChanged: (enabled) => sensor.setDemoMode(enabled),
                    ),
                  ],
                ),
              ),
              if (sensor.isAlarmPlaying ||
                  sensor.thresholdAlertLevel != ThresholdAlertLevel.normal) ...[
                if (sensor.isAlarmPlaying)
                  FilledButton.icon(
                    onPressed: sensor.stopAlarm,
                    icon: const Icon(Icons.volume_off, size: 17),
                    label: const Text('Stop Alarm'),
                  ),
                if (!sensor.isAlertAcknowledged)
                  OutlinedButton.icon(
                    onPressed: sensor.acknowledgeAlert,
                    icon: const Icon(Icons.check_circle_outline, size: 17),
                    label: const Text('Acknowledge'),
                  ),
              ],
            ],
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                readoutColumn,
                const SizedBox(height: 16),
                controlColumn,
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: readoutColumn),
              const SizedBox(width: 24),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: controlColumn,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SmallDetailPill extends StatelessWidget {
  const _SmallDetailPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppConfig.subtleCardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppConfig.borderTint),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppConfig.secondaryBlue),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppConfig.darkNavyText,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _DataFreshnessBanner extends StatelessWidget {
  const _DataFreshnessBanner({
    required this.lastPacketReceivedAt,
    required this.secondsSinceLastPacket,
    required this.isDataStale,
    required this.staleTimeoutSeconds,
    required this.isMonitoringPaused,
    required this.isBleConnected,
    required this.isOldDataScheduled,
    required this.readingInterval,
    this.nextScheduledAt,
    this.deviceStatus,
  });

  final DateTime? lastPacketReceivedAt;
  final int? secondsSinceLastPacket;
  final bool isDataStale;
  final int staleTimeoutSeconds;
  final bool isMonitoringPaused;
  final bool isBleConnected;
  final bool isOldDataScheduled;
  final SensorReadingInterval readingInterval;
  final DateTime? nextScheduledAt;
  final String? deviceStatus;

  @override
  Widget build(BuildContext context) {
    final hasPacket = lastPacketReceivedAt != null;
    final formattedRx = hasPacket
        ? DateFormat('HH:mm:ss').format(lastPacketReceivedAt!)
        : '--';
    final elapsed = secondsSinceLastPacket ?? 0;

    final Color bg;
    final Color fg;
    final IconData icon;
    final String headline;
    final String detail;

    if (isMonitoringPaused) {
      bg = AppConfig.demoAmberBg;
      fg = AppConfig.demoAmber;
      icon = Icons.pause_circle_outline;
      headline = 'Monitoring Paused';
      detail =
          'Live stream capture is paused. Tap Start Monitoring to resume updates.';
    } else if (isBleConnected && isDataStale) {
      final formattedDue = nextScheduledAt != null
          ? DateFormat('HH:mm:ss').format(nextScheduledAt!)
          : '--';
      bg = AppConfig.errorRedBg;
      fg = AppConfig.errorRed;
      icon = Icons.warning_amber_rounded;
      headline =
          'Stale Data Warning — Scheduled 3-minute measurement overdue';
      detail =
          'Expected 3-min reading at $formattedDue (+${AppConfig.scheduledCommunicationGraceSeconds}s grace) has not arrived yet.';
    } else if (isBleConnected) {
      final formattedNext = nextScheduledAt != null
          ? DateFormat('HH:mm:ss').format(nextScheduledAt!)
          : 'next 3-min slot';
      bg = AppConfig.liveGreenBg;
      fg = AppConfig.primaryTeal;
      icon = Icons.check_circle_outline;
      headline =
          'Live 3-Min BLE Active • History Storage: ${readingInterval.label}';
      detail = hasPacket
          ? 'Last live reading: $formattedRx • Next 3-min reading: $formattedNext • Saved summary every ${readingInterval.label}.'
          : 'Connected and awaiting first 3-minute ESP32 measurement (180s cadence).';
    } else if (isOldDataScheduled && !isDataStale) {
      final formattedNext = nextScheduledAt != null
          ? DateFormat('HH:mm:ss').format(nextScheduledAt!)
          : 'next 3-min slot';
      bg = AppConfig.demoAmberBg;
      fg = AppConfig.demoAmber;
      icon = Icons.schedule;
      headline =
          'Live 3-Min OLD DATA Active • History Storage: ${readingInterval.label}';
      detail = hasPacket
          ? 'Last simulated reading: $formattedRx • Next 3-min OLD DATA: $formattedNext • Summary saved every ${readingInterval.label}.'
          : 'Waiting for first 3-minute simulated OLD DATA reading.';
    } else if (!hasPacket) {
      bg = AppConfig.primaryBackground;
      fg = AppConfig.mutedText;
      icon = Icons.hourglass_empty;
      headline = 'Awaiting First Packet';
      detail =
          'No telemetry packets received yet in this session (Old Data stale threshold: ${staleTimeoutSeconds}s).';
    } else if (isDataStale) {
      bg = AppConfig.errorRedBg;
      fg = AppConfig.errorRed;
      icon = Icons.warning_amber_rounded;
      headline = 'Stale Data Warning (${elapsed}s since last packet)';
      detail =
          'Last packet arrived at $formattedRx (timeout: ${staleTimeoutSeconds}s). Displayed reading is old — do not treat it as live telemetry.';
    } else {
      bg = AppConfig.liveGreenBg;
      fg = AppConfig.primaryTeal;
      icon = Icons.check_circle_outline;
      headline = 'Telemetry Fresh (${elapsed}s ago)';
      detail =
          'Last packet received: $formattedRx • Status: ${deviceStatus ?? 'active'} • Interval: ${readingInterval.shortLabel}';
    }

    return AppSurfaceCard(
      backgroundColor: bg,
      borderColor: fg.withValues(alpha: 0.30),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDataStale ? fg : AppConfig.mutedText,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DiagBadge extends StatelessWidget {
  const _DiagBadge({
    required this.label,
    required this.value,
    this.isWarning = false,
  });

  final String label;
  final String value;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final color = isWarning ? AppConfig.errorRed : AppConfig.secondaryBlue;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: AppConfig.mutedText),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
