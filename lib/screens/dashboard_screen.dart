import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../models/sensor_reading.dart';
import '../providers/ble_provider.dart';
import '../providers/sensor_provider.dart';
import '../services/database_service.dart';
import '../widgets/app_surface_card.dart';
import '../widgets/connection_status_card.dart';
import '../widgets/kpi_stat_card.dart';
import '../widgets/live_sensor_chart.dart';
import '../widgets/manual_reading_dialog.dart';
import '../widgets/skeleton_box.dart';

/// Home Dashboard displaying latest reading, scoped summary statistics,
/// configured reading limits, device connection status, live alert state,
/// manual reading entry, Old Data playback controls, and trend charts.
class DashboardScreen extends StatelessWidget {
  /// Creates a [DashboardScreen].
  const DashboardScreen({
    super.key,
    required this.onNavigateToTab,
  });

  /// Tab switcher callback:
  /// `0: Dashboard`, `1: Live Monitoring`, `2: Devices`, `3: History`, `4: Settings`.
  final ValueChanged<int> onNavigateToTab;

  @override
  Widget build(BuildContext context) {
    final ble = context.watch<BleProvider>();
    final sensor = context.watch<SensorProvider>();
    final scope = sensor.dashboardScope;
    final scopedList = sensor.scopedReadings;
    final scopedStats = sensor.scopedSummary;
    final liveMatching = sensor.liveReadings
        .where((r) => DatabaseService.matchesFilter(r, sourceFilter: scope))
        .toList(growable: false);
    final liveCandidate = sensor.latestReading;
    final liveMatchesScope = liveCandidate != null &&
        DatabaseService.matchesFilter(liveCandidate, sourceFilter: scope);
    final scopedLatest =
        liveMatchesScope ? liveCandidate : sensor.scopedLatestReading;
    final battery = sensor.hardwareBatteryPercent;
    final recentReadings = scopedList.take(5).toList(growable: false);
    final showingLiveGraph = liveMatching.isNotEmpty;
    final chartReadings = showingLiveGraph
        ? liveMatching
        : (scopedList.length > AppConfig.maxLiveChartPoints
            ? scopedList
                .take(AppConfig.maxLiveChartPoints)
                .toList()
                .reversed
                .toList(growable: false)
            : scopedList.reversed.toList(growable: false));

    return RefreshIndicator(
      onRefresh: sensor.refreshHistoryAndSummary,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _WelcomeBanner(
            onAddManualTap: () => showAddManualReadingDialog(context),
            onMonitorTap: () => onNavigateToTab(1),
          ),
          const SizedBox(height: 14),
          _AlertStatusDashboardCard(
            sensor: sensor,
            onOpenSettings: () => onNavigateToTab(4),
          ),
          const SizedBox(height: 14),
          _ScopeAndOldDataBar(
            scope: scope,
            stats: scopedStats,
            isOldDataRunning: sensor.isOldDataGenerating,
            onScopeChanged: sensor.setDashboardScope,
            onStartOldData: sensor.startOldData,
            onPauseOldData: sensor.pauseOldData,
            onResetOldData: () async {
              await sensor.resetOldData();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Old Data generator reset and OLD DATA samples cleared.',
                    ),
                  ),
                );
              }
            },
          ),
          const SizedBox(height: 16),
          if (!sensor.isInitialized)
            _buildKpiSkeletonGrid()
          else
            _DashboardKpiGrid(
              ble: ble,
              sensor: sensor,
              latest: scopedLatest,
              stats: scopedStats,
              scope: scope,
              onTapDevices: () => onNavigateToTab(2),
              onTapMonitor: () => onNavigateToTab(1),
              onTapHistory: () => onNavigateToTab(3),
              onTapSettings: () => onNavigateToTab(4),
            ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              final isTwoCol = constraints.maxWidth >= 920;

              final leftColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LiveSensorChart(
                    readings: chartReadings,
                    isSimulated: scope == ReadingSourceFilter.oldData ||
                        (scopedLatest?.isOldData ?? false),
                    height: isTwoCol ? 280 : 220,
                    title: showingLiveGraph
                        ? 'Live Sensor Trend (${scope.label})'
                        : 'History Summary Trend (${scope.label})',
                    subtitle: showingLiveGraph
                        ? 'Live 3-minute monitoring readings (${chartReadings.length} pts in current period — updates before History save)'
                        : 'Saved History summary records (${scopedStats.count} records)',
                    badgeOverride: showingLiveGraph
                        ? ((scopedLatest?.isOldData ?? false)
                            ? 'LIVE OLD DATA (${chartReadings.length} pts)'
                            : 'LIVE 3-MIN (${chartReadings.length} pts)')
                        : 'HISTORY (${chartReadings.length} pts)',
                  ),
                  const SizedBox(height: 16),
                  _ScopeSummaryBreakdownCard(
                    scope: scope,
                    stats: scopedStats,
                    lowerLimit: sensor.lowerThreshold,
                    upperLimit: sensor.upperThreshold,
                    unit: sensor.activeDisplayUnit,
                    measurementIntervalSeconds:
                        sensor.sensorMeasurementInterval.inSeconds,
                    readingInterval: sensor.readingInterval,
                    bufferedCount: sensor.activeAccumulator.sampleCount,
                    bufferedAverage: sensor.activeAccumulator.averageValue,
                    bufferedMin: sensor.activeAccumulator.minValue,
                    bufferedMax: sensor.activeAccumulator.maxValue,
                    lastOldDataReading: sensor.lastOldDataReading,
                    lastBleHardwareReading: sensor.lastBleHardwareReading,
                    nextScheduledMeasurementAt: ble.isConnected
                        ? sensor.nextScheduledReadingAt
                        : (sensor.isOldDataGenerating
                            ? sensor.nextOldDataStorageSaveAt
                            : null),
                    nextScheduledLabel: ble.isConnected
                        ? 'Next History Save'
                        : (sensor.isOldDataGenerating
                            ? 'Next OLD DATA Save'
                            : 'Next History Save'),
                  ),
                ],
              );

              final rightColumn = Column(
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
                    onManageDeviceTap: () => onNavigateToTab(2),
                    onReconnectTap:
                        ble.activeDevice != null ? ble.reconnect : null,
                    onDisconnectTap: ble.isConnected ? ble.disconnect : null,
                  ),
                  if (battery != null) ...[
                    const SizedBox(height: 14),
                    AppSurfaceCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color:
                                  AppConfig.primaryTeal.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.battery_charging_full,
                              color: AppConfig.primaryTeal,
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'MEDINEXUS Sensor Battery',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ),
                                ),
                                Text(
                                  'Reported by connected hardware',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppConfig.mutedText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '$battery%',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: AppConfig.primaryTeal,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  _RecentReadingsCard(
                    readings: recentReadings,
                    lowerLimit: sensor.lowerThreshold,
                    upperLimit: sensor.upperThreshold,
                    onViewAll: () => onNavigateToTab(3),
                  ),
                ],
              );

              if (isTwoCol) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 7, child: leftColumn),
                    const SizedBox(width: 18),
                    Expanded(flex: 5, child: rightColumn),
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
          const SizedBox(height: 18),
          const AppSurfaceCard(
            backgroundColor: AppConfig.primaryBackground,
            padding: EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.medical_information_outlined,
                  color: AppConfig.secondaryBlue,
                  size: 20,
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    AppConfig.nonClinicalNotice,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppConfig.mutedText,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _buildKpiSkeletonGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 980
            ? 4
            : (constraints.maxWidth >= 560 ? 2 : 1);
        return GridView.count(
          crossAxisCount: cols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
          childAspectRatio: cols == 1 ? 2.8 : 1.7,
          children: List<Widget>.generate(
            4,
            (_) => const AppSurfaceCard(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(width: 34, height: 34, borderRadius: 10),
                  Spacer(),
                  SkeletonBox(width: 90, height: 12),
                  SizedBox(height: 8),
                  SkeletonBox(width: 120, height: 22),
                  SizedBox(height: 6),
                  SkeletonBox(width: 140, height: 11),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WelcomeBanner extends StatelessWidget {
  const _WelcomeBanner({
    required this.onAddManualTap,
    required this.onMonitorTap,
  });

  final VoidCallback onAddManualTap;
  final VoidCallback onMonitorTap;

  @override
  Widget build(BuildContext context) {
    return AppSurfaceCard(
      backgroundColor: AppConfig.primaryBackground,
      padding: const EdgeInsets.all(18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 620;
          final greeting = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Welcome to MEDINEXUS',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              const Text(
                AppConfig.appIdentity,
                style: TextStyle(
                  fontSize: 12.5,
                  color: AppConfig.mutedText,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          );

          final controls = Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: onAddManualTap,
                icon: const Icon(Icons.add_circle_outline, size: 18),
                label: const Text('Add Manual Reading'),
              ),
              OutlinedButton.icon(
                onPressed: onMonitorTap,
                icon: const Icon(Icons.monitor_heart_outlined, size: 17),
                label: const Text('Live Monitor'),
              ),
            ],
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                greeting,
                const SizedBox(height: 14),
                controls,
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: greeting),
              const SizedBox(width: 16),
              controls,
            ],
          );
        },
      ),
    );
  }
}

class _AlertStatusDashboardCard extends StatelessWidget {
  const _AlertStatusDashboardCard({
    required this.sensor,
    required this.onOpenSettings,
  });

  final SensorProvider sensor;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final level = sensor.thresholdAlertLevel;
    final active = sensor.activeAlertEvent;
    final isNormal = level == ThresholdAlertLevel.normal;
    final isHigh = level == ThresholdAlertLevel.high;

    final Color bg = isNormal
        ? AppConfig.liveGreenBg
        : (isHigh ? AppConfig.demoAmberBg : AppConfig.errorRedBg);
    final Color fg = isNormal
        ? AppConfig.primaryTeal
        : (isHigh ? AppConfig.demoAmber : AppConfig.errorRed);
    final IconData icon = isNormal
        ? Icons.verified_outlined
        : (isHigh ? Icons.trending_up : Icons.trending_down);

    final String detailText;
    if (isNormal) {
      detailText =
          'Lower Limit: ${sensor.lowerThreshold.toStringAsFixed(1)} • Upper Limit: ${sensor.upperThreshold.toStringAsFixed(1)} ${sensor.activeDisplayUnit}';
    } else if (active != null) {
      final timeStr = DateFormat('dd MMM yyyy, HH:mm:ss').format(active.timestamp);
      detailText =
          'Reading: ${active.readingValue.toStringAsFixed(2)} ${active.unit} (${active.source}) • ${active.limitLabel}: ${active.limitValue.toStringAsFixed(1)} ${active.unit} • $timeStr';
    } else {
      detailText = sensor.activeThresholdAlertMessage ?? '';
    }

    return AppSurfaceCard(
      backgroundColor: bg,
      borderColor: fg.withValues(alpha: 0.35),
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 680;
          final info = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: fg, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sensor.alertStatusHeadline,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      detailText,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppConfig.darkNavyText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (sensor.isAlarmPlaying)
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: fg),
                  onPressed: sensor.stopAlarm,
                  icon: const Icon(Icons.volume_off, size: 17),
                  label: const Text('Stop Alarm'),
                ),
              if (!isNormal && !sensor.isAlertAcknowledged)
                OutlinedButton.icon(
                  onPressed: sensor.acknowledgeAlert,
                  icon: const Icon(Icons.check_circle_outline, size: 17),
                  label: const Text('Acknowledge'),
                ),
              OutlinedButton.icon(
                onPressed: () => sensor.triggerTestAlarm(high: true),
                icon: const Icon(Icons.notifications_active_outlined, size: 17),
                label: const Text('Test Alarm'),
              ),
              TextButton(
                onPressed: onOpenSettings,
                child: const Text('Edit Limits'),
              ),
            ],
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                info,
                const SizedBox(height: 12),
                actions,
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: info),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _ScopeAndOldDataBar extends StatelessWidget {
  const _ScopeAndOldDataBar({
    required this.scope,
    required this.stats,
    required this.isOldDataRunning,
    required this.onScopeChanged,
    required this.onStartOldData,
    required this.onPauseOldData,
    required this.onResetOldData,
  });

  final ReadingSourceFilter scope;
  final ReadingSummaryStats stats;
  final bool isOldDataRunning;
  final ValueChanged<ReadingSourceFilter> onScopeChanged;
  final VoidCallback onStartOldData;
  final VoidCallback onPauseOldData;
  final VoidCallback onResetOldData;

  @override
  Widget build(BuildContext context) {
    return AppSurfaceCard(
      backgroundColor: AppConfig.primaryBackground,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Data Scope:',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              ...ReadingSourceFilter.values.map((item) {
                return ChoiceChip(
                  label: Text(item.label),
                  selected: scope == item,
                  onSelected: (_) => onScopeChanged(item),
                );
              }),
            ],
          ),
          const Divider(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppConfig.demoAmberBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppConfig.demoAmber.withValues(alpha: 0.35),
                  ),
                ),
                child: const Text(
                  'OLD DATA',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: AppConfig.demoAmber,
                  ),
                ),
              ),
              const Text(
                'Old Data Sample Generator (never live hardware):',
                style: TextStyle(fontSize: 12, color: AppConfig.mutedText),
              ),
              FilledButton.tonalIcon(
                onPressed: isOldDataRunning ? null : onStartOldData,
                icon: const Icon(Icons.play_arrow, size: 16),
                label: const Text('Start'),
              ),
              OutlinedButton.icon(
                onPressed: isOldDataRunning ? onPauseOldData : null,
                icon: const Icon(Icons.pause, size: 16),
                label: const Text('Pause'),
              ),
              OutlinedButton.icon(
                onPressed: onResetOldData,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Reset'),
              ),
              Text(
                '${stats.hardwareCount} BLE • ${stats.manualCount} Manual • ${stats.oldDataCount} Old Data',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppConfig.mutedText,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DashboardKpiGrid extends StatelessWidget {
  const _DashboardKpiGrid({
    required this.ble,
    required this.sensor,
    required this.latest,
    required this.stats,
    required this.scope,
    required this.onTapDevices,
    required this.onTapMonitor,
    required this.onTapHistory,
    required this.onTapSettings,
  });

  final BleProvider ble;
  final SensorProvider sensor;
  final SensorReading? latest;
  final ReadingSummaryStats stats;
  final ReadingSourceFilter scope;
  final VoidCallback onTapDevices;
  final VoidCallback onTapMonitor;
  final VoidCallback onTapHistory;
  final VoidCallback onTapSettings;

  @override
  Widget build(BuildContext context) {
    final unit = latest?.unit ?? sensor.activeDisplayUnit;
    final latestSource = latest?.sourceTag ?? 'NONE';
    final latestBadgeColor = latest == null
        ? AppConfig.mutedText
        : (latest!.isOldData
            ? AppConfig.demoAmber
            : (latest!.isManualEntry
                ? AppConfig.secondaryBlue
                : AppConfig.primaryTeal));
    final latestBadgeBg = latest == null
        ? AppConfig.primaryBackground
        : (latest!.isOldData
            ? AppConfig.demoAmberBg
            : (latest!.isManualEntry
                ? const Color(0xFFEFF6FF)
                : AppConfig.liveGreenBg));

    final isNormal = sensor.thresholdAlertLevel == ThresholdAlertLevel.normal;
    final isHigh = sensor.thresholdAlertLevel == ThresholdAlertLevel.high;
    final alertColor = isNormal
        ? AppConfig.primaryTeal
        : (isHigh ? AppConfig.demoAmber : AppConfig.errorRed);
    final alertBg = isNormal
        ? AppConfig.liveGreenBg
        : (isHigh ? AppConfig.demoAmberBg : AppConfig.errorRedBg);

    final activeAcc = sensor.activeAccumulator;
    final useLivePeriod = activeAcc.sampleCount > 0 &&
        activeAcc.latestReading != null &&
        DatabaseService.matchesFilter(
          activeAcc.latestReading!,
          sourceFilter: scope,
        );
    final periodMax = useLivePeriod ? activeAcc.maxValue : stats.maxValue;
    final periodMin = useLivePeriod ? activeAcc.minValue : stats.minValue;
    final periodAvg = useLivePeriod ? activeAcc.averageValue : stats.averageValue;
    final periodCount = useLivePeriod ? activeAcc.sampleCount : stats.count;

    final cards = <Widget>[
      KpiStatCard(
        label: 'Latest Reading',
        value: latest == null
            ? '--'
            : '${latest!.sensorValue.toStringAsFixed(2)} ${latest!.unit}',
        subtitle: latest == null
            ? 'No readings in ${scope.label}'
            : DateFormat('dd MMM, HH:mm:ss').format(latest!.timestamp),
        icon: Icons.sensors,
        accentColor: latestBadgeColor,
        badgeText: latestSource,
        badgeColor: latestBadgeColor,
        badgeBgColor: latestBadgeBg,
        onTap: onTapMonitor,
      ),
      KpiStatCard(
        label: 'Highest / Lowest',
        value: periodMax == null || periodMin == null
            ? '-- / --'
            : '${periodMax.toStringAsFixed(1)} / ${periodMin.toStringAsFixed(1)}',
        subtitle: useLivePeriod
            ? 'Current monitoring period ($periodCount live pts)'
            : 'Saved History summaries (${scope.label})',
        icon: Icons.swap_vert,
        accentColor: AppConfig.secondaryBlue,
        badgeText: useLivePeriod ? 'LIVE ($periodCount)' : '$periodCount SAVED',
        badgeColor: AppConfig.secondaryBlue,
        badgeBgColor: AppConfig.secondaryBlue.withValues(alpha: 0.12),
        onTap: onTapHistory,
      ),
      KpiStatCard(
        label: 'Average Reading',
        value: periodAvg == null
            ? '--'
            : '${periodAvg.toStringAsFixed(2)} $unit',
        subtitle: useLivePeriod
            ? 'Current period mean (separate from Latest)'
            : 'Mean of saved History summaries',
        icon: Icons.analytics_outlined,
        accentColor: AppConfig.primaryTeal,
        badgeText: useLivePeriod ? 'PERIOD AVG' : 'HISTORY AVG',
        badgeColor: AppConfig.primaryTeal,
        badgeBgColor: AppConfig.liveGreenBg,
        onTap: onTapHistory,
      ),
      KpiStatCard(
        label: 'Lower / Upper Limits',
        value:
            '${sensor.lowerThreshold.toStringAsFixed(0)} – ${sensor.upperThreshold.toStringAsFixed(0)}',
        subtitle: 'Lower ${sensor.lowerThreshold.toStringAsFixed(1)} • Upper ${sensor.upperThreshold.toStringAsFixed(1)} $unit',
        icon: Icons.tune,
        accentColor: alertColor,
        badgeText: isNormal ? 'NORMAL' : (isHigh ? 'HIGH' : 'LOW'),
        badgeColor: alertColor,
        badgeBgColor: alertBg,
        onTap: onTapSettings,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        if (w >= 960) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < cards.length; i++) ...[
                  Expanded(child: cards[i]),
                  if (i < cards.length - 1) const SizedBox(width: 14),
                ],
              ],
            ),
          );
        }
        if (w >= 560) {
          return Column(
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: cards[0]),
                    const SizedBox(width: 14),
                    Expanded(child: cards[1]),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: cards[2]),
                    const SizedBox(width: 14),
                    Expanded(child: cards[3]),
                  ],
                ),
              ),
            ],
          );
        }
        return Column(
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              cards[i],
              if (i < cards.length - 1) const SizedBox(height: 12),
            ],
          ],
        );
      },
    );
  }
}

class _ScopeSummaryBreakdownCard extends StatelessWidget {
  const _ScopeSummaryBreakdownCard({
    required this.scope,
    required this.stats,
    required this.lowerLimit,
    required this.upperLimit,
    required this.unit,
    required this.measurementIntervalSeconds,
    required this.readingInterval,
    required this.bufferedCount,
    this.bufferedAverage,
    this.bufferedMin,
    this.bufferedMax,
    required this.lastOldDataReading,
    required this.lastBleHardwareReading,
    required this.nextScheduledMeasurementAt,
    required this.nextScheduledLabel,
  });

  final ReadingSourceFilter scope;
  final ReadingSummaryStats stats;
  final double lowerLimit;
  final double upperLimit;
  final String unit;
  final int measurementIntervalSeconds;
  final SensorReadingInterval readingInterval;
  final int bufferedCount;
  final double? bufferedAverage;
  final double? bufferedMin;
  final double? bufferedMax;
  final SensorReading? lastOldDataReading;
  final SensorReading? lastBleHardwareReading;
  final DateTime? nextScheduledMeasurementAt;
  final String nextScheduledLabel;

  @override
  Widget build(BuildContext context) {
    final tsFmt = DateFormat('dd MMM • hh:mm a');
    final oldSummary = lastOldDataReading == null
        ? 'None saved yet'
        : '${lastOldDataReading!.sensorValue.toStringAsFixed(1)} $unit (${tsFmt.format(lastOldDataReading!.timestamp)})';
    final bleSummary = lastBleHardwareReading == null
        ? 'None saved yet'
        : '${lastBleHardwareReading!.sensorValue.toStringAsFixed(1)} $unit (${tsFmt.format(lastBleHardwareReading!.timestamp)})';

    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Summary (${scope.label})',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Range: ${lowerLimit.toStringAsFixed(0)}–${upperLimit.toStringAsFixed(0)} $unit',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppConfig.mutedText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 24,
            runSpacing: 10,
            children: [
              _MiniSummaryItem(label: 'Records', value: '${stats.count}'),
              _MiniSummaryItem(
                label: 'Highest Reading',
                value: stats.maxValue == null
                    ? '--'
                    : '${stats.maxValue!.toStringAsFixed(2)} $unit',
              ),
              _MiniSummaryItem(
                label: 'Lowest Reading',
                value: stats.minValue == null
                    ? '--'
                    : '${stats.minValue!.toStringAsFixed(2)} $unit',
              ),
              _MiniSummaryItem(
                label: 'Average Reading',
                value: stats.averageValue == null
                    ? '--'
                    : '${stats.averageValue!.toStringAsFixed(2)} $unit',
              ),
              _MiniSummaryItem(
                label: 'Live Monitoring',
                value: measurementIntervalSeconds == 180
                    ? 'Fixed 3 Minutes (180s)'
                    : 'Fixed ${measurementIntervalSeconds}s',
              ),
              _MiniSummaryItem(
                label: 'History Storage Interval',
                value: readingInterval.label,
              ),
              _MiniSummaryItem(
                label: 'Current Period Buffer',
                value: bufferedCount == 0
                    ? '0 samples'
                    : '$bufferedCount pts (Avg ${bufferedAverage?.toStringAsFixed(1) ?? '--'} • H ${bufferedMax?.toStringAsFixed(1) ?? '--'} / L ${bufferedMin?.toStringAsFixed(1) ?? '--'})',
              ),
              _MiniSummaryItem(
                label: 'Latest OLD DATA',
                value: oldSummary,
              ),
              _MiniSummaryItem(
                label: 'Latest BLE HARDWARE',
                value: bleSummary,
              ),
              _MiniSummaryItem(
                label: nextScheduledLabel,
                value: nextScheduledMeasurementAt == null
                    ? 'DEVICE DISCONNECTED'
                    : tsFmt.format(nextScheduledMeasurementAt!),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniSummaryItem extends StatelessWidget {
  const _MiniSummaryItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: AppConfig.mutedText),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: AppConfig.darkNavyText,
          ),
        ),
      ],
    );
  }
}

class _RecentReadingsCard extends StatelessWidget {
  const _RecentReadingsCard({
    required this.readings,
    required this.lowerLimit,
    required this.upperLimit,
    required this.onViewAll,
  });

  final List<SensorReading> readings;
  final double lowerLimit;
  final double upperLimit;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) {
    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Recent Readings',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: onViewAll,
                child: const Text('View History →'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (readings.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'No readings in this scope yet. Add a manual reading, connect Bluetooth, or start Old Data.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: AppConfig.mutedText),
                ),
              ),
            )
          else
            ...readings.map((r) {
              final time = DateFormat('dd MMM, HH:mm:ss').format(r.timestamp);
              final sourceColor = r.isOldData
                  ? AppConfig.demoAmber
                  : (r.isManualEntry
                      ? AppConfig.secondaryBlue
                      : AppConfig.primaryTeal);
              final sourceBg = r.isOldData
                  ? AppConfig.demoAmberBg
                  : (r.isManualEntry
                      ? const Color(0xFFEFF6FF)
                      : AppConfig.liveGreenBg);
              final alertStatus = r.alertStatusForLimits(lowerLimit, upperLimit);
              final alertColor = alertStatus == 'NORMAL'
                  ? AppConfig.primaryTeal
                  : (alertStatus == 'HIGH'
                      ? AppConfig.demoAmber
                      : AppConfig.errorRed);

              return Container(
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: AppConfig.borderTint),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      r.isOldData
                          ? Icons.history_toggle_off
                          : (r.isManualEntry ? Icons.edit_note : Icons.sensors),
                      size: 16,
                      color: sourceColor,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${r.sensorValue.toStringAsFixed(2)} ${r.unit}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          Text(
                            '$time • $alertStatus',
                            style: TextStyle(
                              fontSize: 11,
                              color: alertStatus == 'NORMAL'
                                  ? AppConfig.mutedText
                                  : alertColor,
                              fontWeight: alertStatus == 'NORMAL'
                                  ? FontWeight.w400
                                  : FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: sourceBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        r.sourceTag,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: sourceColor,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
