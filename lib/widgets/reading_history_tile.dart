import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/app_config.dart';
import '../models/sensor_reading.dart';
import 'app_surface_card.dart';

/// Material 3 card tile rendering a persisted reading in the History screen.
class ReadingHistoryTile extends StatelessWidget {
  /// Creates a [ReadingHistoryTile].
  const ReadingHistoryTile({
    super.key,
    required this.reading,
    this.lowerLimit = AppConfig.defaultLowerThreshold,
    this.upperLimit = AppConfig.defaultUpperThreshold,
    this.onDelete,
  });

  /// Persisted sensor reading to render.
  final SensorReading reading;

  /// Configured lower limit for displaying per-row alert status.
  final double lowerLimit;

  /// Configured upper limit for displaying per-row alert status.
  final double upperLimit;

  /// Optional callback invoked when the user deletes this single row.
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final dateStr = DateFormat('dd MMM yyyy • HH:mm:ss').format(
      reading.timestamp,
    );
    final badgeColor = reading.isOldData
        ? AppConfig.demoAmber
        : (reading.isManualEntry
            ? AppConfig.secondaryBlue
            : AppConfig.primaryTeal);
    final badgeBg = reading.isOldData
        ? AppConfig.demoAmberBg
        : (reading.isManualEntry
            ? const Color(0xFFEFF6FF)
            : AppConfig.liveGreenBg);
    final alertStatus = reading.alertStatusForLimits(lowerLimit, upperLimit);
    final alertColor = alertStatus == 'NORMAL'
        ? AppConfig.primaryTeal
        : (alertStatus == 'HIGH' ? AppConfig.demoAmber : AppConfig.errorRed);
    final alertBg = alertStatus == 'NORMAL'
        ? AppConfig.liveGreenBg
        : (alertStatus == 'HIGH' ? AppConfig.demoAmberBg : AppConfig.errorRedBg);

    return AppSurfaceCard(
      margin: const EdgeInsets.only(bottom: 10),
      backgroundColor: AppConfig.primaryBackground,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                reading.isOldData
                    ? Icons.history_toggle_off
                    : (reading.isManualEntry ? Icons.edit_note : Icons.sensors),
                color: badgeColor,
              ),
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
                        '${reading.sensorValue.toStringAsFixed(2)} ${reading.unit}',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          reading.sourceTag,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: badgeColor,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: alertBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          alertStatus,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: alertColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    dateStr,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppConfig.mutedText,
                    ),
                  ),
                  if (reading.isIntervalSummary) ...[
                    const SizedBox(height: 3),
                    Text(
                      [
                        'Latest: ${reading.sensorValue.toStringAsFixed(2)}',
                        if (reading.avgValue != null)
                          'Avg: ${reading.avgValue!.toStringAsFixed(2)}',
                        if (reading.maxValue != null)
                          'High: ${reading.maxValue!.toStringAsFixed(2)}',
                        if (reading.minValue != null)
                          'Low: ${reading.minValue!.toStringAsFixed(2)}',
                        'Samples: ${reading.sampleCount}',
                        if (reading.windowStartTimestamp != null)
                          'Window: ${DateFormat('HH:mm').format(reading.windowStartTimestamp!)} → ${DateFormat('HH:mm').format(reading.timestamp)}',
                      ].join('  •  '),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppConfig.secondaryBlue,
                      ),
                    ),
                  ],
                  if (reading.currentUa != null ||
                      reading.status.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (reading.currentUa != null)
                          'Current: ${reading.currentUa!.toStringAsFixed(3)} µA',
                        'Status: ${reading.status}',
                        reading.deviceName,
                      ].join('  •  '),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppConfig.mutedText,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (onDelete != null)
              IconButton(
                tooltip: 'Delete reading',
                onPressed: onDelete,
                icon: const Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: AppConfig.mutedText,
                ),
              ),
          ],
        ),
    );
  }
}
