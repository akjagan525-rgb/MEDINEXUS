import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/app_config.dart';
import '../models/sensor_reading.dart';
import 'app_surface_card.dart';

/// Displays the current MicroGlu biosensor reading with explicit calibration
/// classification and real-vs-simulated data source identification.
class SensorValueCard extends StatelessWidget {
  /// Creates a [SensorValueCard].
  const SensorValueCard({
    super.key,
    required this.reading,
    required this.isDemoMode,
    this.lastPacketReceivedAt,
    this.secondsSinceLastPacket,
    this.isDataStale = false,
    this.staleTimeoutSeconds = AppConfig.defaultStaleDataTimeoutSeconds,
  });

  /// Latest sensor reading, or `null` before data is received.
  final SensorReading? reading;

  /// Whether demo simulation mode is currently active.
  final bool isDemoMode;

  /// Exact timestamp when the latest packet arrived on this device.
  final DateTime? lastPacketReceivedAt;

  /// Elapsed whole seconds since the last packet arrived.
  final int? secondsSinceLastPacket;

  /// Whether elapsed packet silence has exceeded [staleTimeoutSeconds].
  final bool isDataStale;

  /// Configured stale timeout threshold in seconds.
  final int staleTimeoutSeconds;

  @override
  Widget build(BuildContext context) {
    final current = reading;
    final sourceLabel = current?.sourceTag ?? (isDemoMode ? 'OLD DATA' : 'BLE HARDWARE');
    final formattedTime = current == null
        ? 'Awaiting incoming signal'
        : DateFormat('dd MMM yyyy, HH:mm:ss').format(current.timestamp);

    return AppSurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    current?.signalClassification ??
                        'Raw Biosensor Signal (Uncalibrated)',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: AppConfig.mutedText,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                _SourceBadge(sourceLabel: sourceLabel),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  current == null ? '--' : current.sensorValue.toStringAsFixed(2),
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: AppConfig.darkNavyText,
                        letterSpacing: -0.6,
                      ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    current?.unit ?? AppConfig.defaultRawUnit,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: AppConfig.primaryTeal,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _InfoPill(
                  icon: Icons.access_time,
                  label: 'Updated: $formattedTime',
                ),
                if (current?.currentUa != null)
                  _InfoPill(
                    icon: Icons.bolt,
                    label: 'Current: ${current!.currentUa!.toStringAsFixed(3)} µA',
                  ),
                if (current != null)
                  _InfoPill(
                    icon: Icons.sensors,
                    label: 'Status: ${current.status}',
                  ),
                if (lastPacketReceivedAt != null)
                  _InfoPill(
                    icon: isDataStale
                        ? Icons.warning_amber_rounded
                        : Icons.wifi_tethering,
                    label: isDataStale
                        ? 'Stale (${secondsSinceLastPacket ?? 0}s)'
                        : 'Last rx: ${secondsSinceLastPacket ?? 0}s ago',
                    isWarning: isDataStale,
                  ),
              ],
            ),
            if (isDataStale && current != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppConfig.demoAmberBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppConfig.demoAmber.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.schedule,
                      size: 16,
                      color: AppConfig.demoAmber,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Stale sensor reading: no new packet arrived in '
                        '${secondsSinceLastPacket ?? staleTimeoutSeconds}s '
                        '(threshold: ${staleTimeoutSeconds}s).',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppConfig.demoAmber,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppConfig.surfaceBackground,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppConfig.borderTint),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline,
                    size: 16,
                    color: AppConfig.secondaryBlue,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      current?.isCalibrated == true
                          ? 'Firmware indicated calibrated sweat-glucose mode. Experimental research use only.'
                          : 'Uncalibrated raw biosensor signal — do not interpret as clinical blood glucose.',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppConfig.mutedText,
                      ),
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

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.sourceLabel});

  final String sourceLabel;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    if (sourceLabel == 'OLD DATA') {
      bg = AppConfig.demoAmberBg;
      fg = AppConfig.demoAmber;
    } else if (sourceLabel == 'MANUAL') {
      bg = const Color(0xFFEFF6FF);
      fg = AppConfig.secondaryBlue;
    } else {
      bg = AppConfig.liveGreenBg;
      fg = AppConfig.liveGreen;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Text(
        sourceLabel,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({
    required this.icon,
    required this.label,
    this.isWarning = false,
  });

  final IconData icon;
  final String label;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final bg = isWarning ? AppConfig.demoAmberBg : const Color(0xFFF0F6FF);
    final accent = isWarning ? AppConfig.demoAmber : AppConfig.primaryBlue;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: accent),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: isWarning ? FontWeight.w700 : FontWeight.w500,
              color: isWarning ? AppConfig.demoAmber : const Color(0xFF1E293B),
            ),
          ),
        ],
      ),
    );
  }
}
