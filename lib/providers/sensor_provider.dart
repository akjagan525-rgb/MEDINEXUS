import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../config/ble_config.dart';
import '../models/alert_event.dart';
import '../models/ble_device_model.dart';
import '../models/interval_summary_buffer.dart';
import '../models/missed_interval_record.dart';
import '../models/sensor_reading.dart';
import '../services/alarm_sound_service.dart';
import '../services/ble_service.dart';
import '../services/database_service.dart';
import '../services/hourly_background_service.dart';
import '../services/sensor_data_service.dart';
import 'ble_provider.dart';

/// Sensor threshold state relative to configured lower/upper bounds.
enum ThresholdAlertLevel {
  normal,
  low,
  high,
}

/// Remote synchronization state of [SensorReadingInterval] with the ESP32.
enum IntervalSyncStatus {
  notConnected,
  syncing,
  confirmed,
  unsupportedOrFailed,
}

/// Diagnostic record for malformed BLE packets or storage errors.
class ReceptionErrorEntry {
  /// Creates a [ReceptionErrorEntry].
  const ReceptionErrorEntry({
    required this.timestamp,
    required this.message,
    this.category = SensorDiagnosticCategory.parsing,
  });

  /// Time when the reception error occurred.
  final DateTime timestamp;

  /// Human-readable diagnostic message.
  final String message;

  /// Source category (`parsing` vs `storage`).
  final SensorDiagnosticCategory category;
}

/// Manages sensor streams, live chart buffer, data freshness monitoring,
/// monitoring start/stop controls, SQLite history queries, demo mode, and
/// persisted user/BLE/theme settings.
class SensorProvider extends ChangeNotifier {
  /// Creates a [SensorProvider].
  SensorProvider({
    required SensorDataService sensorDataService,
    required DatabaseService databaseService,
    required BleProvider bleProvider,
    AlarmSoundService? alarmSoundService,
    HourlyBackgroundService? backgroundService,
    Duration? measurementIntervalOverride,
    Duration? storageIntervalOverride,
    Duration? hourlyCollectionInterval,
    SharedPreferences? preferences,
    DateTime Function()? clock,
  })  : _sensorDataService = sensorDataService,
        _databaseService = databaseService,
        _bleProvider = bleProvider,
        _alarmSoundService = alarmSoundService ?? AlarmSoundService(),
        _backgroundService = backgroundService ?? HourlyBackgroundService(),
        _measurementIntervalOverride = measurementIntervalOverride,
        _storageIntervalOverride =
            storageIntervalOverride ?? hourlyCollectionInterval,
        _preferences = preferences,
        _now = clock ?? DateTime.now {
    _backgroundService.attachWakeupHandler(onAndroidHourlyWakeup);
    _bindStreams();
  }

  static const String _prefUserNameKey = 'microglu_user_name';
  static const String _prefStudyIdKey = 'microglu_study_id';
  static const String _prefDemoModeKey = 'microglu_demo_mode';
  static const String _prefTargetDeviceNameKey = 'microglu_ble_device_name';
  static const String _prefServiceUuidKey = 'microglu_ble_service_uuid';
  static const String _prefCharUuidKey = 'microglu_ble_char_uuid';
  static const String _prefAutoReconnectKey = 'microglu_ble_auto_reconnect';
  static const String _prefFilterTargetKey = 'microglu_ble_filter_target';
  static const String _prefStaleTimeoutKey = 'microglu_stale_timeout_sec';
  static const String _prefReadingIntervalSecKey =
      'microglu_reading_interval_sec';
  static const String _prefThemeStyleKey = 'microglu_theme_style';
  static const String _prefLowerThresholdKey = 'microglu_lower_threshold';
  static const String _prefUpperThresholdKey = 'microglu_upper_threshold';
  static const String _prefThresholdAlertsEnabledKey =
      'microglu_threshold_alerts_enabled';
  static const String _prefNextScheduledAtMsKey = 'microglu_next_hourly_ms';
  static const String _prefLastOfficialHwAtMsKey =
      'microglu_last_official_hw_ms';
  static const String _prefNextOldDataAtMsKey = 'microglu_next_old_data_ms';
  static const String _prefLastOldDataAtMsKey = 'microglu_last_old_data_ms';
  static const String _prefNextOldDataSaveAtMsKey =
      'microglu_next_old_data_save_ms';
  static const String _prefBlePendingWindowJsonKey =
      'microglu_ble_pending_window_v1';
  static const String _prefOldDataPendingWindowJsonKey =
      'microglu_old_pending_window_v1';
  static const String _prefLegacy2sCleanedKey =
      'microglu_old_data_v5_migrated';

  final SensorDataService _sensorDataService;
  final DatabaseService _databaseService;
  final BleProvider _bleProvider;
  final AlarmSoundService _alarmSoundService;
  final HourlyBackgroundService _backgroundService;
  final Duration? _measurementIntervalOverride;
  final Duration? _storageIntervalOverride;
  final DateTime Function() _now;
  SharedPreferences? _preferences;

  StreamSubscription<SensorReading>? _readingSub;
  StreamSubscription<SensorReading>? _oldDataLiveSub;
  StreamSubscription<SensorDiagnosticEvent>? _diagnosticSub;
  StreamSubscription<List<int>>? _bleBytesSub;
  VoidCallback? _bleListener;
  Timer? _freshnessTimer;
  Timer? _countdownTimer;

  final List<SensorReading> _liveReadings = <SensorReading>[];
  final List<ReceptionErrorEntry> _receptionErrors = <ReceptionErrorEntry>[];
  final List<DateTime> _recentRxTimes = <DateTime>[];
  final List<String> _evaluatedReadingKeys = <String>[];
  final IntervalAccumulator _bleAccumulator = IntervalAccumulator();
  final IntervalAccumulator _oldDataAccumulator = IntervalAccumulator();

  List<SensorReading> _historyReadings = const <SensorReading>[];
  List<SensorReading> _allRecentReadings = const <SensorReading>[];
  List<AlertEvent> _alertHistory = const <AlertEvent>[];
  List<MissedIntervalRecord> _missedIntervals = const <MissedIntervalRecord>[];
  ReadingSummaryStats _todaySummary = const ReadingSummaryStats.empty();
  ReadingSummaryStats _scopedSummary = const ReadingSummaryStats.empty();
  ReadingSourceFilter _dashboardScope = ReadingSourceFilter.all;
  DateTime? _historyStartDate;
  DateTime? _historyEndDate;
  ReadingSourceFilter _historySourceFilter = ReadingSourceFilter.all;
  int _totalStoredCount = 0;
  String? _historyError;

  bool _isInitialized = false;
  bool _isDemoMode = true;
  bool _isMonitoringPaused = false;
  bool _isLoadingHistory = false;
  bool _disposed = false;
  String _userName = AppConfig.defaultUserName;
  String _studyProfileId = AppConfig.defaultStudyProfileId;
  MicroGluThemeStyle _themeStyle = MicroGluThemeStyle.clinicalWhite;
  int? _latestBatteryFromPayload;
  int _packetCount = 0;
  int _parseErrorCount = 0;
  int _storageErrorCount = 0;
  DateTime? _lastPacketReceivedAt;
  int _staleTimeoutSeconds = AppConfig.defaultStaleDataTimeoutSeconds;
  int? _lastNotifiedElapsedSeconds;
  BleConnectionStatus _lastBleStatus = BleConnectionStatus.disconnected;

  double _lowerThreshold = AppConfig.defaultLowerThreshold;
  double _upperThreshold = AppConfig.defaultUpperThreshold;
  bool _thresholdAlertsEnabled = true;
  ThresholdAlertLevel _thresholdAlertLevel = ThresholdAlertLevel.normal;
  ThresholdAlertLevel _lastTriggeredThresholdAlert = ThresholdAlertLevel.normal;
  int _thresholdAlertEventId = 0;
  AlertEvent? _activeAlertEvent;
  bool _alertAcknowledged = false;
  bool _lastAlertReadingWasCalibrated = false;
  double? _lastAlertValue;
  String _lastAlertUnit = AppConfig.defaultRawUnit;

  SensorReadingInterval _readingInterval =
      AppConfig.defaultSensorReadingInterval;
  IntervalSyncStatus _intervalSyncStatus = IntervalSyncStatus.notConnected;
  int? _confirmedEsp32IntervalSeconds;
  DateTime? _lastIntervalSyncedAt;
  String _lastIntervalSyncMessage =
      'Connect ESP32 to synchronize reading interval';

  DateTime? _nextScheduledReadingAt;
  DateTime? _lastOfficialHardwareReadingAt;
  DateTime? _nextBleMeasurementDueAt;
  DateTime? _lastBleMeasurementAcceptedAt;
  SensorReading? _latestBufferedHardwarePacket;
  DateTime? _lastRecordedMissedSlotAt;
  int? _lastDisplayedCountdownSec;
  bool _isFlushingBleSummary = false;
  bool _isFlushingOldSummary = false;

  /// Whether initial database and preferences loading has finished.
  bool get isInitialized => _isInitialized;

  /// Whether Old Data sample playback mode is enabled.
  bool get isOldDataMode => _isDemoMode;

  /// Alias kept for existing callers/tests.
  bool get isDemoMode => _isDemoMode;

  /// Whether Old Data periodic sample playback is actively emitting.
  bool get isOldDataGenerating =>
      !_isMonitoringPaused && _sensorDataService.isOldDataRunning;

  /// Selected data scope displayed on the Dashboard statistics & chart.
  ReadingSourceFilter get dashboardScope => _dashboardScope;

  /// Latest reading matching [dashboardScope], or `null` if none recorded.
  SensorReading? get scopedLatestReading {
    final list = scopedReadings;
    if (list.isEmpty) return null;
    return list.first;
  }

  /// Recent readings matching [dashboardScope] (newest-first, up to 500).
  List<SensorReading> get scopedReadings => _allRecentReadings
      .where(
        (r) => DatabaseService.matchesFilter(r, sourceFilter: _dashboardScope),
      )
      .toList(growable: false);

  /// Highest, Lowest, Average, and count specifically for [dashboardScope].
  ReadingSummaryStats get scopedSummary => _scopedSummary;

  /// Persisted alert history events (newest-first).
  List<AlertEvent> get alertHistory => _alertHistory;

  /// Currently active threshold alert event, if any.
  AlertEvent? get activeAlertEvent => _activeAlertEvent;

  /// Whether the acoustic alert is currently playing.
  bool get isAlarmPlaying => _alarmSoundService.isPlaying;

  /// Whether the currently displayed threshold alert has been acknowledged.
  bool get isAlertAcknowledged => _alertAcknowledged;

  /// Headline required by Reading Range & Alert status indicator.
  String get alertStatusHeadline {
    return switch (_thresholdAlertLevel) {
      ThresholdAlertLevel.high => 'HIGH READING DETECTED',
      ThresholdAlertLevel.low => 'LOW READING DETECTED',
      ThresholdAlertLevel.normal => 'READING WITHIN CONFIGURED RANGE',
    };
  }

  /// Active reading unit displayed across dashboard, alerts, and limits.
  String get activeDisplayUnit =>
      latestReading?.unit ??
      scopedLatestReading?.unit ??
      AppConfig.defaultRawUnit;

  /// Fixed 1-minute (`60 s`) sensor measurement cadence (or dev test override).
  Duration get sensorMeasurementInterval =>
      _measurementIntervalOverride ?? AppConfig.fixedSensorMeasurementInterval;

  /// Selected configurable database storage interval (`30 min` .. `2 hrs`).
  SensorReadingInterval get readingInterval => _readingInterval;

  /// Alias clarifying the user-selectable option controls DB storage frequency.
  SensorReadingInterval get storageIntervalSetting => _readingInterval;

  /// Synchronization status between Settings and the connected ESP32.
  IntervalSyncStatus get intervalSyncStatus => _intervalSyncStatus;

  /// Last interval confirmed by the connected ESP32 (seconds), if any.
  int? get confirmedEsp32IntervalSeconds => _confirmedEsp32IntervalSeconds;

  /// Timestamp of the last ESP32 interval confirmation.
  DateTime? get lastIntervalSyncedAt => _lastIntervalSyncedAt;

  /// Human-readable status of the remote ESP32 interval sync.
  String get lastIntervalSyncMessage => _lastIntervalSyncMessage;

  /// Effective configured database storage interval (`30m`, `1h`, `1h30m`, or `2h`).
  Duration get storageInterval =>
      _storageIntervalOverride ?? _readingInterval.duration;

  /// Backward-compatible alias for [storageInterval].
  Duration get hourlyInterval => storageInterval;

  /// In-memory accumulator for 1-minute `BLE HARDWARE` readings awaiting storage.
  IntervalAccumulator get bleAccumulator => _bleAccumulator;

  /// In-memory accumulator for 1-minute `OLD DATA` readings awaiting storage.
  IntervalAccumulator get oldDataAccumulator => _oldDataAccumulator;

  /// Currently relevant in-memory interval summary buffer.
  IntervalAccumulator get activeAccumulator =>
      _bleProvider.isConnected ? _bleAccumulator : _oldDataAccumulator;

  /// Timestamp when the next 1-minute BLE measurement is expected.
  DateTime? get nextBleMeasurementDueAt => _nextBleMeasurementDueAt;

  /// Timestamp when the next BLE database summary save is scheduled.
  DateTime? get nextScheduledReadingAt => _nextScheduledReadingAt;

  /// Timestamp when the next OLD DATA database summary save is scheduled.
  DateTime? get nextOldDataStorageSaveAt => _oldDataAccumulator.nextSaveAt;

  /// Timestamp of the most recent persisted official 1-hour BLE reading.
  DateTime? get lastOfficialHardwareReadingAt => _lastOfficialHardwareReadingAt;

  /// Latest persisted official scheduled `BLE HARDWARE` reading, if any.
  SensorReading? get lastOfficialHardwareReading {
    for (final r in _allRecentReadings) {
      if (r.isBleHardware) return r;
    }
    return null;
  }

  /// Latest persisted `BLE HARDWARE` reading (alias for Dashboard).
  SensorReading? get lastBleHardwareReading => lastOfficialHardwareReading;

  /// Latest persisted `OLD DATA` simulated reading, if any.
  SensorReading? get lastOldDataReading {
    for (final r in _allRecentReadings) {
      if (r.isOldData) return r;
    }
    return null;
  }

  /// Next scheduled `OLD DATA` generation timestamp, if active.
  DateTime? get nextOldDataScheduledAt =>
      _sensorDataService.nextOldDataScheduledAt;

  /// Latest unpersisted BLE packet observed on the wire between hourly ticks.
  SensorReading? get latestBufferedHardwarePacket => _latestBufferedHardwarePacket;

  /// Recorded missed 1-hour hardware collection intervals while disconnected.
  List<MissedIntervalRecord> get missedIntervals => _missedIntervals;

  /// Remaining time until the next scheduled 1-hour BLE reading (`null` if no
  /// hardware schedule is active yet).
  Duration? get timeUntilNextScheduledReading {
    final next = _nextScheduledReadingAt;
    if (next == null) return null;
    final diff = next.difference(_now());
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Formatted countdown string (`HH:mm:ss` or `mm:ss`) for the UI.
  String get formattedCountdown {
    if (!_bleProvider.isConnected) return 'DEVICE DISCONNECTED';
    final rem = timeUntilNextScheduledReading;
    if (rem == null) return '--:--';
    final totalSec = rem.inSeconds;
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '${h.toString().padLeft(2, '0')}:$mm:$ss' : '$mm:$ss';
  }

  /// Whether live UI telemetry monitoring is paused by the user.
  bool get isMonitoringPaused => _isMonitoringPaused;

  /// Whether live monitoring is actively capturing incoming data.
  bool get isMonitoringActive =>
      !_isMonitoringPaused && (_isDemoMode || _bleProvider.isConnected);

  /// Whether history records are currently being queried.
  bool get isLoadingHistory => _isLoadingHistory;

  /// Last history query error message, if any.
  String? get historyError => _historyError;

  /// Active visual theme preset.
  MicroGluThemeStyle get themeStyle => _themeStyle;

  /// Bounded live readings list ordered oldest-to-newest for real-time charts.
  List<SensorReading> get liveReadings => List.unmodifiable(_liveReadings);

  /// Most recent reading in the active session, or `null` if none yet.
  SensorReading? get latestReading =>
      _liveReadings.isEmpty ? null : _liveReadings.last;

  /// Today's aggregated summary metrics (prefers hardware readings when
  /// available, or today's simulated demo metrics when in demo mode).
  ReadingSummaryStats get todaySummary => _todaySummary;

  /// Persisted readings matching the active history filters (newest-first).
  List<SensorReading> get historyReadings => _historyReadings;

  /// Active single date filter if start == end, otherwise start date (`null` = all).
  DateTime? get historyFilterDate => _historyStartDate;

  /// Active range start date filter (`null` means no lower bound).
  DateTime? get historyStartDate => _historyStartDate;

  /// Active range end date filter (`null` means no upper bound).
  DateTime? get historyEndDate => _historyEndDate;

  /// Active data-source filter (`all`, `hardwareOnly`, or `simulatedOnly`).
  ReadingSourceFilter get historySourceFilter => _historySourceFilter;

  /// Total persisted reading count across the SQLite database.
  int get totalStoredCount => _totalStoredCount;

  /// Current user profile display name.
  String get userName => _userName;

  /// Optional study / researcher / subject tag in user profile settings.
  String get studyProfileId => _studyProfileId;

  /// Recent reception/JSON/database errors (newest-first, capped at 25).
  List<ReceptionErrorEntry> get receptionErrors =>
      List.unmodifiable(_receptionErrors);

  /// Total valid packets received in the current session.
  int get packetCount => _packetCount;

  /// Total JSON parsing or BLE framing errors recorded in this session.
  int get parseErrorCount => _parseErrorCount;

  /// Total local SQLite persistence errors recorded in this session.
  int get storageErrorCount => _storageErrorCount;

  /// Combined parsing and storage error count recorded in this session.
  int get errorCount => _parseErrorCount + _storageErrorCount;

  /// Current buffered byte length awaiting complete JSON framing.
  int get bufferedByteCount => _sensorDataService.bufferedByteCount;

  /// Battery percentage ONLY if provided by GATT Battery Service or payload.
  int? get hardwareBatteryPercent =>
      _bleProvider.batteryPercent ?? _latestBatteryFromPayload;

  /// Exact local timestamp when the latest packet was received in this session.
  ///
  /// Tracked separately from `SensorReading.timestamp` so stale readings are
  /// never disguised as freshly received packets.
  DateTime? get lastPacketReceivedAt => _lastPacketReceivedAt;

  /// Measured average interval between recent live packets (`null` until >=2).
  Duration? get measuredSamplingInterval {
    if (_recentRxTimes.length < 2) return null;
    final spanMs = _recentRxTimes.last
        .difference(_recentRxTimes.first)
        .inMilliseconds;
    if (spanMs <= 0) return null;
    final avgMs = (spanMs / (_recentRxTimes.length - 1)).round();
    return Duration(milliseconds: avgMs);
  }

  /// Configurable threshold (in seconds) before live data is considered stale.
  int get staleTimeoutSeconds => _staleTimeoutSeconds;

  /// Elapsed duration since the most recent packet was received, if any.
  Duration? get timeSinceLastPacket {
    final receivedAt = _lastPacketReceivedAt;
    if (receivedAt == null) return null;
    final diff = _now().difference(receivedAt);
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Elapsed whole seconds since the last packet arrived (`null` if none yet).
  int? get secondsSinceLastPacket => timeSinceLastPacket?.inSeconds;

  /// How long after the expected 1-minute BLE measurement deadline before
  /// flagging stale/overdue data (accounts for communication delay).
  Duration get bleOverdueDelayDuration {
    final next = _nextBleMeasurementDueAt ?? _nextScheduledReadingAt;
    if (!_bleProvider.isConnected || next == null) return Duration.zero;
    final graceDeadline = next.add(
      const Duration(seconds: AppConfig.scheduledCommunicationGraceSeconds),
    );
    final now = _now();
    if (now.isBefore(graceDeadline)) return Duration.zero;
    return now.difference(next);
  }

  /// True when BLE hardware is connected and a 1-minute measurement missed
  /// both its scheduled time and communication grace delay.
  bool get isBleMeasurementOverdue =>
      _bleProvider.isConnected && bleOverdueDelayDuration > Duration.zero;

  /// Whether live sensor telemetry has gone stale.
  ///
  /// When BLE hardware is connected, flags stale ONLY if no 1-minute
  /// measurement arrives within `sensorMeasurementInterval + 30s` grace.
  /// When `OLD DATA` 1-minute live generation is running, checks the next
  /// expected 1-minute tick + `30s` grace.
  bool get isDataStale {
    if (_bleProvider.isConnected) {
      return isBleMeasurementOverdue;
    }
    if (_isDemoMode && isOldDataGenerating) {
      final nextOld = _sensorDataService.nextOldDataScheduledAt;
      if (nextOld != null) {
        final graceDeadline = nextOld.add(
          const Duration(seconds: AppConfig.scheduledCommunicationGraceSeconds),
        );
        return !_now().isBefore(graceDeadline);
      }
    }
    final elapsed = secondsSinceLastPacket;
    if (elapsed == null || latestReading == null) return false;
    return elapsed >= _staleTimeoutSeconds;
  }

  /// Configured lower alert threshold (sensor units unless calibrated).
  double get lowerThreshold => _lowerThreshold;

  /// Configured upper alert threshold (sensor units unless calibrated).
  double get upperThreshold => _upperThreshold;

  /// Whether threshold alerting is enabled.
  bool get thresholdAlertsEnabled => _thresholdAlertsEnabled;

  /// Current active threshold state (`normal`, `low`, or `high`).
  ThresholdAlertLevel get thresholdAlertLevel => _thresholdAlertLevel;

  /// Most recently fired out-of-range alert level.
  ThresholdAlertLevel get lastTriggeredThresholdAlert =>
      _lastTriggeredThresholdAlert;

  /// Incremented once per transition into an out-of-range alert state so
  /// notifications do not repeat for every consecutive packet.
  int get thresholdAlertEventId => _thresholdAlertEventId;

  /// Human-readable alert message respecting whether the signal is calibrated.
  String? get activeThresholdAlertMessage {
    if (_thresholdAlertLevel == ThresholdAlertLevel.normal) return null;
    return _formatThresholdAlertMessage(_thresholdAlertLevel);
  }

  /// Last triggered one-shot threshold notification message.
  String? get lastTriggeredThresholdAlertMessage {
    if (_lastTriggeredThresholdAlert == ThresholdAlertLevel.normal) return null;
    return _formatThresholdAlertMessage(_lastTriggeredThresholdAlert);
  }

  String _formatThresholdAlertMessage(ThresholdAlertLevel level) {
    final active = _activeAlertEvent;
    final val = active?.readingValue ?? _lastAlertValue;
    final unit = active?.unit ?? _lastAlertUnit;
    final ts = active?.timestamp;
    final timeSuffix = ts != null
        ? ' at ${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}:${ts.second.toString().padLeft(2, '0')}'
        : '';

    if (level == ThresholdAlertLevel.high) {
      final valStr = val != null
          ? ' (${val.toStringAsFixed(1)} > ${_upperThreshold.toStringAsFixed(1)} $unit$timeSuffix)'
          : '';
      return _lastAlertReadingWasCalibrated
          ? 'HIGH READING DETECTED$valStr'
          : 'HIGH READING DETECTED$valStr • Uncalibrated sensor range alert';
    }
    if (level == ThresholdAlertLevel.low) {
      final valStr = val != null
          ? ' (${val.toStringAsFixed(1)} < ${_lowerThreshold.toStringAsFixed(1)} $unit$timeSuffix)'
          : '';
      return _lastAlertReadingWasCalibrated
          ? 'LOW READING DETECTED$valStr'
          : 'LOW READING DETECTED$valStr • Uncalibrated sensor range alert';
    }
    return 'READING WITHIN CONFIGURED RANGE';
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Initializes SQLite, loads saved preferences, and starts demo mode if
  /// enabled.
  Future<void> initialize() async {
    if (_isInitialized || _disposed) return;

    await _databaseService.initialize();
    _preferences ??= await SharedPreferences.getInstance();
    if (_disposed) return;

    _userName =
        _preferences?.getString(_prefUserNameKey) ?? AppConfig.defaultUserName;
    final savedStudyId = _preferences?.getString(_prefStudyIdKey);
    _studyProfileId = (savedStudyId == null ||
            savedStudyId.trim().isEmpty ||
            savedStudyId.contains('Submodule'))
        ? AppConfig.defaultStudyProfileId
        : savedStudyId;
    _isDemoMode = _preferences?.getBool(_prefDemoModeKey) ?? true;

    final savedLower =
        _preferences?.getDouble(_prefLowerThresholdKey) ??
        AppConfig.defaultLowerThreshold;
    final savedUpper =
        _preferences?.getDouble(_prefUpperThresholdKey) ??
        AppConfig.defaultUpperThreshold;
    if (savedLower < savedUpper &&
        savedLower >= AppConfig.minConfigurableThreshold &&
        savedUpper <= AppConfig.maxConfigurableThreshold) {
      _lowerThreshold = savedLower;
      _upperThreshold = savedUpper;
    }
    _thresholdAlertsEnabled =
        _preferences?.getBool(_prefThresholdAlertsEnabledKey) ?? true;

    final savedThemeName = _preferences?.getString(_prefThemeStyleKey);
    if (savedThemeName != null) {
      for (final candidate in MicroGluThemeStyle.values) {
        if (candidate.name == savedThemeName) {
          _themeStyle = candidate;
          break;
        }
      }
    }

    final savedTimeout = _preferences?.getInt(_prefStaleTimeoutKey) ??
        AppConfig.defaultStaleDataTimeoutSeconds;
    _staleTimeoutSeconds = savedTimeout.clamp(
      AppConfig.minStaleDataTimeoutSeconds,
      AppConfig.maxStaleDataTimeoutSeconds,
    );

    final savedIntervalSec = _preferences?.getInt(_prefReadingIntervalSecKey);
    _readingInterval = SensorReadingInterval.fromSeconds(savedIntervalSec);
    _lastIntervalSyncMessage =
        'Live Monitoring: Fixed 3 min • History Storage: ${_readingInterval.label} (${_readingInterval.seconds}s)';

    final restoredBleSettings = RuntimeBleSettings(
      targetDeviceName:
          _preferences?.getString(_prefTargetDeviceNameKey) ??
          BleConfig.expectedDeviceName,
      serviceUuid:
          _preferences?.getString(_prefServiceUuidKey) ??
          BleConfig.defaultServiceUuid,
      characteristicUuid:
          _preferences?.getString(_prefCharUuidKey) ??
          BleConfig.defaultCharacteristicUuid,
      autoReconnect: _preferences?.getBool(_prefAutoReconnectKey) ?? true,
      filterTargetInScan: _preferences?.getBool(_prefFilterTargetKey) ?? false,
    );
    _bleProvider.updateBleSettings(restoredBleSettings);

    final nextMs = _preferences?.getInt(_prefNextScheduledAtMsKey);
    if (nextMs != null) {
      _nextScheduledReadingAt = DateTime.fromMillisecondsSinceEpoch(nextMs);
    }
    final lastHwMs = _preferences?.getInt(_prefLastOfficialHwAtMsKey);
    if (lastHwMs != null) {
      _lastOfficialHardwareReadingAt =
          DateTime.fromMillisecondsSinceEpoch(lastHwMs);
    }
    _bleAccumulator.restoreFromJsonString(
      _preferences?.getString(_prefBlePendingWindowJsonKey),
    );
    _oldDataAccumulator.restoreFromJsonString(
      _preferences?.getString(_prefOldDataPendingWindowJsonKey),
    );

    if (_preferences?.getBool(_prefLegacy2sCleanedKey) != true) {
      await _databaseService.purgeLegacyRapidOldData(
        minSpacing: const Duration(minutes: 5),
      );
      await _preferences?.setBool(_prefLegacy2sCleanedKey, true);
    }

    final nextOldMs = _preferences?.getInt(_prefNextOldDataAtMsKey);
    final savedNextOld = nextOldMs != null
        ? DateTime.fromMillisecondsSinceEpoch(nextOldMs)
        : null;
    final lastOldMs = _preferences?.getInt(_prefLastOldDataAtMsKey);
    final savedLastOld = lastOldMs != null
        ? DateTime.fromMillisecondsSinceEpoch(lastOldMs)
        : null;
    final nextOldSaveMs = _preferences?.getInt(_prefNextOldDataSaveAtMsKey);
    final savedNextOldSave = nextOldSaveMs != null
        ? DateTime.fromMillisecondsSinceEpoch(nextOldSaveMs)
        : _oldDataAccumulator.nextSaveAt;

    await refreshHistoryAndSummary();
    if (_disposed) return;

    // Safely finalize any completed storage intervals across app restarts
    // (preserving partial valid samples collected before restart).
    final bootNow = _now();
    if (_oldDataAccumulator.sampleCount > 0 &&
        savedNextOldSave != null &&
        !bootNow.isBefore(savedNextOldSave)) {
      await _flushOldDataSummaryToDatabase(savedAt: savedNextOldSave);
    }

    await evaluateScheduledCollectionTick();
    _ensureCountdownTimerRunning();

    if (_isDemoMode && !_bleProvider.isConnected) {
      final now = _now();
      final nextSave = (_oldDataAccumulator.nextSaveAt != null &&
              _oldDataAccumulator.nextSaveAt!.isAfter(now))
          ? _oldDataAccumulator.nextSaveAt!
          : ((savedNextOldSave != null && savedNextOldSave.isAfter(now))
              ? savedNextOldSave
              : now.add(storageInterval));
      _oldDataAccumulator.configureWindow(
        startedAt: _oldDataAccumulator.windowStartedAt ?? now,
        nextSaveAt: nextSave,
      );
      final shouldEmitOnBoot = savedLastOld == null ||
          !now.difference(savedLastOld).isNegative &&
              now.difference(savedLastOld) >= sensorMeasurementInterval;
      _sensorDataService.startOldDataMode(
        interval: sensorMeasurementInterval,
        nextScheduledAt: savedNextOld,
        lastEmittedAt: savedLastOld,
        emitInitial: shouldEmitOnBoot,
      );
      await _persistOldDataSchedule();
    } else {
      _sensorDataService.updateOldDataInterval(sensorMeasurementInterval);
    }

    _isInitialized = true;
    _safeNotify();
  }

  void _recordLiveSample({
    required SensorReading reading,
    required DateTime rxTime,
  }) {
    _packetCount++;
    _lastPacketReceivedAt = rxTime;
    _lastNotifiedElapsedSeconds = 0;
    _recentRxTimes.add(rxTime);
    if (_recentRxTimes.length > 10) {
      _recentRxTimes.removeAt(0);
    }
    _ensureFreshnessTimerRunning();

    // Keep live buffer separated when switching source categories.
    if (_liveReadings.isNotEmpty &&
        _liveReadings.last.sourceTag != reading.sourceTag) {
      _liveReadings.clear();
      _recentRxTimes
        ..clear()
        ..add(rxTime);
    }
    _liveReadings.add(reading);
    while (_liveReadings.length > AppConfig.maxLiveChartPoints) {
      _liveReadings.removeAt(0);
    }

    if (reading.isBleHardware && reading.batteryPercent != null) {
      _latestBatteryFromPayload = reading.batteryPercent;
    } else if (!reading.isBleHardware) {
      _latestBatteryFromPayload = null;
    }

    unawaited(_evaluateThresholdsForNewReading(reading));
  }

  void _recordPersistedReadingInMemory(SensorReading persisted) {
    _allRecentReadings = <SensorReading>[
      persisted,
      ..._allRecentReadings
          .where((r) => persisted.id == null || r.id != persisted.id)
          .take(499),
    ];
    _recomputeScopedSummary();

    if (DatabaseService.matchesFilter(
      persisted,
      startDate: _historyStartDate,
      endDate: _historyEndDate,
      sourceFilter: _historySourceFilter,
    )) {
      _historyReadings = <SensorReading>[
        persisted,
        ..._historyReadings
            .where((r) => persisted.id == null || r.id != persisted.id)
            .take(499),
      ];
    }
    unawaited(_refreshCountsAndTodaySummary(notify: true));
  }

  void _bindStreams() {
    _readingSub = _sensorDataService.readingStream.listen((reading) {
      if (_disposed) return;
      if (_isMonitoringPaused && !reading.isManualEntry) return;
      final rxTime = _now();
      _recordLiveSample(reading: reading, rxTime: rxTime);
      _recordPersistedReadingInMemory(reading);
      if (reading.isOldData) {
        unawaited(_persistOldDataSchedule());
      }
      _safeNotify();
    });

    _oldDataLiveSub = _sensorDataService.oldDataLiveStream.listen((sample) {
      if (_disposed || _isMonitoringPaused || !_isDemoMode || _bleProvider.isConnected) {
        return;
      }
      _recordLiveSample(reading: sample, rxTime: sample.timestamp);
      if (_oldDataAccumulator.nextSaveAt == null) {
        _oldDataAccumulator.configureWindow(
          startedAt: sample.timestamp,
          nextSaveAt: sample.timestamp.add(storageInterval),
        );
      }
      _oldDataAccumulator.addSample(sample);
      unawaited(_persistOldDataSchedule());
      if (!sample.timestamp.isBefore(_oldDataAccumulator.nextSaveAt!)) {
        unawaited(_flushOldDataSummaryToDatabase(savedAt: sample.timestamp));
      } else {
        _safeNotify();
      }
    });

    _diagnosticSub = _sensorDataService.diagnosticStream.listen((event) {
      if (_disposed) return;
      if (event.category == SensorDiagnosticCategory.storage) {
        _storageErrorCount++;
      } else {
        _parseErrorCount++;
      }
      _receptionErrors.insert(
        0,
        ReceptionErrorEntry(
          timestamp: _now(),
          message: event.message,
          category: event.category,
        ),
      );
      if (_receptionErrors.length > 25) {
        _receptionErrors.removeLast();
      }
      _safeNotify();
    });

    _bleBytesSub = _bleProvider.incomingBytesStream.listen((bytes) {
      if (_disposed || _isMonitoringPaused) return;
      // Leave Old Data playback cleanly if real hardware bytes arrive.
      if (_isDemoMode) {
        _isDemoMode = false;
        unawaited(_preferences?.setBool(_prefDemoModeKey, false));
        _sensorDataService.stopDemoMode();
        _liveReadings.clear();
        _recentRxTimes.clear();
        _lastPacketReceivedAt = null;
      }
      final device = _bleProvider.activeDevice;
      unawaited(
        _processIncomingBleHardwareBytes(
          bytes,
          deviceId: device?.remoteId ?? 'ESP32_BLE',
          deviceName: device?.displayName ?? BleConfig.expectedDeviceName,
          hardwareBatteryPercent: _bleProvider.batteryPercent,
          isAndroidTestPeripheral:
              device?.category == BleDeviceCategory.androidPhone,
        ),
      );
    });

    _bleListener = () {
      if (_disposed) return;
      final current = _bleProvider.status;
      if (current == BleConnectionStatus.connected &&
          _lastBleStatus != BleConnectionStatus.connected) {
        // Connected to real hardware: stop OLD DATA generator cleanly and
        // resume/start the 1-minute measurement + configurable storage schedule.
        if (_isDemoMode) {
          _isDemoMode = false;
          unawaited(_preferences?.setBool(_prefDemoModeKey, false));
        }
        _isMonitoringPaused = false;
        _sensorDataService.stopDemoMode();
        _sensorDataService.resetFramingBuffer();
        _liveReadings.clear();
        _recentRxTimes.clear();
        _lastPacketReceivedAt = null;
        _latestBatteryFromPayload = null;
        _latestBufferedHardwarePacket = null;
        unawaited(_onBleConnectedForHourlySchedule());
        _safeNotify();
      } else if (_lastBleStatus == BleConnectionStatus.connected &&
          current != BleConnectionStatus.connected) {
        // Never display old hardware readings as live or invent fake ones.
        _sensorDataService.resetFramingBuffer();
        _liveReadings.clear();
        _recentRxTimes.clear();
        _lastPacketReceivedAt = null;
        _latestBatteryFromPayload = null;
        _latestBufferedHardwarePacket = null;
        _nextBleMeasurementDueAt = null;
        _lastBleMeasurementAcceptedAt = null;
        _confirmedEsp32IntervalSeconds = null;
        _intervalSyncStatus = IntervalSyncStatus.notConnected;
        _lastIntervalSyncMessage =
            'Device disconnected — Live: Fixed 3 min • History Storage: ${_readingInterval.label}';
        unawaited(_persistHourlySchedule());
        if (_bleProvider.isUserInitiatedDisconnect) {
          unawaited(_backgroundService.stopScheduler());
        }
        unawaited(_clearActiveAlertState());
        _safeNotify();
      }
      _lastBleStatus = current;
    };
    _bleProvider.addListener(_bleListener!);
  }

  Future<void> _onBleConnectedForHourlySchedule() async {
    final now = _now();
    await _backgroundService.startForegroundMonitoring();
    _ensureCountdownTimerRunning();

    // Expect the next physical 1-minute measurement safely without triggering a duplicate.
    _nextBleMeasurementDueAt = now.add(sensorMeasurementInterval);

    if (_nextScheduledReadingAt == null) {
      _nextScheduledReadingAt = now.add(storageInterval);
      _bleAccumulator.configureWindow(
        startedAt: now,
        nextSaveAt: _nextScheduledReadingAt!,
      );
      await _persistHourlySchedule();
      await _backgroundService.scheduleNextAlarm(_nextScheduledReadingAt!);
    } else if (!now.isBefore(_nextScheduledReadingAt!)) {
      if (_bleAccumulator.sampleCount > 0) {
        await _flushBleSummaryToDatabase(savedAt: _nextScheduledReadingAt!);
      } else {
        await _recordMissedIntervalIfNeeded(
          _nextScheduledReadingAt!,
          reason:
              'DEVICE DISCONNECTED during scheduled storage interval — missing measurements (no fabricated data).',
        );
      }
      _nextScheduledReadingAt = now.add(storageInterval);
      _bleAccumulator.reset(
        nextWindowStart: now,
        nextSaveAt: _nextScheduledReadingAt!,
      );
      await _persistHourlySchedule();
      await _backgroundService.scheduleNextAlarm(_nextScheduledReadingAt!);
    } else {
      // Reconnected cleanly inside the active storage window: resume accumulator.
      _bleAccumulator.configureWindow(
        startedAt: _bleAccumulator.windowStartedAt ?? now,
        nextSaveAt: _nextScheduledReadingAt!,
      );
      await _backgroundService.scheduleNextAlarm(_nextScheduledReadingAt!);
    }

    await syncReadingIntervalWithEsp32();
    _safeNotify();
  }

  Future<void> _processIncomingBleHardwareBytes(
    List<int> bytes, {
    required String deviceId,
    required String deviceName,
    int? hardwareBatteryPercent,
    bool isAndroidTestPeripheral = false,
  }) async {
    final rxTime = _now();
    final batch = _sensorDataService.parseBleBytesDetailed(
      bytes,
      deviceId: deviceId,
      deviceName: deviceName,
      hardwareBatteryPercent: hardwareBatteryPercent,
      isAndroidTestPeripheral: isAndroidTestPeripheral,
      receivedAt: rxTime,
    );
    if (_disposed) return;

    if (batch.confirmedIntervalSeconds != null) {
      final ackSec = batch.confirmedIntervalSeconds!;
      _confirmedEsp32IntervalSeconds = ackSec;
      _lastIntervalSyncedAt = rxTime;
      if (ackSec == _readingInterval.seconds) {
        _intervalSyncStatus = IntervalSyncStatus.confirmed;
        _lastIntervalSyncMessage =
            'Live: Fixed 3 min (180s) • History Storage: ${_readingInterval.label} ($ackSec s) confirmed';
      } else {
        _intervalSyncStatus = IntervalSyncStatus.confirmed;
        _lastIntervalSyncMessage =
            'Live: Fixed 3 min (180s) • History Storage: ${_readingInterval.label}';
      }
      _safeNotify();
    }

    if (batch.readings.isEmpty) {
      // Ordinary heartbeats or interval acks never create readings or alerts.
      return;
    }

    final measInterval = sensorMeasurementInterval;
    final minMeasurementGap = measInterval > const Duration(seconds: 20)
        ? measInterval - const Duration(seconds: 10)
        : (measInterval > const Duration(seconds: 2)
            ? measInterval - const Duration(seconds: 1)
            : Duration.zero);

    final storageDriftTolerance =
        storageInterval >= const Duration(minutes: 5)
            ? const Duration(seconds: 10)
            : Duration.zero;

    for (final rawReading in batch.readings) {
      final eventNow = _now();
      if (_lastBleMeasurementAcceptedAt != null &&
          eventNow.difference(_lastBleMeasurementAcceptedAt!) < minMeasurementGap) {
        // Guard against accidental sub-minute duplicate bursts.
        continue;
      }
      _lastBleMeasurementAcceptedAt = eventNow;

      final candidate = rawReading.copyWith(timestamp: eventNow);
      _latestBufferedHardwarePacket = candidate;
      _nextBleMeasurementDueAt = eventNow.add(measInterval);

      _nextScheduledReadingAt ??= eventNow.add(storageInterval);
      _bleAccumulator.configureWindow(
        startedAt: eventNow,
        nextSaveAt: _nextScheduledReadingAt!,
      );
      _bleAccumulator.addSample(candidate);

      // Immediately update Live Monitoring, live chart & High/Low alerts
      // WITHOUT waiting for the Database Storage Interval.
      _recordLiveSample(reading: candidate, rxTime: eventNow);

      final effectiveStorageDue = _nextScheduledReadingAt!.subtract(
        storageDriftTolerance,
      );
      if (!eventNow.isBefore(effectiveStorageDue)) {
        await _flushBleSummaryToDatabase(savedAt: eventNow);
      } else {
        await _persistHourlySchedule();
        _safeNotify();
      }
    }
  }

  Future<void> _flushBleSummaryToDatabase({required DateTime savedAt}) async {
    if (_disposed || _isFlushingBleSummary) return;
    _isFlushingBleSummary = true;
    try {
      final summary = _bleAccumulator.buildSummaryRecord(
        storageIntervalSeconds: storageInterval.inSeconds,
        savedAt: savedAt,
      );
      final nextSave = savedAt.add(storageInterval);
      _nextScheduledReadingAt = nextSave;
      _bleAccumulator.reset(nextWindowStart: savedAt, nextSaveAt: nextSave);

      if (summary != null) {
        _lastOfficialHardwareReadingAt = savedAt;
        final stored = await _sensorDataService.persistIntervalSummary(summary);
        if (stored != null && !_disposed) {
          _recordPersistedReadingInMemory(stored);
        }
      }
      await _persistHourlySchedule();
      if (_bleProvider.isConnected) {
        await _backgroundService.scheduleNextAlarm(nextSave);
      }
      _safeNotify();
    } finally {
      _isFlushingBleSummary = false;
    }
  }

  Future<void> _flushOldDataSummaryToDatabase({required DateTime savedAt}) async {
    if (_disposed || _isFlushingOldSummary) return;
    _isFlushingOldSummary = true;
    try {
      final summary = _oldDataAccumulator.buildSummaryRecord(
        storageIntervalSeconds: storageInterval.inSeconds,
        savedAt: savedAt,
      );
      final nextSave = savedAt.add(storageInterval);
      _oldDataAccumulator.reset(nextWindowStart: savedAt, nextSaveAt: nextSave);

      if (summary != null) {
        final stored = await _sensorDataService.persistIntervalSummary(summary);
        if (stored != null && !_disposed) {
          _recordPersistedReadingInMemory(stored);
        }
      }
      await _persistOldDataSchedule();
      _safeNotify();
    } finally {
      _isFlushingOldSummary = false;
    }
  }

  Future<void> _persistHourlySchedule() async {
    if (_nextScheduledReadingAt != null) {
      await _preferences?.setInt(
        _prefNextScheduledAtMsKey,
        _nextScheduledReadingAt!.millisecondsSinceEpoch,
      );
    } else {
      await _preferences?.remove(_prefNextScheduledAtMsKey);
    }
    if (_lastOfficialHardwareReadingAt != null) {
      await _preferences?.setInt(
        _prefLastOfficialHwAtMsKey,
        _lastOfficialHardwareReadingAt!.millisecondsSinceEpoch,
      );
    } else {
      await _preferences?.remove(_prefLastOfficialHwAtMsKey);
    }
    if (_bleAccumulator.sampleCount > 0 || _bleAccumulator.nextSaveAt != null) {
      await _preferences?.setString(
        _prefBlePendingWindowJsonKey,
        _bleAccumulator.toJsonString(),
      );
    } else {
      await _preferences?.remove(_prefBlePendingWindowJsonKey);
    }
  }

  Future<void> _persistOldDataSchedule() async {
    final nextOld = _sensorDataService.nextOldDataScheduledAt;
    if (nextOld != null) {
      await _preferences?.setInt(
        _prefNextOldDataAtMsKey,
        nextOld.millisecondsSinceEpoch,
      );
    } else {
      await _preferences?.remove(_prefNextOldDataAtMsKey);
    }
    final lastOld = _sensorDataService.lastOldDataEmittedAt;
    if (lastOld != null) {
      await _preferences?.setInt(
        _prefLastOldDataAtMsKey,
        lastOld.millisecondsSinceEpoch,
      );
    } else {
      await _preferences?.remove(_prefLastOldDataAtMsKey);
    }
    final nextOldSave = _oldDataAccumulator.nextSaveAt;
    if (nextOldSave != null) {
      await _preferences?.setInt(
        _prefNextOldDataSaveAtMsKey,
        nextOldSave.millisecondsSinceEpoch,
      );
    } else {
      await _preferences?.remove(_prefNextOldDataSaveAtMsKey);
    }
    if (_oldDataAccumulator.sampleCount > 0 ||
        _oldDataAccumulator.nextSaveAt != null) {
      await _preferences?.setString(
        _prefOldDataPendingWindowJsonKey,
        _oldDataAccumulator.toJsonString(),
      );
    } else {
      await _preferences?.remove(_prefOldDataPendingWindowJsonKey);
    }
  }

  void _ensureCountdownTimerRunning() {
    if (_disposed || (_countdownTimer?.isActive ?? false)) return;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(evaluateScheduledCollectionTick());
    });
  }

  /// Invoked every second (and on app resume or Android AlarmManager wakeup)
  /// to evaluate 1-minute live OLD DATA emission, storage-interval summary
  /// saves, and missing BLE measurement tracking.
  Future<void> evaluateScheduledCollectionTick() async {
    if (_disposed) return;

    final now = _now();

    if (_isDemoMode &&
        !_bleProvider.isConnected &&
        _sensorDataService.isOldDataRunning) {
      final emitted = await _sensorDataService.evaluateOldDataScheduleTick();
      if (emitted) {
        await _persistOldDataSchedule();
      }
      final nextOldSave = _oldDataAccumulator.nextSaveAt;
      if (nextOldSave != null && !now.isBefore(nextOldSave)) {
        if (_oldDataAccumulator.sampleCount > 0) {
          await _flushOldDataSummaryToDatabase(savedAt: now);
        } else {
          final elapsedUs = now.difference(nextOldSave).inMicroseconds;
          final steps = (elapsedUs ~/ storageInterval.inMicroseconds) + 1;
          _oldDataAccumulator.rescheduleSaveAt(
            nextOldSave.add(
              Duration(microseconds: storageInterval.inMicroseconds * steps),
            ),
          );
          await _persistOldDataSchedule();
        }
      }
    }

    if (_bleProvider.isConnected && _nextBleMeasurementDueAt != null) {
      final measGrace = _nextBleMeasurementDueAt!.add(
        const Duration(seconds: AppConfig.scheduledCommunicationGraceSeconds),
      );
      if (!now.isBefore(measGrace)) {
        final missedElapsedUs =
            now.difference(_nextBleMeasurementDueAt!).inMicroseconds;
        final missedSteps =
            (missedElapsedUs ~/ sensorMeasurementInterval.inMicroseconds) + 1;
        _bleAccumulator.markMissedSamples(missedSteps);
        _nextBleMeasurementDueAt = _nextBleMeasurementDueAt!.add(
          Duration(
            microseconds:
                sensorMeasurementInterval.inMicroseconds * missedSteps,
          ),
        );
        _safeNotify();
      }
    }

    final next = _nextScheduledReadingAt;
    if (next == null) return;

    if (!now.isBefore(next)) {
      if (!_bleProvider.isConnected) {
        if (_bleAccumulator.sampleCount > 0) {
          await _flushBleSummaryToDatabase(savedAt: now);
        } else {
          await _recordMissedIntervalIfNeeded(
            next,
            reason:
                'DEVICE DISCONNECTED during ${_readingInterval.shortLabel} storage interval — missing measurements (no fabricated data).',
          );
          final elapsedUs = now.difference(next).inMicroseconds;
          final steps = (elapsedUs ~/ storageInterval.inMicroseconds) + 1;
          _nextScheduledReadingAt = next.add(
            Duration(microseconds: storageInterval.inMicroseconds * steps),
          );
          _bleAccumulator.rescheduleSaveAt(_nextScheduledReadingAt!);
          await _persistHourlySchedule();
          _safeNotify();
        }
        return;
      }

      // Connected: wait a short grace delay for the final 1-minute sample at
      // the storage boundary before flushing valid samples or marking missed.
      final storageGrace = next.add(
        const Duration(seconds: AppConfig.scheduledCommunicationGraceSeconds),
      );
      if (!now.isBefore(storageGrace)) {
        if (_bleAccumulator.sampleCount > 0) {
          await _flushBleSummaryToDatabase(savedAt: now);
        } else {
          await _recordMissedIntervalIfNeeded(
            next,
            reason:
                'No valid 1-minute BLE measurements received during ${_readingInterval.shortLabel} storage interval.',
          );
          final elapsedUs = now.difference(next).inMicroseconds;
          final steps = (elapsedUs ~/ storageInterval.inMicroseconds) + 1;
          _nextScheduledReadingAt = next.add(
            Duration(microseconds: storageInterval.inMicroseconds * steps),
          );
          _bleAccumulator.rescheduleSaveAt(_nextScheduledReadingAt!);
          await _persistHourlySchedule();
          _safeNotify();
        }
        return;
      }
    }

    final remainingSec = timeUntilNextScheduledReading?.inSeconds;
    if (remainingSec != _lastDisplayedCountdownSec) {
      _lastDisplayedCountdownSec = remainingSec;
      _safeNotify();
    }
  }

  /// Called when app returns from background or screen unlock.
  Future<void> onAppResumed() async {
    await evaluateScheduledCollectionTick();
    if (_bleProvider.isConnected && _nextScheduledReadingAt != null) {
      await _backgroundService.scheduleNextAlarm(_nextScheduledReadingAt!);
    }
  }

  /// Called when Android `AlarmManager` wakes the app for the 1-hour mark.
  void onAndroidHourlyWakeup() {
    unawaited(evaluateScheduledCollectionTick());
  }

  Future<void> _recordMissedIntervalIfNeeded(
    DateTime scheduledAt, {
    required String reason,
  }) async {
    if (_lastRecordedMissedSlotAt == scheduledAt) return;
    _lastRecordedMissedSlotAt = scheduledAt;
    final rec = await _databaseService.insertMissedInterval(
      MissedIntervalRecord(
        scheduledAt: scheduledAt,
        recordedAt: _now(),
        reason: reason,
      ),
    );
    _missedIntervals = <MissedIntervalRecord>[rec, ..._missedIntervals.take(99)];
    _safeNotify();
  }

  /// Clears stored missed interval history records.
  Future<void> clearMissedIntervals() async {
    await _databaseService.clearMissedIntervals();
    _missedIntervals = const <MissedIntervalRecord>[];
    _safeNotify();
  }

  void _ensureFreshnessTimerRunning() {
    if (_disposed || (_freshnessTimer?.isActive ?? false)) return;
    _freshnessTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      checkFreshness();
    });
  }

  /// Evaluates elapsed time since the latest packet and notifies listeners when
  /// second-level freshness or stale state changes.
  void checkFreshness() {
    if (_disposed || _lastPacketReceivedAt == null) return;
    final elapsed = secondsSinceLastPacket;
    if (elapsed != _lastNotifiedElapsedSeconds) {
      _lastNotifiedElapsedSeconds = elapsed;
      _safeNotify();
    }
  }

  /// Starts or resumes live telemetry monitoring on the active source using
  /// the configured synchronized [SensorReadingInterval].
  Future<void> startMonitoring() async {
    _isMonitoringPaused = false;
    if (!_bleProvider.isConnected && _isDemoMode) {
      final now = _now();
      _oldDataAccumulator.configureWindow(
        startedAt: now,
        nextSaveAt: _oldDataAccumulator.nextSaveAt ?? now.add(storageInterval),
      );
      _sensorDataService.startOldDataMode(
        interval: sensorMeasurementInterval,
        emitInitial: latestReading == null,
      );
      await _persistOldDataSchedule();
    }
    _safeNotify();
  }

  /// Pauses live monitoring stream capture (and stops Old Data timer if
  /// running) without clearing stored history.
  Future<void> stopMonitoring() async {
    _isMonitoringPaused = true;
    _sensorDataService.stopDemoMode();
    _safeNotify();
  }

  /// Starts or resumes Old Data sample playback (`OLD DATA`).
  Future<void> startOldData() async {
    await setDemoMode(true);
  }

  /// Pauses Old Data playback without removing previously stored old readings.
  Future<void> pauseOldData() async {
    await stopMonitoring();
  }

  /// Stops Old Data playback, resets the sample generator, and clears only
  /// `OLD DATA` records (preserving `MANUAL` and `BLE HARDWARE` records).
  Future<int> resetOldData() async {
    _sensorDataService.resetOldDataGenerator();
    _oldDataAccumulator.reset();
    await _persistOldDataSchedule();
    _isDemoMode = false;
    _isMonitoringPaused = false;
    await _preferences?.setBool(_prefDemoModeKey, false);
    final cleared = await clearHistory(sourceFilter: ReadingSourceFilter.oldData);
    await _clearActiveAlertState();
    _safeNotify();
    return cleared;
  }

  /// Removes only legacy sub-5-minute (e.g. 2-second) simulated `OLD DATA`
  /// entries while keeping `MANUAL`, `BLE HARDWARE`, and valid interval
  /// `OLD DATA` summary records intact.
  Future<int> clearLegacyRapidOldData({bool reseedIfPurged = true}) async {
    final removed = await _databaseService.purgeLegacyRapidOldData(
      minSpacing: const Duration(minutes: 5),
    );
    await _preferences?.setBool(_prefLegacy2sCleanedKey, true);
    if (removed > 0 && reseedIfPurged) {
      final anchor = _now();
      await _databaseService.replaceOldDataWithScheduledBaseline(
        interval: storageInterval,
        anchorTime: anchor,
        count: 12,
      );
      _sensorDataService.updateOldDataInterval(
        sensorMeasurementInterval,
        emitImmediate: false,
      );
      await _persistOldDataSchedule();
    }
    if (removed > 0) {
      await refreshHistoryAndSummary();
    }
    return removed;
  }

  /// Records a manual reading entry (`MANUAL`), saves it in reading history,
  /// updates the dashboard immediately, and evaluates configured limits.
  Future<SensorReading> addManualReading({
    required double value,
    required DateTime timestamp,
  }) async {
    final unit = activeDisplayUnit;
    final reading = await _sensorDataService.recordManualReading(
      value: value,
      timestamp: timestamp,
      unit: unit,
      isCalibrated: latestReading?.isCalibrated ?? false,
    );
    return reading;
  }

  /// Selects which data source scope feeds Dashboard aggregate metrics (`All`,
  /// `Old data`, `Manual readings`, or `BLE hardware readings`).
  void setDashboardScope(ReadingSourceFilter scope) {
    if (_dashboardScope == scope) return;
    _dashboardScope = scope;
    _recomputeScopedSummary();
    _safeNotify();
  }

  void _recomputeScopedSummary() {
    _scopedSummary = DatabaseService.summarizeReadings(scopedReadings);
  }

  /// Plays a sample high or low alert to verify audible + visual alarm UI
  /// without polluting sensor reading history.
  Future<void> triggerTestAlarm({bool high = true}) async {
    final level = high ? ThresholdAlertLevel.high : ThresholdAlertLevel.low;
    final sampleValue = high ? _upperThreshold + 15.0 : (_lowerThreshold - 15.0).clamp(0.0, _lowerThreshold);
    final limitValue = high ? _upperThreshold : _lowerThreshold;
    final event = await _databaseService.insertAlertEvent(
      AlertEvent(
        severity: high ? AlertSeverity.high : AlertSeverity.low,
        readingValue: sampleValue,
        limitValue: limitValue,
        unit: activeDisplayUnit,
        source: 'TEST ALARM',
        timestamp: _now(),
        acknowledged: false,
        isTest: true,
      ),
    );
    _alertHistory = <AlertEvent>[event, ..._alertHistory.take(199)];
    _thresholdAlertLevel = level;
    _lastTriggeredThresholdAlert = level;
    _activeAlertEvent = event;
    _alertAcknowledged = false;
    _lastAlertValue = sampleValue;
    _lastAlertUnit = activeDisplayUnit;
    _thresholdAlertEventId++;
    await _alarmSoundService.startAlarm(isHigh: high);
    _safeNotify();
  }

  /// Stops active alarm audio immediately while retaining the visible alert.
  Future<void> stopAlarm() async {
    await _alarmSoundService.stopAlarm();
    _safeNotify();
  }

  /// Stops alarm audio and marks the current alert event acknowledged.
  Future<void> acknowledgeAlert() async {
    await _alarmSoundService.stopAlarm();
    _alertAcknowledged = true;
    final active = _activeAlertEvent;
    if (active != null && active.id != null) {
      await _databaseService.acknowledgeAlertEvent(active.id!);
      _activeAlertEvent = active.copyWith(acknowledged: true);
      _alertHistory = _alertHistory
          .map((e) => e.id == active.id ? e.copyWith(acknowledged: true) : e)
          .toList(growable: false);
    }
    _safeNotify();
  }

  Future<void> _clearActiveAlertState() async {
    _thresholdAlertLevel = ThresholdAlertLevel.normal;
    _activeAlertEvent = null;
    _alertAcknowledged = false;
    await _alarmSoundService.stopAlarm();
  }

  /// Clears stored alert history records cleanly.
  Future<void> clearAlertHistory() async {
    await _databaseService.clearAlertEvents();
    _alertHistory = const <AlertEvent>[];
    _safeNotify();
  }

  /// Toggles Old Data simulation mode (never mixed with BLE hardware mode).
  Future<void> setDemoMode(bool enabled) async {
    if (_isDemoMode == enabled &&
        (_sensorDataService.isOldDataRunning == enabled) &&
        !_isMonitoringPaused) {
      return;
    }

    _isDemoMode = enabled;
    _isMonitoringPaused = false;
    await _preferences?.setBool(_prefDemoModeKey, enabled);

    if (enabled) {
      if (_bleProvider.isConnected) {
        await _bleProvider.disconnect();
      }
      _liveReadings.clear();
      _recentRxTimes.clear();
      _lastPacketReceivedAt = null;
      _latestBatteryFromPayload = null;
      await _clearActiveAlertState();
      final now = _now();
      _oldDataAccumulator.configureWindow(
        startedAt: now,
        nextSaveAt: _oldDataAccumulator.nextSaveAt ?? now.add(storageInterval),
      );
      _sensorDataService.startOldDataMode(
        interval: sensorMeasurementInterval,
        emitInitial: true,
      );
      await _persistOldDataSchedule();
    } else {
      _sensorDataService.stopOldDataMode();
      _liveReadings.clear();
      _recentRxTimes.clear();
      _lastPacketReceivedAt = null;
      await _clearActiveAlertState();
    }

    await refreshHistoryAndSummary();
    _safeNotify();
  }

  /// Updates the configurable stale-data timeout threshold (clamped to valid
  /// bounds) and persists it locally.
  Future<void> updateStaleTimeoutSeconds(int seconds) async {
    final clamped = seconds.clamp(
      AppConfig.minStaleDataTimeoutSeconds,
      AppConfig.maxStaleDataTimeoutSeconds,
    );
    _staleTimeoutSeconds = clamped;
    await _preferences?.setInt(_prefStaleTimeoutKey, clamped);
    _safeNotify();
  }

  /// Updates the user-selectable **Database Storage Interval** (`30 min`,
  /// `1 hr`, `1 hr 30 min`, or `2 hrs`) WITHOUT changing the fixed 1-minute
  /// (`60 s`) sensor measurement cadence.
  Future<bool> updateReadingInterval(SensorReadingInterval nextInterval) async {
    _readingInterval = nextInterval;
    await _preferences?.setInt(
      _prefReadingIntervalSecKey,
      nextInterval.seconds,
    );

    final now = _now();
    // Update the OLD DATA DB storage boundary cleanly while preserving the
    // 1-minute simulated measurement cadence and any valid buffered samples.
    final oldStart = _oldDataAccumulator.windowStartedAt ?? now;
    final candidateOldSave = oldStart.add(storageInterval);
    _oldDataAccumulator.configureWindow(
      startedAt: oldStart,
      nextSaveAt: candidateOldSave.isAfter(now)
          ? candidateOldSave
          : now.add(storageInterval),
    );
    if (_oldDataAccumulator.sampleCount > 0 && !now.isBefore(candidateOldSave)) {
      await _flushOldDataSummaryToDatabase(savedAt: now);
    } else {
      await _persistOldDataSchedule();
    }

    if (_bleProvider.isConnected) {
      final bleStart = _bleAccumulator.windowStartedAt ?? now;
      final candidateBleSave = bleStart.add(storageInterval);
      if (_bleAccumulator.sampleCount > 0 && !now.isBefore(candidateBleSave)) {
        await _flushBleSummaryToDatabase(savedAt: now);
      } else {
        _nextScheduledReadingAt = candidateBleSave.isAfter(now)
            ? candidateBleSave
            : now.add(storageInterval);
        _bleAccumulator.rescheduleSaveAt(_nextScheduledReadingAt!);
        await _persistHourlySchedule();
        await _backgroundService.scheduleNextAlarm(_nextScheduledReadingAt!);
      }
      return syncReadingIntervalWithEsp32();
    }

    _nextScheduledReadingAt = (_bleAccumulator.windowStartedAt ?? now).add(
      storageInterval,
    );
    await _persistHourlySchedule();
    _intervalSyncStatus = IntervalSyncStatus.notConnected;
    _lastIntervalSyncMessage =
        'History Storage: ${nextInterval.label} (${nextInterval.seconds}s) • Live Monitoring stays Fixed 3 min (180s).';
    _safeNotify();
    return false;
  }

  /// Sends the host's [storageIntervalSetting] preference to the connected
  /// ESP32 if writable (`{"cmd":"set_interval","interval_seconds":...}`) while
  /// keeping physical ESP32 sensor measurement fixed at 3 minutes (`180s`).
  Future<bool> syncReadingIntervalWithEsp32() async {
    if (!_bleProvider.isConnected) {
      _intervalSyncStatus = IntervalSyncStatus.notConnected;
      _lastIntervalSyncMessage =
          'ESP32 disconnected — History Storage: ${_readingInterval.label} • Live: Fixed 3 min';
      _safeNotify();
      return false;
    }

    final caps = _bleProvider.capabilities;
    if (!caps.supportsWrite && !caps.supportsWriteWithoutResponse) {
      _intervalSyncStatus = IntervalSyncStatus.confirmed;
      _lastIntervalSyncMessage =
          'Live Monitoring: Fixed 3 min (180s) • History Storage: ${_readingInterval.label} (local)';
      _safeNotify();
      return true;
    }

    _intervalSyncStatus = IntervalSyncStatus.syncing;
    _lastIntervalSyncMessage =
        'Sharing storage interval (${_readingInterval.label}) with ESP32...';
    _safeNotify();

    final cmd = BleConfig.formatSetIntervalCommand(_readingInterval.seconds);
    final ok = await _bleProvider.writeCommand(
      cmd,
      withResponse: caps.supportsWrite,
    );
    if (_disposed) return false;

    if (!ok) {
      _intervalSyncStatus = IntervalSyncStatus.unsupportedOrFailed;
      _lastIntervalSyncMessage =
          'Failed writing interval preference to ESP32 (${_bleProvider.errorMessage ?? 'write error'}).';
      _safeNotify();
      return false;
    }

    if (_intervalSyncStatus == IntervalSyncStatus.syncing) {
      _lastIntervalSyncMessage =
          'Live Monitoring: Fixed 3 min (180s) • History Storage preference (${_readingInterval.label}) sent to ESP32.';
      _safeNotify();
    }
    return true;
  }

  /// Updates and persists the light healthcare UI theme preset.
  Future<void> updateThemeStyle(MicroGluThemeStyle style) async {
    if (_themeStyle == style) return;
    _themeStyle = style;
    await _preferences?.setString(_prefThemeStyleKey, style.name);
    _safeNotify();
  }

  /// Validates and updates lower/upper alert thresholds (`lower < upper`).
  ///
  /// Returns `null` if valid and saved, or a validation error message otherwise.
  Future<String?> updateThresholds({
    required double lower,
    required double upper,
    bool? alertsEnabled,
  }) async {
    if (!lower.isFinite || !upper.isFinite) {
      return 'Enter valid numeric threshold values.';
    }
    if (lower < AppConfig.minConfigurableThreshold ||
        upper > AppConfig.maxConfigurableThreshold) {
      return 'Thresholds must stay between '
          '${AppConfig.minConfigurableThreshold.toStringAsFixed(0)} and '
          '${AppConfig.maxConfigurableThreshold.toStringAsFixed(0)}.';
    }
    if (lower >= upper) {
      return 'Lower threshold must be strictly less than upper threshold.';
    }

    _lowerThreshold = lower;
    _upperThreshold = upper;
    if (alertsEnabled != null) {
      _thresholdAlertsEnabled = alertsEnabled;
      await _preferences?.setBool(
        _prefThresholdAlertsEnabledKey,
        _thresholdAlertsEnabled,
      );
    }
    await _preferences?.setDouble(_prefLowerThresholdKey, lower);
    await _preferences?.setDouble(_prefUpperThresholdKey, upper);

    final latest = latestReading;
    if (!_thresholdAlertsEnabled || latest == null) {
      await _clearActiveAlertState();
    } else {
      final level = _classifyValue(latest.sensorValue);
      _thresholdAlertLevel = level;
      if (level == ThresholdAlertLevel.normal) {
        await _clearActiveAlertState();
      } else {
        // Record threshold change evaluation if current reading now breaches new limits.
        final key =
            'recheck|${_lowerThreshold}_$_upperThreshold|${_readingKey(latest)}';
        await _triggerAlertIfNeeded(latest, level, dedupeKey: key);
      }
    }
    _safeNotify();
    return null;
  }

  String _readingKey(SensorReading reading) =>
      '${reading.id ?? ''}|${reading.sourceTag}|${reading.timestamp.millisecondsSinceEpoch}|${reading.sensorValue}';

  ThresholdAlertLevel _classifyValue(double value) {
    if (value > _upperThreshold) return ThresholdAlertLevel.high;
    if (value < _lowerThreshold) return ThresholdAlertLevel.low;
    return ThresholdAlertLevel.normal;
  }

  Future<void> _evaluateThresholdsForNewReading(SensorReading reading) async {
    if (!_thresholdAlertsEnabled) {
      await _clearActiveAlertState();
      return;
    }
    final level = _classifyValue(reading.sensorValue);
    _lastAlertReadingWasCalibrated = reading.isCalibrated;
    _lastAlertValue = reading.sensorValue;
    _lastAlertUnit = reading.unit;

    if (level == ThresholdAlertLevel.normal) {
      // Do not allow background OLD DATA samples to clear an unacknowledged
      // alert raised by a MANUAL or BLE HARDWARE reading.
      if (reading.isOldData &&
          _activeAlertEvent != null &&
          !_alertAcknowledged &&
          _activeAlertEvent!.source != 'OLD DATA') {
        return;
      }
      await _clearActiveAlertState();
      _safeNotify();
      return;
    }

    // Prevent repeated alarms & duplicate DB alert logs during the same
    // continuous abnormal condition (updating the banner's live reading only).
    final sameContinuousCondition = _thresholdAlertLevel == level &&
        _activeAlertEvent != null &&
        !_activeAlertEvent!.isTest &&
        _activeAlertEvent!.source == reading.sourceTag;
    if (sameContinuousCondition) {
      _activeAlertEvent = _activeAlertEvent!.copyWith(
        readingValue: reading.sensorValue,
        limitValue: level == ThresholdAlertLevel.high
            ? _upperThreshold
            : _lowerThreshold,
        timestamp: reading.timestamp,
      );
      _safeNotify();
      return;
    }

    await _triggerAlertIfNeeded(reading, level, dedupeKey: _readingKey(reading));
  }

  Future<void> _triggerAlertIfNeeded(
    SensorReading reading,
    ThresholdAlertLevel level, {
    required String dedupeKey,
  }) async {
    if (_evaluatedReadingKeys.contains(dedupeKey)) {
      return;
    }
    _evaluatedReadingKeys.add(dedupeKey);
    if (_evaluatedReadingKeys.length > 200) {
      _evaluatedReadingKeys.removeAt(0);
    }

    final isHigh = level == ThresholdAlertLevel.high;
    final draft = AlertEvent(
      severity: isHigh ? AlertSeverity.high : AlertSeverity.low,
      readingValue: reading.sensorValue,
      limitValue: isHigh ? _upperThreshold : _lowerThreshold,
      unit: reading.unit,
      source: reading.sourceTag,
      timestamp: reading.timestamp,
      acknowledged: false,
      isTest: false,
    );
    _thresholdAlertLevel = level;
    _lastTriggeredThresholdAlert = level;
    _activeAlertEvent = draft;
    _alertAcknowledged = false;
    _thresholdAlertEventId++;
    _safeNotify();

    final event = await _databaseService.insertAlertEvent(draft);
    _alertHistory = <AlertEvent>[event, ..._alertHistory.take(199)];
    _activeAlertEvent = event;
    await _alarmSoundService.startAlarm(isHigh: isHigh);
    _safeNotify();
  }

  /// Reloads filtered SQLite history, alert history, and summary metrics.
  Future<void> refreshHistoryAndSummary() async {
    if (_disposed) return;
    _isLoadingHistory = true;
    _historyError = null;
    _safeNotify();

    try {
      _allRecentReadings = await _databaseService.getReadings(limit: 500);
      _recomputeScopedSummary();
      _historyReadings = await _databaseService.getReadings(
        startDate: _historyStartDate,
        endDate: _historyEndDate,
        sourceFilter: _historySourceFilter,
        limit: 500,
      );
      _alertHistory = await _databaseService.getAlertEvents(limit: 200);
      _missedIntervals = await _databaseService.getMissedIntervals(limit: 100);
      await _refreshCountsAndTodaySummary(notify: false);
    } catch (e) {
      _storageErrorCount++;
      _historyError = 'Failed to load local reading history: $e';
      _receptionErrors.insert(
        0,
        ReceptionErrorEntry(
          timestamp: _now(),
          message: _historyError!,
          category: SensorDiagnosticCategory.storage,
        ),
      );
    } finally {
      _isLoadingHistory = false;
      _safeNotify();
    }
  }

  Future<void> _refreshCountsAndTodaySummary({bool notify = false}) async {
    try {
      final summaryScope = _bleProvider.isConnected || !_isDemoMode
          ? ReadingSourceFilter.hardwareOnly
          : ReadingSourceFilter.all;
      final today = await _databaseService.getDailySummary(
        sourceFilter: summaryScope,
      );
      if (today.count == 0 && _isDemoMode) {
        _todaySummary = await _databaseService.getDailySummary(
          sourceFilter: ReadingSourceFilter.simulatedOnly,
        );
      } else {
        _todaySummary = today;
      }
      _totalStoredCount = await _databaseService.getTotalCount();
      if (notify) {
        _safeNotify();
      }
    } catch (_) {
      // Keep previous stats if transient DB error occurs.
    }
  }

  /// Updates the single-day filter on Reading History (`null` shows all dates).
  Future<void> setHistoryDateFilter(DateTime? date) async {
    await setHistoryDateRange(date, date);
  }

  /// Updates the inclusive date-range filter on Reading History.
  Future<void> setHistoryDateRange(DateTime? start, DateTime? end) async {
    _historyStartDate = start;
    _historyEndDate = end;
    await refreshHistoryAndSummary();
  }

  /// Updates the data source filter on Reading History.
  Future<void> setHistorySourceFilter(ReadingSourceFilter filter) async {
    _historySourceFilter = filter;
    await refreshHistoryAndSummary();
  }

  /// Deletes readings matching [sourceFilter] from SQLite storage without
  /// touching user profile, theme, or BLE configuration preferences.
  Future<int> clearHistory({
    ReadingSourceFilter sourceFilter = ReadingSourceFilter.all,
  }) async {
    final deleted = await _databaseService.clearReadings(
      sourceFilter: sourceFilter,
    );
    if (sourceFilter == ReadingSourceFilter.all) {
      _liveReadings.clear();
      _recentRxTimes.clear();
      _lastPacketReceivedAt = null;
      await _clearActiveAlertState();
    } else if (sourceFilter == ReadingSourceFilter.oldData) {
      _liveReadings.removeWhere((r) => r.isOldData);
      if (_liveReadings.isEmpty) {
        _recentRxTimes.clear();
        _lastPacketReceivedAt = null;
      }
    } else if (sourceFilter == ReadingSourceFilter.manualOnly) {
      _liveReadings.removeWhere((r) => r.isManualEntry);
    } else if (sourceFilter == ReadingSourceFilter.bleHardwareOnly) {
      _liveReadings.removeWhere((r) => r.isBleHardware);
      if (_liveReadings.isEmpty) {
        _recentRxTimes.clear();
        _lastPacketReceivedAt = null;
      }
    }
    await refreshHistoryAndSummary();
    return deleted;
  }

  /// Deletes a single reading by [id] from SQLite.
  Future<void> deleteReading(int id) async {
    await _databaseService.deleteReadingById(id);
    _liveReadings.removeWhere((r) => r.id == id);
    await refreshHistoryAndSummary();
  }

  /// Clears session reception error diagnostics.
  void clearReceptionErrors() {
    _receptionErrors.clear();
    _parseErrorCount = 0;
    _storageErrorCount = 0;
    _safeNotify();
  }

  /// Saves user profile fields locally via [SharedPreferences].
  Future<void> updateUserProfile({
    required String userName,
    required String studyProfileId,
  }) async {
    _userName = userName.trim().isEmpty
        ? AppConfig.defaultUserName
        : userName.trim();
    _studyProfileId = studyProfileId.trim().isEmpty
        ? AppConfig.defaultStudyProfileId
        : studyProfileId.trim();

    await _preferences?.setString(_prefUserNameKey, _userName);
    await _preferences?.setString(_prefStudyIdKey, _studyProfileId);
    _safeNotify();
  }

  /// Saves custom BLE device name, GATT UUIDs, and reconnection settings.
  Future<void> updateBleSettings(RuntimeBleSettings updated) async {
    _bleProvider.updateBleSettings(updated);
    await _preferences?.setString(
      _prefTargetDeviceNameKey,
      updated.targetDeviceName,
    );
    await _preferences?.setString(_prefServiceUuidKey, updated.serviceUuid);
    await _preferences?.setString(
      _prefCharUuidKey,
      updated.characteristicUuid,
    );
    await _preferences?.setBool(_prefAutoReconnectKey, updated.autoReconnect);
    await _preferences?.setBool(
      _prefFilterTargetKey,
      updated.filterTargetInScan,
    );
    _safeNotify();
  }

  /// Exports currently filtered history readings as CSV text.
  String exportFilteredHistoryAsCsv() {
    return DatabaseService.exportToCsv(_historyReadings);
  }

  @override
  void dispose() {
    _disposed = true;
    _backgroundService.dispose();
    unawaited(_alarmSoundService.dispose());
    _freshnessTimer?.cancel();
    _freshnessTimer = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (_bleListener != null) {
      _bleProvider.removeListener(_bleListener!);
    }
    _readingSub?.cancel();
    _oldDataLiveSub?.cancel();
    _diagnosticSub?.cancel();
    _bleBytesSub?.cancel();
    super.dispose();
  }
}
