import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../models/alert_event.dart';
import '../models/missed_interval_record.dart';
import '../models/sensor_reading.dart';
import '../providers/sensor_provider.dart';
import '../services/database_service.dart';
import '../utils/csv_exporter.dart';
import '../widgets/app_surface_card.dart';
import '../widgets/kpi_stat_card.dart';
import '../widgets/live_sensor_chart.dart';
import '../widgets/manual_reading_dialog.dart';
import '../widgets/reading_history_tile.dart';
import '../widgets/skeleton_box.dart';

/// Supported sort orders for displayed reading history records.
enum HistorySortOrder {
  newestFirst('Newest First'),
  oldestFirst('Oldest First'),
  highestValue('Highest Value'),
  lowestValue('Lowest Value');

  const HistorySortOrder(this.label);

  /// User-facing sort label.
  final String label;
}

/// Modern Reading History screen featuring date-range filters, text search,
/// sorting, summary cards, trend graph, responsive data table/cards, skeleton
/// loading, error states, and CSV export/sharing backed by SQLite.
class HistoryScreen extends StatefulWidget {
  /// Creates a [HistoryScreen].
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  HistorySortOrder _sortOrder = HistorySortOrder.newestFirst;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<SensorReading> _applySearchAndSort(List<SensorReading> input) {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<SensorReading>.from(input)
        : input.where((r) {
            final valueStr = r.sensorValue.toStringAsFixed(2);
            final idStr = r.id?.toString() ?? '';
            return r.deviceName.toLowerCase().contains(q) ||
                r.deviceId.toLowerCase().contains(q) ||
                r.status.toLowerCase().contains(q) ||
                valueStr.contains(q) ||
                idStr == q;
          }).toList();

    switch (_sortOrder) {
      case HistorySortOrder.newestFirst:
        filtered.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      case HistorySortOrder.oldestFirst:
        filtered.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      case HistorySortOrder.highestValue:
        filtered.sort((a, b) => b.sensorValue.compareTo(a.sensorValue));
      case HistorySortOrder.lowestValue:
        filtered.sort((a, b) => a.sensorValue.compareTo(b.sensorValue));
    }
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final sensor = context.watch<SensorProvider>();
    final visibleReadings = _applySearchAndSort(sensor.historyReadings);
    final stats = DatabaseService.summarizeReadings(visibleReadings);
    final chronological = List<SensorReading>.from(visibleReadings)
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    final startDate = sensor.historyStartDate;
    final endDate = sensor.historyEndDate;
    final allSimulated = visibleReadings.isNotEmpty &&
        visibleReadings.every((r) => r.isSimulated);

    final rangeLabel = (startDate == null && endDate == null)
        ? 'Date Range'
        : _formatRangeLabel(startDate, endDate);

    return RefreshIndicator(
      onRefresh: sensor.refreshHistoryAndSummary,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          AppSurfaceCard(
            backgroundColor: AppConfig.primaryBackground,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isNarrow = constraints.maxWidth < 580;
                    final titleColumn = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Reading History & Audit Log',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          'Persisted in local SQLite storage across app restarts.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppConfig.mutedText,
                          ),
                        ),
                      ],
                    );

                    final actionButtons = Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => showAddManualReadingDialog(context),
                          icon: const Icon(Icons.add_circle_outline, size: 18),
                          label: const Text('Add Manual Reading'),
                        ),
                        FilledButton.icon(
                          onPressed: visibleReadings.isEmpty
                              ? null
                              : () => _showCsvDialog(
                                    context,
                                    DatabaseService.exportToCsv(visibleReadings),
                                  ),
                          icon: const Icon(Icons.download_outlined, size: 18),
                          label: const Text('Export CSV'),
                        ),
                      ],
                    );

                    if (isNarrow) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          titleColumn,
                          const SizedBox(height: 12),
                          actionButtons,
                        ],
                      );
                    }

                    return Row(
                      children: [
                        Expanded(child: titleColumn),
                        actionButtons,
                      ],
                    );
                  },
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth >= 680;
                    final searchField = TextField(
                      controller: _searchController,
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                      decoration: InputDecoration(
                        hintText: 'Search by device, ID, status, or value...',
                        prefixIcon: const Icon(Icons.search, size: 19),
                        suffixIcon: _searchQuery.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear search',
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                                icon: const Icon(Icons.close, size: 18),
                              ),
                      ),
                    );

                    final sortDropdown = DropdownButtonFormField<HistorySortOrder>(
                      initialValue: _sortOrder,
                      decoration: const InputDecoration(
                        labelText: 'Sort Order',
                        prefixIcon: Icon(Icons.sort, size: 18),
                      ),
                      items: HistorySortOrder.values
                          .map(
                            (order) => DropdownMenuItem<HistorySortOrder>(
                              value: order,
                              child: Text(order.label),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _sortOrder = value);
                        }
                      },
                    );

                    if (isWide) {
                      return Row(
                        children: [
                          Expanded(flex: 3, child: searchField),
                          const SizedBox(width: 12),
                          Expanded(flex: 2, child: sortDropdown),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        searchField,
                        const SizedBox(height: 10),
                        sortDropdown,
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.date_range, size: 16),
                      label: Text(rangeLabel),
                      onPressed: () => _pickDateRange(context, sensor),
                    ),
                    ChoiceChip(
                      label: const Text('Today'),
                      selected: _isTodaySelected(startDate, endDate),
                      onSelected: (selected) {
                        final today = DateTime.now();
                        sensor.setHistoryDateRange(
                          selected ? today : null,
                          selected ? today : null,
                        );
                      },
                    ),
                    ChoiceChip(
                      label: const Text('All Dates'),
                      selected: startDate == null && endDate == null,
                      onSelected: (_) => sensor.setHistoryDateRange(null, null),
                    ),
                    const SizedBox(width: 8),
                    ...ReadingSourceFilter.values.map((filter) {
                      return ChoiceChip(
                        label: Text(filter.label),
                        selected: sensor.historySourceFilter == filter,
                        onSelected: (_) =>
                            sensor.setHistorySourceFilter(filter),
                      );
                    }),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final statsCards = <Widget>[
                KpiStatCard(
                  label: 'Filtered Records',
                  value: '${stats.count}',
                  subtitle:
                      '${stats.hardwareCount} BLE • ${stats.manualCount} Manual • ${stats.oldDataCount} Old Data',
                  icon: Icons.table_rows_outlined,
                  accentColor: AppConfig.secondaryBlue,
                ),
                KpiStatCard(
                  label: 'Average Output',
                  value: stats.averageValue == null
                      ? '--'
                      : stats.averageValue!.toStringAsFixed(2),
                  subtitle: AppConfig.defaultRawUnit,
                  icon: Icons.analytics_outlined,
                  accentColor: AppConfig.primaryTeal,
                ),
                KpiStatCard(
                  label: 'Minimum',
                  value: stats.minValue == null
                      ? '--'
                      : stats.minValue!.toStringAsFixed(2),
                  subtitle: 'Lowest in filter',
                  icon: Icons.arrow_downward,
                  accentColor: AppConfig.secondaryBlue,
                ),
                KpiStatCard(
                  label: 'Maximum',
                  value: stats.maxValue == null
                      ? '--'
                      : stats.maxValue!.toStringAsFixed(2),
                  subtitle: 'Peak in filter',
                  icon: Icons.arrow_upward,
                  accentColor: AppConfig.primaryTeal,
                ),
              ];

              if (constraints.maxWidth >= 900) {
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < statsCards.length; i++) ...[
                        Expanded(child: statsCards[i]),
                        if (i < statsCards.length - 1) const SizedBox(width: 12),
                      ],
                    ],
                  ),
                );
              }
              if (constraints.maxWidth >= 520) {
                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: statsCards[0]),
                        const SizedBox(width: 12),
                        Expanded(child: statsCards[1]),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(child: statsCards[2]),
                        const SizedBox(width: 12),
                        Expanded(child: statsCards[3]),
                      ],
                    ),
                  ],
                );
              }
              return Column(
                children: [
                  for (var i = 0; i < statsCards.length; i++) ...[
                    statsCards[i],
                    if (i < statsCards.length - 1) const SizedBox(height: 10),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          LiveSensorChart(
            readings: chronological.length > 120
                ? chronological.sublist(chronological.length - 120)
                : chronological,
            isSimulated: allSimulated ||
                sensor.historySourceFilter == ReadingSourceFilter.oldData,
            height: 210,
            title: 'Filtered Trend Graph',
            subtitle: (startDate == null && endDate == null)
                ? '${sensor.historySourceFilter.label} • Up to last 120 points'
                : '$rangeLabel • ${sensor.historySourceFilter.label}',
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Text(
                'Recorded Samples (${visibleReadings.length})',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const Spacer(),
              Text(
                _sortOrder.label,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppConfig.mutedText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (sensor.historyError != null)
            AppSurfaceCard(
              backgroundColor: AppConfig.errorRedBg,
              borderColor: AppConfig.errorRed.withValues(alpha: 0.3),
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: AppConfig.errorRed),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      sensor.historyError!,
                      style: const TextStyle(
                        color: AppConfig.errorRed,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: sensor.refreshHistoryAndSummary,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          else if (sensor.isLoadingHistory)
            const HistorySkeletonView(itemCount: 4)
          else if (visibleReadings.isEmpty)
            const AppSurfaceCard(
              padding: EdgeInsets.all(24),
              child: Column(
                children: [
                  Icon(Icons.history, size: 36, color: AppConfig.mutedText),
                  SizedBox(height: 10),
                  Text(
                    'No stored readings match your filters',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Add a manual reading, connect your MEDINEXUS BLE device, adjust filters, or start Old Data.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: AppConfig.mutedText),
                  ),
                ],
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 720) {
                  return _HistoryDataTable(
                    readings: visibleReadings,
                    lowerLimit: sensor.lowerThreshold,
                    upperLimit: sensor.upperThreshold,
                    onDelete: (id) =>
                        _confirmDeleteSingle(context, sensor, id),
                  );
                }
                return Column(
                  children: visibleReadings
                      .map(
                        (reading) => ReadingHistoryTile(
                          reading: reading,
                          lowerLimit: sensor.lowerThreshold,
                          upperLimit: sensor.upperThreshold,
                          onDelete: reading.id == null
                              ? null
                              : () => _confirmDeleteSingle(
                                    context,
                                    sensor,
                                    reading.id!,
                                  ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
          const SizedBox(height: 18),
          _AlertHistorySection(
            alerts: sensor.alertHistory,
            onClearAlerts: sensor.alertHistory.isEmpty
                ? null
                : sensor.clearAlertHistory,
          ),
          const SizedBox(height: 18),
          _MissedIntervalsSection(
            missedIntervals: sensor.missedIntervals,
            onClearMissed: sensor.missedIntervals.isEmpty
                ? null
                : sensor.clearMissedIntervals,
          ),
        ],
      ),
    );
  }

  Future<void> _pickDateRange(
    BuildContext context,
    SensorProvider sensor,
  ) async {
    final now = DateTime.now();
    final initialRange = (sensor.historyStartDate != null &&
            sensor.historyEndDate != null)
        ? DateTimeRange(
            start: sensor.historyStartDate!,
            end: sensor.historyEndDate!,
          )
        : DateTimeRange(
            start: now.subtract(const Duration(days: 7)),
            end: now,
          );

    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: initialRange,
      firstDate: DateTime(2024),
      lastDate: now.add(const Duration(days: 1)),
    );
    if (picked != null) {
      await sensor.setHistoryDateRange(picked.start, picked.end);
    }
  }

  bool _isTodaySelected(DateTime? start, DateTime? end) {
    if (start == null || end == null) return false;
    final now = DateTime.now();
    return start.year == now.year &&
        start.month == now.month &&
        start.day == now.day &&
        end.year == now.year &&
        end.month == now.month &&
        end.day == now.day;
  }

  String _formatRangeLabel(DateTime? start, DateTime? end) {
    final fmt = DateFormat('dd MMM yyyy');
    if (start != null && end != null) {
      if (start.year == end.year &&
          start.month == end.month &&
          start.day == end.day) {
        return fmt.format(start);
      }
      return '${DateFormat('dd MMM').format(start)} – ${fmt.format(end)}';
    }
    return fmt.format(start ?? end!);
  }

  Future<void> _confirmDeleteSingle(
    BuildContext context,
    SensorProvider sensor,
    int readingId,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Reading'),
        content: Text(
          'Delete reading #$readingId from local storage? Application preferences will remain untouched.',
        ),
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
      await sensor.deleteReading(readingId);
    }
  }

  Future<void> _showCsvDialog(BuildContext context, String csv) async {
    final fileStamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final fileName = 'medinexus_readings_$fileStamp.csv';

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Export Readings (CSV)'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              csv,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: csv));
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('CSV copied to clipboard.')),
                );
              }
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copy CSV'),
          ),
          FilledButton.icon(
            onPressed: () async {
              final result = await CsvExporter.exportAndShareCsv(
                csvContent: csv,
                fileName: fileName,
              );
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(result.message)),
                );
              }
            },
            icon: const Icon(Icons.ios_share, size: 18),
            label: const Text('Save / Share File'),
          ),
        ],
      ),
    );
  }
}

class _HistoryDataTable extends StatelessWidget {
  const _HistoryDataTable({
    required this.readings,
    required this.lowerLimit,
    required this.upperLimit,
    required this.onDelete,
  });

  final List<SensorReading> readings;
  final double lowerLimit;
  final double upperLimit;
  final ValueChanged<int> onDelete;

  @override
  Widget build(BuildContext context) {
    final dateFmt = DateFormat('dd MMM yyyy, HH:mm:ss');

    return AppSurfaceCard(
      backgroundColor: AppConfig.primaryBackground,
      padding: EdgeInsets.zero,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowColor: WidgetStateProperty.all(AppConfig.subtleCardBg),
          dataRowMinHeight: 52,
          dataRowMaxHeight: 70,
          columnSpacing: 22,
          columns: const [
            DataColumn(label: Text('ID')),
            DataColumn(label: Text('Date & Time')),
            DataColumn(label: Text('Latest / Summary')),
            DataColumn(label: Text('Source')),
            DataColumn(label: Text('Alert Status')),
            DataColumn(label: Text('Device / Details')),
            DataColumn(label: Text('Action')),
          ],
          rows: readings.map((r) {
            final badgeColor = r.isOldData
                ? AppConfig.demoAmber
                : (r.isManualEntry
                    ? AppConfig.secondaryBlue
                    : AppConfig.primaryTeal);
            final badgeBg = r.isOldData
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
            final alertBg = alertStatus == 'NORMAL'
                ? AppConfig.liveGreenBg
                : (alertStatus == 'HIGH'
                    ? AppConfig.demoAmberBg
                    : AppConfig.errorRedBg);

            return DataRow(
              cells: [
                DataCell(
                  Text(
                    r.id?.toString() ?? '-',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppConfig.mutedText,
                    ),
                  ),
                ),
                DataCell(
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.windowStartTimestamp != null
                            ? '${DateFormat('dd MMM, HH:mm').format(r.windowStartTimestamp!)} → ${DateFormat('HH:mm:ss').format(r.timestamp)}'
                            : dateFmt.format(r.timestamp),
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      if (r.windowStartTimestamp != null)
                        const Text(
                          'Summary window (start → end)',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: AppConfig.mutedText,
                          ),
                        ),
                    ],
                  ),
                ),
                DataCell(
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${r.sensorValue.toStringAsFixed(2)} ${r.unit}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppConfig.darkNavyText,
                        ),
                      ),
                      if (r.isIntervalSummary)
                        Text(
                          'Avg ${r.avgValue?.toStringAsFixed(1) ?? '--'} • H ${r.maxValue?.toStringAsFixed(1) ?? '--'} • L ${r.minValue?.toStringAsFixed(1) ?? '--'} (${r.sampleCount} pts)',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppConfig.secondaryBlue,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
                DataCell(
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      r.sourceTag,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: badgeColor,
                      ),
                    ),
                  ),
                ),
                DataCell(
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: alertBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      alertStatus,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: alertColor,
                      ),
                    ),
                  ),
                ),
                DataCell(
                  Text(
                    r.deviceName,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                DataCell(
                  r.id == null
                      ? const SizedBox.shrink()
                      : IconButton(
                          tooltip: 'Delete reading',
                          onPressed: () => onDelete(r.id!),
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 19,
                            color: AppConfig.mutedText,
                          ),
                        ),
                ),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _AlertHistorySection extends StatelessWidget {
  const _AlertHistorySection({
    required this.alerts,
    this.onClearAlerts,
  });

  final List<AlertEvent> alerts;
  final VoidCallback? onClearAlerts;

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('dd MMM yyyy • HH:mm:ss');
    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.notifications_active_outlined,
                size: 19,
                color: AppConfig.demoAmber,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Alert History (${alerts.length})',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (onClearAlerts != null)
                TextButton(
                  onPressed: onClearAlerts,
                  child: const Text('Clear Alert History'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (alerts.isEmpty)
            const Text(
              'No high or low reading alerts recorded yet.',
              style: TextStyle(fontSize: 12.5, color: AppConfig.mutedText),
            )
          else
            ...alerts.take(25).map((event) {
              final isHigh = event.severity == AlertSeverity.high;
              final fg = isHigh ? AppConfig.demoAmber : AppConfig.errorRed;
              final bg = isHigh ? AppConfig.demoAmberBg : AppConfig.errorRedBg;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: fg.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    Icon(
                      isHigh ? Icons.trending_up : Icons.trending_down,
                      color: fg,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            event.headline,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: fg,
                            ),
                          ),
                          Text(
                            'Value: ${event.readingValue.toStringAsFixed(2)} ${event.unit} (${event.limitLabel}: ${event.limitValue.toStringAsFixed(1)}) • ${event.source} • ${fmt.format(event.timestamp)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppConfig.darkNavyText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (event.acknowledged)
                      const Chip(
                        label: Text('Ack', style: TextStyle(fontSize: 10.5)),
                        visualDensity: VisualDensity.compact,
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

class _MissedIntervalsSection extends StatelessWidget {
  const _MissedIntervalsSection({
    required this.missedIntervals,
    required this.onClearMissed,
  });

  final List<MissedIntervalRecord> missedIntervals;
  final VoidCallback? onClearMissed;

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('dd MMM yyyy • HH:mm:ss');
    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.event_busy_outlined,
                size: 19,
                color: AppConfig.secondaryBlue,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Missed Hourly Intervals (${missedIntervals.length})',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (onClearMissed != null)
                TextButton(
                  onPressed: onClearMissed,
                  child: const Text('Clear Missed Log'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (missedIntervals.isEmpty)
            const Text(
              'No missed 1-hour BLE hardware intervals recorded.',
              style: TextStyle(fontSize: 12.5, color: AppConfig.mutedText),
            )
          else
            ...missedIntervals.take(25).map((entry) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppConfig.subtleCardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppConfig.borderTint),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.schedule_outlined,
                      color: AppConfig.errorRed,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Scheduled: ${fmt.format(entry.scheduledAt)}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppConfig.darkNavyText,
                            ),
                          ),
                          Text(
                            '${entry.reason} • Logged ${fmt.format(entry.recordedAt)}',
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
              );
            }),
        ],
      ),
    );
  }
}
