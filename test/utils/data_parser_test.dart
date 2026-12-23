import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:microglu_app/utils/data_parser.dart';

void main() {
  group('BleMessageFramer', () {
    test('frames single complete JSON payload immediately', () {
      final framer = BleMessageFramer();
      const payload =
          '{"sensor_value":125.6,"current":0.85,"timestamp":"2026-12-11T10:30:00","status":"active"}';

      final frames = framer.addBytes(utf8.encode(payload));
      expect(frames.length, equals(1));
      expect(frames.first.isValid, isTrue);
      expect(frames.first.payload, equals(payload));
      expect(framer.bufferedByteCount, equals(0));
    });

    test('reassembles fragmented JSON split across multiple BLE packets', () {
      final framer = BleMessageFramer();
      const part1 = '{"sensor_value":128.';
      const part2 = '45,"current":0.91,';
      const part3 = '"status":"active"}\n';

      expect(framer.addBytes(utf8.encode(part1)), isEmpty);
      expect(framer.bufferedByteCount, greaterThan(0));

      expect(framer.addBytes(utf8.encode(part2)), isEmpty);

      final frames = framer.addBytes(utf8.encode(part3));
      expect(frames.length, equals(1));
      expect(frames.first.isValid, isTrue);
      expect(
        frames.first.payload,
        equals('{"sensor_value":128.45,"current":0.91,"status":"active"}'),
      );
      expect(framer.bufferedByteCount, equals(0));
    });

    test('handles multiple newline-delimited JSON objects in one packet', () {
      final framer = BleMessageFramer();
      const batch = '{"sensor_value":110.2}\n{"sensor_value":111.4}\n';

      final frames = framer.addBytes(utf8.encode(batch));
      expect(frames.length, equals(2));
      expect(frames[0].payload, equals('{"sensor_value":110.2}'));
      expect(frames[1].payload, equals('{"sensor_value":111.4}'));
    });

    test('handles back-to-back JSON objects without newline delimiter', () {
      final framer = BleMessageFramer();
      const batch = '{"sensor_value":101.5}{"sensor_value":102.5}';

      final frames = framer.addBytes(utf8.encode(batch));
      expect(frames.length, equals(2));
      expect(frames[0].payload, equals('{"sensor_value":101.5}'));
      expect(frames[1].payload, equals('{"sensor_value":102.5}'));
    });

    test('protects against overflow and recovers cleanly for next valid frame',
        () {
      final framer = BleMessageFramer();
      final oversized = List<int>.filled(5000, 0x41); // 'A'
      final overflowFrames = framer.addBytes(oversized);
      expect(overflowFrames.length, equals(1));
      expect(overflowFrames.first.isValid, isFalse);
      expect(overflowFrames.first.error, contains('overflow'));
      expect(framer.bufferedByteCount, equals(0));

      // Verify framer accepts clean JSON immediately after overflow recovery.
      final validFrames = framer.addBytes(utf8.encode('{"sensor_value":119.0}'));
      expect(validFrames.length, equals(1));
      expect(validFrames.first.isValid, isTrue);
    });
  });

  group('SensorDataParser', () {
    test('parses valid MicroGlu ESP32 JSON with optional fields', () {
      const jsonText =
          '{"sensor_value":125.6,"current":0.85,"timestamp":"2026-12-11T10:30:00","status":"active"}';

      final result = SensorDataParser.parseJsonString(
        jsonText,
        deviceId: 'AA:BB:CC:DD:EE:FF',
        deviceName: 'MICROGLU_ESP32',
      );

      expect(result.isSuccess, isTrue);
      final reading = result.reading!;
      expect(reading.sensorValue, closeTo(125.6, 0.001));
      expect(reading.currentUa, closeTo(0.85, 0.0001));
      expect(reading.timestamp, equals(DateTime(2026, 12, 11, 10, 30, 0)));
      expect(reading.status, equals('active'));
      expect(reading.isSimulated, isFalse);
      expect(reading.isCalibrated, isFalse);
      expect(reading.batteryPercent, isNull);
    });

    test('handles missing optional fields cleanly', () {
      final fallbackTime = DateTime(2026, 12, 14, 10, 0, 0);
      final result = SensorDataParser.parseJsonString(
        '{"sensor_value":118.25}',
        deviceId: 'AA:BB:CC:DD:EE:FF',
        deviceName: 'MICROGLU_ESP32',
        receivedAt: fallbackTime,
      );

      expect(result.isSuccess, isTrue);
      final reading = result.reading!;
      expect(reading.sensorValue, closeTo(118.25, 0.001));
      expect(reading.currentUa, isNull);
      expect(reading.status, equals('active'));
      expect(reading.timestamp, equals(fallbackTime));
      expect(reading.batteryPercent, isNull);
    });

    test('handles invalid string and out-of-range numeric timestamps safely',
        () {
      final fallback = DateTime(2026, 12, 14, 12, 30, 0);

      final invalidStrResult = SensorDataParser.parseJsonString(
        '{"sensor_value":121.0,"timestamp":"not-a-timestamp"}',
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
        receivedAt: fallback,
      );
      expect(invalidStrResult.isSuccess, isTrue);
      expect(invalidStrResult.reading!.timestamp, equals(fallback));

      final overflowEpochResult = SensorDataParser.parseJsonString(
        '{"sensor_value":121.0,"timestamp":999999999999999999}',
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
        receivedAt: fallback,
      );
      expect(overflowEpochResult.isSuccess, isTrue);
      expect(overflowEpochResult.reading!.timestamp, equals(fallback));
    });

    test('returns failure cleanly for malformed JSON', () {
      final result = SensorDataParser.parseJsonString(
        '{"sensor_value":125.6',
        deviceId: 'AA:BB:CC:DD:EE:FF',
        deviceName: 'MICROGLU_ESP32',
      );

      expect(result.isSuccess, isFalse);
      expect(result.errorMessage, contains('Malformed JSON'));
    });

    test('rejects missing sensor_value or invalid numeric current', () {
      final missingVal = SensorDataParser.parseJsonString(
        '{"current":0.5,"status":"active"}',
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
      );
      expect(missingVal.isSuccess, isFalse);
      expect(missingVal.errorMessage, contains('sensor_value'));

      final nonNumericVal = SensorDataParser.parseJsonString(
        '{"sensor_value":"not-a-number","status":"active"}',
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
      );
      expect(nonNumericVal.isSuccess, isFalse);

      final badCurrent = SensorDataParser.parseJsonString(
        '{"sensor_value":120.0,"current":"bad"}',
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
      );
      expect(badCurrent.isSuccess, isFalse);
      expect(badCurrent.errorMessage, contains('current'));
    });

    test('populates battery only when explicitly provided by hardware', () {
      final result = SensorDataParser.parseJsonString(
        '{"sensor_value":132.1,"battery":87,"calibrated":true,"unit":"mM"}',
        deviceId: 'AA:BB:CC:DD:EE:FF',
        deviceName: 'MICROGLU_ESP32',
      );

      expect(result.isSuccess, isTrue);
      expect(result.reading!.batteryPercent, equals(87));
      expect(result.reading!.isCalibrated, isTrue);
      expect(result.reading!.unit, equals('mM'));
    });

    test('recognizes interval_ack and heartbeat control packets without error',
        () {
      final ack = SensorDataParser.parseJsonString(
        '{"type":"interval_ack","interval_seconds":1800,"status":"confirmed"}',
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
      );
      expect(ack.isSuccess, isFalse);
      expect(ack.isControlPacket, isTrue);
      expect(ack.isHeartbeat, isFalse);
      expect(ack.confirmedIntervalSeconds, equals(1800));
      expect(ack.errorMessage, isNull);

      final hb = SensorDataParser.parseJsonString(
        '{"type":"heartbeat","status":"waiting"}',
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
      );
      expect(hb.isSuccess, isFalse);
      expect(hb.isControlPacket, isTrue);
      expect(hb.isHeartbeat, isTrue);
      expect(hb.errorMessage, isNull);

      final measurementWithInterval = SensorDataParser.parseJsonString(
        '{"packet_type":"measurement","sensor_value":124.5,"interval_seconds":5400}',
        deviceId: 'ESP32',
        deviceName: 'MICROGLU_ESP32',
      );
      expect(measurementWithInterval.isSuccess, isTrue);
      expect(measurementWithInterval.confirmedIntervalSeconds, equals(5400));
    });
  });
}
