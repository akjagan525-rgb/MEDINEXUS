import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/app_config.dart';
import '../models/sensor_reading.dart';
import 'app_surface_card.dart';

/// Real-time or historical line chart backed by `fl_chart`.
///
/// Clearly indicates when plotted points represent OLD DATA vs MANUAL vs BLE.
class LiveSensorChart extends StatelessWidget {
  /// Creates a [LiveSensorChart].
  const LiveSensorChart({
    super.key,
    required this.readings,
    required this.isSimulated,
    this.height = 220,
    this.title = 'Live Sensor Trend',
    this.subtitle,
    this.badgeOverride,
  });

  /// Chronologically ordered (oldest -> newest) sensor readings to plot.
  final List<SensorReading> readings;

  /// Whether the displayed series represents simulated demo signals.
  final bool isSimulated;

  /// Height of the inner chart canvas.
  final double height;

  /// Header label displayed above the chart.
  final String title;

  /// Optional subtitle next to the title.
  final String? subtitle;

  /// Optional badge text overriding default `OLD DATA` / `RECORDED` label.
  final String? badgeOverride;

  @override
  Widget build(BuildContext context) {
    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: AppConfig.mutedText,
                                  ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (readings.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isSimulated
                          ? AppConfig.demoAmberBg
                          : AppConfig.liveGreenBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: (isSimulated
                                ? AppConfig.demoAmber
                                : AppConfig.primaryTeal)
                            .withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      badgeOverride ??
                          (isSimulated
                              ? 'OLD DATA (${readings.length} pts)'
                              : 'HISTORY (${readings.length} pts)'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isSimulated
                            ? AppConfig.demoAmber
                            : AppConfig.primaryTeal,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: height,
              child: readings.isEmpty
                  ? _buildEmptyState(context)
                  : _buildChart(),
            ),
          ],
        ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.show_chart,
            size: 36,
            color: AppConfig.mutedText.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 8),
          Text(
            'No sensor points to chart yet',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppConfig.mutedText,
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildChart() {
    final spots = <FlSpot>[
      for (var i = 0; i < readings.length; i++)
        FlSpot(i.toDouble(), readings[i].sensorValue),
    ];

    var minY = readings.first.sensorValue;
    var maxY = readings.first.sensorValue;
    for (final r in readings) {
      if (r.sensorValue < minY) minY = r.sensorValue;
      if (r.sensorValue > maxY) maxY = r.sensorValue;
    }

    final span = maxY - minY;
    final padding = span < 4.0 ? 2.5 : span * 0.18;
    final chartMinY = minY - padding;
    final chartMaxY = maxY + padding;
    final yInterval = math.max((chartMaxY - chartMinY) / 4.0, 0.5);

    final maxX = math.max(readings.length - 1, 1).toDouble();
    final xInterval = math.max((readings.length / 4).floorToDouble(), 1.0);
    final lineColor = isSimulated ? AppConfig.demoAmber : AppConfig.primaryTeal;
    final secondaryColor =
        isSimulated ? const Color(0xFFF59E0B) : AppConfig.secondaryBlue;

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: maxX,
        minY: chartMinY,
        maxY: chartMaxY,
        clipData: const FlClipData.all(),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: yInterval,
          getDrawingHorizontalLine: (_) => const FlLine(
            color: AppConfig.borderTint,
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(
          show: true,
          border: const Border(
            left: BorderSide(color: AppConfig.borderTint),
            bottom: BorderSide(color: AppConfig.borderTint),
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 44,
              interval: yInterval,
              getTitlesWidget: (value, meta) {
                return SideTitleWidget(
                  meta: meta,
                  space: 6,
                  child: Text(
                    value.toStringAsFixed(1),
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppConfig.mutedText,
                    ),
                  ),
                );
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              interval: xInterval,
              getTitlesWidget: (value, meta) {
                final idx = value.round();
                if (idx < 0 || idx >= readings.length) {
                  return const SizedBox.shrink();
                }
                final timeLabel = DateFormat('HH:mm:ss').format(
                  readings[idx].timestamp,
                );
                return SideTitleWidget(
                  meta: meta,
                  space: 6,
                  child: Text(
                    timeLabel,
                    style: const TextStyle(
                      fontSize: 9.5,
                      color: AppConfig.mutedText,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          handleBuiltInTouches: true,
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => const Color(0xFF0F172A),
            getTooltipItems: (touchedSpots) {
              return touchedSpots.map((spot) {
                final idx = spot.spotIndex;
                final r = readings[idx];
                final timeStr = DateFormat('HH:mm:ss').format(r.timestamp);
                final tag = r.isSimulated ? 'DEMO' : 'ESP32';
                return LineTooltipItem(
                  '${r.sensorValue.toStringAsFixed(2)} ${r.unit}\n$timeStr ($tag)',
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                );
              }).toList();
            },
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            curveSmoothness: 0.25,
            barWidth: 3,
            isStrokeCapRound: true,
            gradient: LinearGradient(colors: [lineColor, secondaryColor]),
            dotData: FlDotData(
              show: readings.length <= 20,
            ),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  lineColor.withValues(alpha: 0.22),
                  secondaryColor.withValues(alpha: 0.02),
                ],
              ),
            ),
          ),
        ],
      ),
      duration: Duration.zero,
    );
  }
}
