import 'dart:convert';

import '../config/app_config.dart';
import '../config/ble_config.dart';
import '../models/sensor_reading.dart';

/// Represents a decoded frame or framing error produced by [BleMessageFramer].
class FramedMessage {
  /// Creates a valid framed UTF-8 JSON candidate.
  const FramedMessage.frame(this.payload) : error = null;

  /// Creates a framing-level error (e.g., UTF-8 decode or buffer overflow).
  const FramedMessage.error(this.error) : payload = null;

  /// Complete raw text payload ready for JSON decoding.
  final String? payload;

  /// Framing error message if the incoming byte stream could not be framed.
  final String? error;

  /// Whether this entry holds a valid candidate payload.
  bool get isValid => payload != null && error == null;
}

/// Stateful byte-stream framer for BLE notifications.
///
/// Supports:
/// 1. Single-notification complete JSON objects (`{"sensor_value":125.6}`).
/// 2. Newline-delimited JSON payloads (`{"sensor_value":125.6}\n`).
/// 3. Fragmented JSON split across multiple BLE MTU notification packets.
class BleMessageFramer {
  final List<int> _buffer = <int>[];

  /// Current buffered byte length awaiting completion.
  int get bufferedByteCount => _buffer.length;

  /// Clears any incomplete buffered bytes (for example on disconnect).
  void reset() {
    _buffer.clear();
  }

  /// Appends raw BLE [bytes] and extracts zero or more complete message frames.
  List<FramedMessage> addBytes(List<int> bytes) {
    if (bytes.isEmpty) return const <FramedMessage>[];

    final results = <FramedMessage>[];
    for (final byte in bytes) {
      if (_buffer.length >= BleConfig.maxFramingBufferBytes) {
        _buffer.clear();
        results.add(
          const FramedMessage.error(
            'BLE framing buffer overflow (>4096 bytes) without valid delimiter.',
          ),
        );
        // Drop the remainder of the oversized burst so corrupted trailing
        // fragments cannot pollute the next frame.
        return results;
      }
      _buffer.add(byte);
    }

    while (_buffer.isNotEmpty) {
      // Discard leading ASCII whitespace / newlines before any payload starts.
      while (_buffer.isNotEmpty && _isWhitespace(_buffer.first)) {
        _buffer.removeAt(0);
      }
      if (_buffer.isEmpty) break;

      final firstByte = _buffer.first;
      if (firstByte == 0x7B /* '{' */) {
        final endIndex = _findJsonObjectEnd(_buffer);
        if (endIndex == -1) {
          // Wait for subsequent BLE notification fragments to close the object.
          break;
        }
        final frameBytes = _buffer.sublist(0, endIndex + 1);
        _buffer.removeRange(0, endIndex + 1);
        results.add(_decodeFrameBytes(frameBytes));
      } else {
        // Non-JSON leading text: extract up to newline if present.
        final newlineIdx = _buffer.indexOf(0x0A /* '\n' */);
        if (newlineIdx != -1) {
          final frameBytes = _buffer.sublist(0, newlineIdx);
          _buffer.removeRange(0, newlineIdx + 1);
          results.add(_decodeFrameBytes(frameBytes));
        } else if (_buffer.length > 128) {
          // Discard unframed non-JSON garbage so it cannot stall future frames.
          final frameBytes = List<int>.from(_buffer);
          _buffer.clear();
          results.add(_decodeFrameBytes(frameBytes));
        } else {
          // Could be a short plain error line awaiting '\n' or '{'.
          final braceIdx = _buffer.indexOf(0x7B);
          if (braceIdx > 0) {
            final prefixBytes = _buffer.sublist(0, braceIdx);
            _buffer.removeRange(0, braceIdx);
            results.add(_decodeFrameBytes(prefixBytes));
          } else {
            break;
          }
        }
      }
    }

    return results;
  }

  /// Flushes any trailing un-delimited bytes as an immediate parse attempt.
  FramedMessage? flush() {
    if (_buffer.isEmpty) return null;
    final bytes = List<int>.from(_buffer);
    _buffer.clear();
    final trimmed = utf8.decode(bytes, allowMalformed: true).trim();
    if (trimmed.isEmpty) return null;
    return FramedMessage.frame(trimmed);
  }

  FramedMessage _decodeFrameBytes(List<int> bytes) {
    try {
      final text = utf8.decode(bytes, allowMalformed: false).trim();
      if (text.isEmpty) {
        return const FramedMessage.error('Received empty BLE payload.');
      }
      return FramedMessage.frame(text);
    } on FormatException catch (e) {
      return FramedMessage.error('Invalid UTF-8 BLE payload: ${e.message}');
    }
  }

  bool _isWhitespace(int byte) {
    return byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D;
  }

  /// Finds the index of the closing `}` balancing the initial `{` in [bytes].
  /// Returns `-1` if the JSON object is incomplete across fragments.
  int _findJsonObjectEnd(List<int> bytes) {
    var depth = 0;
    var inString = false;
    var escaped = false;

    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (b == 0x5C /* '\\' */) {
          escaped = true;
        } else if (b == 0x22 /* '"' */) {
          inString = false;
        }
        continue;
      }

      if (b == 0x22 /* '"' */) {
        inString = true;
      } else if (b == 0x7B /* '{' */) {
        depth++;
      } else if (b == 0x7D /* '}' */) {
        depth--;
        if (depth == 0) {
          return i;
        }
        if (depth < 0) {
          return i;
        }
      }
    }
    return -1;
  }
}

/// Result of parsing a single JSON payload into a [SensorReading] or
/// recognizing a valid ESP32 BLE control/heartbeat message.
class SensorParseResult {
  /// Creates a successful measurement [SensorParseResult].
  const SensorParseResult.success(
    this.reading, {
    required this.rawPayload,
    this.confirmedIntervalSeconds,
  })  : errorMessage = null,
        isControlPacket = false,
        isHeartbeat = false;

  /// Creates a valid non-measurement BLE control/ack/heartbeat result.
  const SensorParseResult.controlAck({
    this.confirmedIntervalSeconds,
    this.isHeartbeat = false,
    required this.rawPayload,
  })  : reading = null,
        errorMessage = null,
        isControlPacket = true;

  /// Creates a failed [SensorParseResult].
  const SensorParseResult.failure(
    this.errorMessage, {
    required this.rawPayload,
  })  : reading = null,
        confirmedIntervalSeconds = null,
        isControlPacket = false,
        isHeartbeat = false;

  /// Parsed reading when successful.
  final SensorReading? reading;

  /// Firmware-reported measurement interval in seconds when included in payload.
  final int? confirmedIntervalSeconds;

  /// True for valid protocol ack/heartbeat frames that are not measurements.
  final bool isControlPacket;

  /// True when an ordinary BLE heartbeat/status packet arrived between reads.
  final bool isHeartbeat;

  /// Human-readable reason when parsing or validation fails.
  final String? errorMessage;

  /// Raw trimmed payload text for diagnostics.
  final String rawPayload;

  /// Whether a valid measurement reading was extracted.
  bool get isSuccess => reading != null && errorMessage == null;
}

/// Validates and decodes UTF-8 JSON payloads from the MicroGlu ESP32.
class SensorDataParser {
  SensorDataParser._();

  /// Parses [jsonText] into a validated [SensorReading].
  ///
  /// Expected contract:
  /// `{"sensor_value": 125.6, "current": 0.85, "timestamp": "...", "status": "active"}`
  ///
  /// Never fabricates calibration or battery values if absent.
  static SensorParseResult parseJsonString(
    String jsonText, {
    required String deviceId,
    required String deviceName,
    int? hardwareBatteryPercent,
    DateTime? receivedAt,
  }) {
    final trimmed = jsonText.trim();
    if (trimmed.isEmpty) {
      return SensorParseResult.failure(
        'Empty sensor message received.',
        rawPayload: jsonText,
      );
    }
    if (trimmed.length > BleConfig.maxFramingBufferBytes) {
      return SensorParseResult.failure(
        'Sensor payload exceeds maximum allowed size (${BleConfig.maxFramingBufferBytes} bytes).',
        rawPayload: trimmed.substring(0, 128),
      );
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException catch (e) {
      return SensorParseResult.failure(
        'Malformed JSON payload: ${e.message}',
        rawPayload: trimmed,
      );
    } catch (e) {
      return SensorParseResult.failure(
        'Unable to decode JSON payload: $e',
        rawPayload: trimmed,
      );
    }

    if (decoded is! Map<String, dynamic>) {
      return SensorParseResult.failure(
        'Expected JSON object map, got ${decoded.runtimeType}.',
        rawPayload: trimmed,
      );
    }

    int? intervalSeconds;
    final rawInterval = decoded['interval_seconds'];
    if (rawInterval is num && rawInterval.isFinite && rawInterval > 0) {
      intervalSeconds = rawInterval.round();
    }

    final packetType = (decoded['type'] ?? decoded['packet_type'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final statusLower =
        decoded['status']?.toString().trim().toLowerCase() ?? '';
    final hasSensorField =
        decoded.containsKey('sensor_value') || decoded.containsKey('value');

    if (decoded['is_measurement'] == false ||
        ((packetType == 'heartbeat' || statusLower == 'heartbeat') &&
            !hasSensorField)) {
      return SensorParseResult.controlAck(
        confirmedIntervalSeconds: intervalSeconds,
        isHeartbeat: true,
        rawPayload: trimmed,
      );
    }

    if (packetType == 'interval_ack' ||
        (intervalSeconds != null && !hasSensorField)) {
      return SensorParseResult.controlAck(
        confirmedIntervalSeconds: intervalSeconds,
        isHeartbeat: false,
        rawPayload: trimmed,
      );
    }

    final rawValue = decoded['sensor_value'] ?? decoded['value'];
    if (rawValue is! num) {
      return SensorParseResult.failure(
        'Missing or non-numeric "sensor_value" field.',
        rawPayload: trimmed,
      );
    }

    final sensorValue = rawValue.toDouble();
    if (!sensorValue.isFinite) {
      return SensorParseResult.failure(
        'Invalid non-finite sensor_value received.',
        rawPayload: trimmed,
      );
    }

    double? currentUa;
    final rawCurrent = decoded['current'];
    if (rawCurrent != null) {
      if (rawCurrent is! num || !rawCurrent.toDouble().isFinite) {
        return SensorParseResult.failure(
          'Invalid "current" value in sensor payload.',
          rawPayload: trimmed,
        );
      }
      currentUa = rawCurrent.toDouble();
    }

    final fallbackTime = receivedAt ?? DateTime.now();
    final timestamp = _parseTimestamp(decoded['timestamp']) ?? fallbackTime;

    final rawStatus = decoded['status'];
    final rawSource = decoded['source'];
    var status =
        (rawStatus is String && rawStatus.trim().isNotEmpty)
            ? rawStatus.trim()
            : 'active';
    if (status == 'active' &&
        rawSource is String &&
        rawSource.toLowerCase().contains('android')) {
      status = 'android_test_peripheral';
    }

    // Only accept explicit calibration flag from firmware.
    final bool isCalibrated = decoded['calibrated'] == true;
    final rawUnit = decoded['unit'];
    final unit =
        (rawUnit is String && rawUnit.trim().isNotEmpty)
            ? rawUnit.trim()
            : AppConfig.defaultRawUnit;

    int? batteryPercent = hardwareBatteryPercent;
    final rawBattery = decoded['battery'] ?? decoded['battery_percent'];
    if (rawBattery is num && rawBattery.isFinite) {
      final clamped = rawBattery.round().clamp(0, 100);
      batteryPercent = clamped;
    }

    return SensorParseResult.success(
      SensorReading(
        sensorValue: double.parse(sensorValue.toStringAsFixed(3)),
        currentUa:
            currentUa != null ? double.parse(currentUa.toStringAsFixed(4)) : null,
        timestamp: timestamp,
        status: status,
        isSimulated: false,
        deviceId: deviceId,
        deviceName: deviceName,
        unit: unit,
        isCalibrated: isCalibrated,
        batteryPercent: batteryPercent,
      ),
      rawPayload: trimmed,
      confirmedIntervalSeconds: intervalSeconds,
    );
  }

  static DateTime? _parseTimestamp(Object? raw) {
    if (raw == null) return null;
    if (raw is String && raw.trim().isNotEmpty) {
      final parsed = DateTime.tryParse(raw.trim());
      if (parsed == null) return null;
      return (parsed.year >= 2000 && parsed.year <= 2100) ? parsed : null;
    }
    if (raw is int) {
      // Treat >= 1e12 as milliseconds, smaller values as epoch seconds.
      try {
        final millis = raw.abs() >= 1000000000000 ? raw : raw * 1000;
        final parsed = DateTime.fromMillisecondsSinceEpoch(millis);
        return (parsed.year >= 2000 && parsed.year <= 2100) ? parsed : null;
      } on RangeError {
        return null;
      }
    }
    return null;
  }
}
