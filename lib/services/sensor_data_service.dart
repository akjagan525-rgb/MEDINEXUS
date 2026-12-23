import 'dart:async';
import 'dart:math';

import '../config/app_config.dart';
import '../models/sensor_reading.dart';
import '../utils/data_parser.dart';
import 'database_service.dart';

/// Categorizes errors encountered during BLE packet ingestion or persistence.
enum SensorDiagnosticCategory {
  parsing,
  storage,
}

/// Diagnostic error record emitted by [SensorDataService].
class SensorDiagnosticEvent {
  /// Creates a [SensorDiagnosticEvent].
  const SensorDiagnosticEvent({
    required this.category,
    required this.message,
  });

  /// Error category separating JSON/framing faults from SQLite storage faults.
  final SensorDiagnosticCategory category;

  /// Human-readable diagnostic explanation.
  final String message;
}

/// Decoded batch returned by [SensorDataService.parseBleBytesDetailed],
/// separating measurement readings from ESP32 interval acknowledgments and
/// ordinary non-measurement BLE heartbeats.
class BleParsedBatch {
  /// Creates a [BleParsedBatch].
  const BleParsedBatch({
    this.readings = const <SensorReading>[],
    this.confirmedIntervalSeconds,
    this.sawOrdinaryPacket = false,
  });

  /// Valid measurement readings decoded from the BLE chunk.
  final List<SensorReading> readings;

  /// Firmware-confirmed interval in seconds if echoed or acknowledged.
  final int? confirmedIntervalSeconds;

  /// Whether at least one ordinary heartbeat/control packet was received.
  final bool sawOrdinaryPacket;
}

/// Coordinates demo signal simulation, BLE byte framing, JSON validation,
/// and SQLite persistence for MicroGlu readings.
class SensorDataService {
  /// Creates a [SensorDataService] backed by [databaseService].
  SensorDataService({
    required DatabaseService databaseService,
    DateTime Function()? clock,
  })  : _databaseService = databaseService,
        _now = clock ?? DateTime.now;

  final DatabaseService _databaseService;
  final DateTime Function() _now;
  final BleMessageFramer _framer = BleMessageFramer();
  final Random _random = Random();

  final StreamController<SensorReading> _readingController =
      StreamController<SensorReading>.broadcast();
  final StreamController<SensorReading> _oldDataLiveController =
      StreamController<SensorReading>.broadcast();
  final StreamController<SensorDiagnosticEvent> _diagnosticController =
      StreamController<SensorDiagnosticEvent>.broadcast();

  Timer? _demoTimer;
  double _demoSignal = 124.5;
  bool _demoRunningFlag = false;
  bool _isEmittingOldData = false;
  Duration _oldDataInterval = AppConfig.fixedSensorMeasurementInterval;
  DateTime? _nextOldDataScheduledAt;
  DateTime? _lastOldDataEmittedAt;

  /// Whether Old Data sample playback is currently running.
  bool get isOldDataRunning => _demoRunningFlag;

  /// Kept as an alias for compatibility.
  bool get isDemoRunning => _demoRunningFlag;

  /// Active interval shared by Old Data generation.
  Duration get oldDataInterval => _oldDataInterval;

  /// Next scheduled timestamp for Old Data generation, if active.
  DateTime? get nextOldDataScheduledAt => _nextOldDataScheduledAt;

  /// Timestamp of the last generated Old Data reading, if any.
  DateTime? get lastOldDataEmittedAt => _lastOldDataEmittedAt;

  /// Current byte count waiting in the BLE message framing buffer.
  int get bufferedByteCount => _framer.bufferedByteCount;

  /// Starts emitting simulated OLD DATA records strictly once per configured
  /// [interval] (`30 min`, `1 hr`, `1 hr 30 min`, or `2 hrs`).
  ///
  /// Old/simulated records are always tagged `isSimulated = true`, `status =
  /// 'old_data'`, and `deviceId = 'OLD_DATA_SAMPLE'` so they never masquerade
  /// as live BLE hardware measurements.
  void startOldDataMode({
    Duration? interval,
    DateTime? nextScheduledAt,
    DateTime? lastEmittedAt,
    bool emitInitial = true,
  }) {
    if (_disposed) return;
    if (interval != null && interval > Duration.zero) {
      _oldDataInterval = interval;
    }
    if (lastEmittedAt != null) {
      _lastOldDataEmittedAt = lastEmittedAt;
    }
    if (_demoRunningFlag && (_demoTimer?.isActive ?? false)) {
      return;
    }

    _demoTimer?.cancel();
    _demoRunningFlag = true;
    _framer.reset();

    final now = _now();
    if (nextScheduledAt != null) {
      _nextOldDataScheduledAt = nextScheduledAt;
    }

    final alreadyEmittedInWindow = _lastOldDataEmittedAt != null &&
        now.difference(_lastOldDataEmittedAt!) < _oldDataInterval;

    if (emitInitial && !alreadyEmittedInWindow) {
      _lastOldDataEmittedAt = now;
      _nextOldDataScheduledAt = now.add(_oldDataInterval);
      unawaited(_emitDemoSample(timestamp: now));
    } else if (_nextOldDataScheduledAt == null ||
        !_nextOldDataScheduledAt!.isAfter(now)) {
      _nextOldDataScheduledAt = (_lastOldDataEmittedAt != null &&
              _lastOldDataEmittedAt!.add(_oldDataInterval).isAfter(now))
          ? _lastOldDataEmittedAt!.add(_oldDataInterval)
          : now.add(_oldDataInterval);
    }

    _armSingleOldDataTimer();
  }

  /// Updates the OLD DATA generation interval cleanly: cancels any existing
  /// timer and starts a fresh schedule without creating duplicate readings.
  void updateOldDataInterval(
    Duration nextInterval, {
    bool emitImmediate = false,
  }) {
    if (_disposed || nextInterval <= Duration.zero) return;
    _demoTimer?.cancel();
    _demoTimer = null;
    _oldDataInterval = nextInterval;

    final now = _now();
    if (!_demoRunningFlag) {
      if (_lastOldDataEmittedAt != null) {
        _nextOldDataScheduledAt = _lastOldDataEmittedAt!.add(nextInterval);
      } else {
        _nextOldDataScheduledAt = null;
      }
      return;
    }

    if (emitImmediate) {
      _lastOldDataEmittedAt = now;
      _nextOldDataScheduledAt = now.add(nextInterval);
      unawaited(_emitDemoSample(timestamp: now));
    } else {
      _nextOldDataScheduledAt = now.add(nextInterval);
    }
    _armSingleOldDataTimer();
  }

  void _armSingleOldDataTimer() {
    _demoTimer?.cancel();
    _demoTimer = null;
    if (_disposed || !_demoRunningFlag || _nextOldDataScheduledAt == null) {
      return;
    }
    final remaining = _nextOldDataScheduledAt!.difference(_now());
    final waitDelay = remaining.isNegative ? Duration.zero : remaining;
    _demoTimer = Timer(waitDelay, () {
      unawaited(evaluateOldDataScheduleTick());
    });
  }

  /// Evaluates whether the scheduled OLD DATA generation deadline has arrived,
  /// emitting at most one sample per interval (no bursts or 2s loops).
  Future<bool> evaluateOldDataScheduleTick() async {
    if (_disposed || !_demoRunningFlag || _isEmittingOldData) return false;
    final next = _nextOldDataScheduledAt;
    if (next == null) return false;

    final now = _now();
    if (now.isBefore(next)) {
      return false;
    }

    final minGap = _oldDataInterval > const Duration(seconds: 2)
        ? _oldDataInterval - const Duration(seconds: 1)
        : _oldDataInterval;
    if (_lastOldDataEmittedAt != null &&
        now.difference(_lastOldDataEmittedAt!) < minGap) {
      _nextOldDataScheduledAt = _lastOldDataEmittedAt!.add(_oldDataInterval);
      _armSingleOldDataTimer();
      return false;
    }

    _isEmittingOldData = true;
    try {
      _lastOldDataEmittedAt = now;
      _nextOldDataScheduledAt = now.add(_oldDataInterval);
      _armSingleOldDataTimer();
      await _emitDemoSample(timestamp: now);
      return true;
    } finally {
      _isEmittingOldData = false;
    }
  }

  /// Alias calling [startOldDataMode].
  void startDemoMode() => startOldDataMode();

  /// Pauses / stops generating OLD DATA sample readings.
  void stopOldDataMode() {
    _demoTimer?.cancel();
    _demoTimer = null;
    _demoRunningFlag = false;
  }

  /// Alias calling [stopOldDataMode].
  void stopDemoMode() => stopOldDataMode();

  /// Stops Old Data playback and resets the sample baseline generator.
  void resetOldDataGenerator() {
    stopOldDataMode();
    _demoSignal = 124.5;
    _nextOldDataScheduledAt = null;
    _lastOldDataEmittedAt = null;
  }

  /// Persists and publishes a validated manual reading entry (`MANUAL`).
  Future<SensorReading> recordManualReading({
    required double value,
    required DateTime timestamp,
    String unit = AppConfig.defaultRawUnit,
    bool isCalibrated = false,
  }) async {
    final reading = SensorReading(
      sensorValue: value,
      timestamp: timestamp,
      status: 'manual',
      isSimulated: false,
      deviceId: 'MANUAL_ENTRY',
      deviceName: 'Manual Entry',
      unit: unit,
      isCalibrated: isCalibrated,
    );
    await _persistAndPublish(reading);
    return reading;
  }

  /// Resets any incomplete partial BLE frame buffer (e.g., on disconnect).
  void resetFramingBuffer() {
    _framer.reset();
  }

  /// Parses incoming raw BLE notification [bytes] without persisting them to
  /// SQLite, separating official measurements from control acks & heartbeats.
  BleParsedBatch parseBleBytesDetailed(
    List<int> bytes, {
    required String deviceId,
    required String deviceName,
    int? hardwareBatteryPercent,
    bool isAndroidTestPeripheral = false,
    DateTime? receivedAt,
  }) {
    if (_disposed || bytes.isEmpty) return const BleParsedBatch();

    final parsed = <SensorReading>[];
    int? confirmedIntervalSec;
    var sawOrdinary = false;

    final frames = _framer.addBytes(bytes);
    for (final frame in frames) {
      if (!frame.isValid) {
        _emitDiagnostic(
          SensorDiagnosticCategory.parsing,
          frame.error ?? 'Unknown BLE framing error.',
        );
        continue;
      }

      final parseResult = SensorDataParser.parseJsonString(
        frame.payload!,
        deviceId: deviceId,
        deviceName: deviceName,
        hardwareBatteryPercent: hardwareBatteryPercent,
        receivedAt: receivedAt ?? _now(),
      );

      if (parseResult.confirmedIntervalSeconds != null) {
        confirmedIntervalSec = parseResult.confirmedIntervalSeconds;
      }

      if (parseResult.isControlPacket) {
        if (parseResult.isHeartbeat) {
          sawOrdinary = true;
        }
        continue;
      }

      if (!parseResult.isSuccess) {
        _emitDiagnostic(
          SensorDiagnosticCategory.parsing,
          parseResult.errorMessage ?? 'Invalid sensor JSON payload.',
        );
        continue;
      }

      var reading = parseResult.reading!;
      if (isAndroidTestPeripheral &&
          !reading.isAndroidTestTelemetry &&
          reading.status.toLowerCase() == 'active') {
        reading = reading.copyWith(
          status: 'android_test_peripheral',
          isCalibrated: false,
        );
      }
      parsed.add(reading);
    }

    return BleParsedBatch(
      readings: parsed,
      confirmedIntervalSeconds: confirmedIntervalSec,
      sawOrdinaryPacket: sawOrdinary,
    );
  }

  /// Parses incoming raw BLE notification [bytes] without persisting them to
  /// SQLite yet (used by scheduled hardware collection gating).
  List<SensorReading> parseBleBytesOnly(
    List<int> bytes, {
    required String deviceId,
    required String deviceName,
    int? hardwareBatteryPercent,
    bool isAndroidTestPeripheral = false,
  }) =>
      parseBleBytesDetailed(
        bytes,
        deviceId: deviceId,
        deviceName: deviceName,
        hardwareBatteryPercent: hardwareBatteryPercent,
        isAndroidTestPeripheral: isAndroidTestPeripheral,
      ).readings;

  /// Persists and publishes one official BLE hardware reading (`BLE HARDWARE`).
  Future<SensorReading> persistOfficialHardwareReading(
    SensorReading reading,
  ) async {
    await _persistAndPublish(reading);
    return reading;
  }

  /// Parses and immediately persists all incoming BLE notification frames.
  Future<void> ingestBleBytes(
    List<int> bytes, {
    required String deviceId,
    required String deviceName,
    int? hardwareBatteryPercent,
    bool isAndroidTestPeripheral = false,
  }) async {
    final readings = parseBleBytesOnly(
      bytes,
      deviceId: deviceId,
      deviceName: deviceName,
      hardwareBatteryPercent: hardwareBatteryPercent,
      isAndroidTestPeripheral: isAndroidTestPeripheral,
    );
    for (final reading in readings) {
      await _persistAndPublish(reading);
    }
  }

  bool _disposed = false;

  /// Broadcast stream of persisted readings (`MANUAL` entries or legacy direct ingestion).
  Stream<SensorReading> get readingStream => _readingController.stream;

  /// Broadcast stream of 1-minute live simulated `OLD DATA` samples held in
  /// temporary memory until aggregated at the configured Database Storage Interval.
  Stream<SensorReading> get oldDataLiveStream => _oldDataLiveController.stream;

  /// Broadcast stream of categorized parsing vs storage error events.
  Stream<SensorDiagnosticEvent> get diagnosticStream =>
      _diagnosticController.stream;

  /// Broadcast stream of reception, framing, JSON, or database error messages.
  Stream<String> get errorStream =>
      _diagnosticController.stream.map((event) => event.message);

  /// Persists an aggregated interval summary record (`BLE HARDWARE` or `OLD DATA`)
  /// into SQLite without emitting another live 1-minute packet.
  Future<SensorReading?> persistIntervalSummary(SensorReading summary) async {
    try {
      return await _databaseService.insertReading(summary);
    } catch (e) {
      _emitDiagnostic(
        SensorDiagnosticCategory.storage,
        'Local SQLite summary storage error: $e',
      );
      return null;
    }
  }

  Future<void> _emitDemoSample({DateTime? timestamp}) async {
    if (_disposed || !_demoRunningFlag) return;

    final delta = (_random.nextDouble() * 5.0) - 2.5;
    _demoSignal = (_demoSignal + delta).clamp(90.0, 162.0);
    final simulatedCurrent = ((_demoSignal - 80.0) * 0.012).clamp(0.15, 1.8);

    final reading = SensorReading(
      sensorValue: double.parse(_demoSignal.toStringAsFixed(2)),
      currentUa: double.parse(simulatedCurrent.toStringAsFixed(3)),
      timestamp: timestamp ?? _now(),
      status: 'old_data',
      isSimulated: true,
      deviceId: 'OLD_DATA_SAMPLE',
      deviceName: 'Old Data Sample',
      unit: AppConfig.defaultRawUnit,
      isCalibrated: false,
      batteryPercent: null,
    );

    // Emit 1-minute OLD DATA sample to live monitoring & temporary memory buffer
    // ONLY. Never insert 1-minute OLD DATA samples directly into SQLite!
    if (!_disposed) {
      _oldDataLiveController.add(reading);
    }
  }

  Future<void> _persistAndPublish(SensorReading reading) async {
    SensorReading output = reading;
    try {
      output = await _databaseService.insertReading(reading);
    } catch (e) {
      _emitDiagnostic(
        SensorDiagnosticCategory.storage,
        'Local SQLite storage error (reading shown live only): $e',
      );
    }

    if (!_disposed) {
      _readingController.add(output);
    }
  }

  void _emitDiagnostic(SensorDiagnosticCategory category, String message) {
    if (!_disposed) {
      _diagnosticController.add(
        SensorDiagnosticEvent(category: category, message: message),
      );
    }
  }

  /// Stops timers and closes internal streams.
  Future<void> dispose() async {
    _disposed = true;
    stopDemoMode();
    _framer.reset();
    await _readingController.close();
    await _oldDataLiveController.close();
    await _diagnosticController.close();
  }
}
