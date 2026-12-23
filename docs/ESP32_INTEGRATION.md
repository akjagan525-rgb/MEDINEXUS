# ESP32 Hardware Integration Guide

**Project:** MicroGlu – Smart Sweat-Based Glucose Monitoring System (`Complete Team Project`)  
**Hardware Status:** Reference ESP32 firmware integration guide (connect physical ESP32 & LMP91000 potentiostat when available).

---

## 1. Provisional BLE GATT Contract (Configurable)

All defaults are defined in `lib/config/ble_config.dart` and editable at runtime under **Settings → Configurable BLE GATT Contract (PROVISIONAL)**:

| Parameter | Provisional Default | Firmware Requirement |
|---|---|---|
| Advertised Device Name | `MICROGLU_ESP32` | Highlighted as **MICROGLU TARGET** in BLE scan results |
| Primary Service UUID | `12345678-1234-1234-1234-123456789000` | Confirm final UUID with hardware team before freeze |
| Telemetry / Control Characteristic UUID | `12345678-1234-1234-1234-123456789001` | Supports `PROPERTY_READ \| PROPERTY_WRITE \| PROPERTY_NOTIFY` + `BLE2902` CCCD descriptor |
| Optional Battery Service | `0x180F` / Characteristic `0x2A19` | **Optional** — UI displays battery ONLY when hardware exposes it or includes `"battery"` |

> Do not hardcode clinical glucose conversions without a validated calibration curve and clinical verification.

---

## 2. Expected JSON Telemetry Format

Example payload emitted by ESP32 every 2 seconds:

```json
{
  "sensor_value": 125.6,
  "current": 0.85,
  "timestamp": "2026-12-11T10:30:00",
  "status": "active"
}
```

### Field Validation Rules (`SensorDataParser`)
- **`sensor_value`** *(required, finite number)*: Primary processed electrochemical signal. Treated as raw `sensor units` unless `"calibrated": true` is explicitly sent by firmware. Missing, non-numeric, or `NaN`/`Infinity` values increment **Parsing Errors** cleanly without crashing.
- **`current`** *(optional, finite number)*: Potentiostat current in `µA`.
- **`timestamp`** *(optional, ISO-8601 string or epoch integer)*: Invalid or out-of-range (`<2000` / `>2100`) timestamps fall back safely to the Android local reception clock. Note: data freshness and stale-packet detection always use Android reception time (`lastPacketReceivedAt`).
- **`status`** *(optional string)*: Operational indicator (`"active"`, `"simulated_test"`, `"waiting"`, etc.; defaults to `"active"`).
- **`battery` / `battery_percent`** *(optional integer `0..100`)*: Only shown if provided by hardware.
- **`calibrated` & `unit`** *(optional)*: Only displayed as calibrated when `"calibrated": true` is supplied.

---

## 3. BLE Packet Framing & MTU Handling

`BleMessageFramer` (`lib/utils/data_parser.dart`) supports:
1. **Single complete JSON packets** (app negotiates `mtu: 512` where supported; ESP32 sketch requests `setMTU(128)`).
2. **Fragmented multi-packet notifications** across 20-byte default MTUs (buffered safely until the balancing `}` arrives).
3. **Newline-delimited (`\n`) or back-to-back JSON frames** in one notification chunk.
4. **Overflow protection**: payloads exceeding `4096` bytes clear the frame buffer safely, log a framing error, and reset for the next clean frame.

---

## 4. Reference Firmware & Pending Hardware Tasks

Reference Arduino-ESP32 sketch: [`hardware/esp32_ble_example.ino`](../hardware/esp32_ble_example.ino)

**Steps when physical ESP32 hardware arrives (PENDING HARDWARE INTEGRATION):**
1. Confirm final `DEVICE_NAME`, `SERVICE_UUID`, and `CHARACTERISTIC_UUID` with Submodules 1 & 2 and update `lib/config/ble_config.dart` (or Settings UI). Keep 128-bit UUIDs lowercase for Web Bluetooth compatibility.
2. Replace `simulatedSignal` / `simulatedCurrentUa` in `esp32_ble_example.ino` with real LMP91000 / ADC outputs (or copy the GATT server setup into the production firmware). If bidirectional commands from the dashboard are needed later, add `BLECharacteristic::PROPERTY_WRITE` to the characteristic or define a dedicated command characteristic.
3. **Web Bluetooth Verification (Chrome / Edge at `http://127.0.0.1:8080/`):** Open **Device Connection** in Google Chrome or Microsoft Edge, verify **Bluetooth Environment Diagnostics** reports `Supported` & `Secure Context`, click **Scan BLE Devices**, choose `MICROGLU_ESP32` in the browser picker, confirm **Subscribed (NOTIFY)** and live RX packets, and power-cycle the ESP32 to confirm `gattserverdisconnected` detection.
4. **Android APK Verification:** Flash ESP32, install `app-release.apk`, and test BLE scan/connect/notify on a physical Android phone following `docs/TESTING_CHECKLIST.md`.

---

## 5. Configurable Scheduled Measurement Cadence (`1800s–7200s`) & BLE Sync

Instead of fixed 2-second streaming into persistent history, the Flutter app and reference `esp32_ble_example.ino` firmware synchronize **actual sensor measurement timing** over the existing configurable characteristic (`12345678-1234-1234-1234-123456789001`):
- **App -> ESP32 Write Command (UTF-8 JSON + `\n`)**:
  `{"cmd":"set_interval","interval_seconds":1800}` *(production supports `1800` = 30 min, `3600` = 1 hr default, `5400` = 1 hr 30 min, `7200` = 2 hrs; set `#define MICROGLU_DEV_10S_TEST 1` only for temporary 10-second hardware bench testing and restore `0` afterward)*
- **ESP32 -> App Confirmation Notification**:
  `{"type":"interval_ack","interval_seconds":1800,"status":"confirmed"}`
- **ESP32 State Machine & Serial Debug Logs**:
  - `[SCHEDULE] New interval: <sec> seconds` (logged when setting/updating interval)
  - `[SENSOR] Waiting for scheduled measurement` (logged once per waiting period; no 2-second spam)
  - `[SENSOR] Measurement started` -> single hardware read -> `[SENSOR] Measurement completed`
  - `[BLE] Sending scheduled measurement` -> UTF-8 JSON BLE notification
- **Strict Interval-Only Measurement (No 2s/5s Loop)**: Upon connect or interval change, ESP32 keeps BLE connection maintenance separate, resets its timer, enters `STATE_WAITING`, waits the full selected interval (`30m`/`1h`/`1h30m`/`2h`), takes one measurement, notifies Flutter once, and returns to `STATE_WAITING`. Flutter listens passively without periodic `readCharacteristic()` polling or silent 2s fallback timers. Stale-data warnings trigger only past `selectedInterval + 30s` communication grace; ordinary heartbeats never create readings.
