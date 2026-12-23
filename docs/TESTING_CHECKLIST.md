# MicroGlu Testing Checklist & Verification Report

**Project:** MicroGlu – Smart Sweat-Based Glucose Monitoring System (`microglu_app`)  
**Scope:** Complete Team Project

---

## 1. Automated Unit & Responsive Breakpoint Test Results

All automated tests run **without** physical ESP32 hardware using `sqflite_common_ffi`, `SharedPreferences` mocks, and a mockable `BleAdapter` abstraction (`test/services/ble_service_test.dart`):

| Test Suite | Covered Scenarios | Status |
|---|---|---|
| `test/utils/data_parser_test.dart` | Single complete JSON, fragmented multi-packet reassembly, newline-delimited & back-to-back batches, buffer overflow + recovery, missing optional fields, invalid string & out-of-bounds epoch timestamps, malformed JSON, missing/non-numeric `sensor_value` & invalid `current`, hardware battery/calibration pass-through, `interval_ack` & `heartbeat` packet recognition | **Executed & Passed** |
| `test/services/database_service_test.dart` | In-memory & real-file SQLite persistence across `close()` and reopen, `OLD DATA` vs `MANUAL` vs `BLE HARDWARE` isolation, `alert_events` alert history persistence & acknowledgment, `missed_intervals` persistence & clearing, date filtering, CSV export formatting, selective `OLD DATA` clearing | **Executed & Passed** |
| `test/services/ble_service_test.dart` | Duplicate scan suppression & `MICROGLU_ESP32` prioritization, BT disabled & permanently denied permissions, connection timeout handling, GATT telemetry/battery stream delivery, unexpected disconnect auto-reconnect & manual disconnect cancellation | **Executed & Passed** |
| `test/providers/sensor_provider_test.dart` | Old Data startup & live history sync, duplicate timer suppression, `100`–`150` initial range limit defaults & persistence across restarts, `HIGH READING DETECTED` / `LOW READING DETECTED` / `READING WITHIN CONFIGURED RANGE`, manual reading validation & evaluation, alarm `Stop Alarm` / `Acknowledge` / `Test Alarm`, disconnection & auto-reconnect alert lifecycle, synchronized `OLD DATA` + `BLE HARDWARE` `SensorReadingInterval` (`30 min / 1800s`, `1 hr / 3600s`, `1 hr 30 min / 5400s`, `2 hrs / 7200s`) scheduling (zero 2s loops, zero duplicate on switch/restart/refresh, 10s dev bench tests + production restoration), BLE write + ESP32 confirmation, heartbeat filtering, overdue grace (`+30s`) stale warning, reconnect sync & missed interval logging | **Executed & Passed** |
| `test/widgets/app_smoke_test.dart` | Responsive layout & navigation smoke tests with zero `RenderFlex` overflows across **Desktop (`1440px`)**, **Laptop (`1366px`)**, **Tablet (`768px` drawer)**, and **Mobile (`390px` bottom navigation)**: `Welcome to MicroGlu`, Manual Reading validation & High Alert trigger, Dashboard clean without Hourly Collection panel, Live Monitoring `Scheduled BLE Collection` & Start/Stop, unified Device Connection, History 4 source filters, Alert History & `Missed Hourly Intervals`, Settings `Reading Range & Alerts`, `Sensor Reading Interval` (`30 min`, `1 hr`, `1 hr 30 min`, `2 hrs`), & `About MicroGlu` | **Executed & Passed** |

---

## 2. Physical Android & ESP32 Verification Checklist (PENDING HARDWARE INTEGRATION)

> Physical Android BLE radio testing and live ESP32 + biosensor hardware integration have **NOT** yet been performed because physical ESP32/biosensor hardware are not available yet. Use this checklist when hardware arrives:

| # | Test Scenario | Procedure | Expected Result | Status |
|---|---|---|---|---|
| 1 | **App Launches on Phone** | Install `app-debug.apk` or `app-release.apk` and open MicroGlu. | Splash screen transitions to Dashboard with **Welcome to MicroGlu** and **OLD DATA** playback. | **PENDING PHYSICAL ANDROID TEST** |
| 2 | **BLE Permission Prompts** | Open **Device Connection** → **Scan BLE Devices** on Android 12+ and <=11. | Grants Nearby Devices (or Location on <=11) cleanly. | **PENDING PHYSICAL ANDROID TEST** |
| 3 | **Bluetooth Disabled Detection** | Turn phone Bluetooth OFF and tap **Scan BLE Devices**. | Red BT disabled banner + `Turn On` prompt shown safely. | **PENDING PHYSICAL ANDROID TEST** |
| 4 | **Scan Finds `MICROGLU_ESP32`** | Power on ESP32 running firmware and scan on Android phone. | `MICROGLU_ESP32` appears with **`MICROGLU TARGET`** badge & RSSI. | **PENDING HARDWARE INTEGRATION** |
| 5 | **Connect & GATT Discovery** | Tap **Connect** next to `MICROGLU_ESP32`. | GATT Inspector updates to **`Subscribed (NOTIFY)`**; Old Data pauses. | **PENDING HARDWARE INTEGRATION** |
| 6 | **Live Notifications & Freshness** | Watch **Live Monitoring** during continuous 2s ESP32 packets. | `BLE HARDWARE` readout, sampling interval, `Telemetry Fresh` banner update live. | **PENDING HARDWARE INTEGRATION** |
| 7 | **Stale Data Warning** | Pause ESP32 packets past configured timeout (`10s`). | Red **Stale Data Warning** highlights elapsed silence without faking live status. | **PENDING HARDWARE INTEGRATION** |
| 8 | **Malformed JSON & Recovery** | Send `{"sensor_value":` followed by valid JSON from ESP32. | `Parsing Errors` increments safely; next valid packet renders. | **PENDING HARDWARE INTEGRATION** |
| 9 | **SQLite Restart Persistence** | Record readings, force-close app, reopen **History**. | Stored readings persist; date range, search & sort filters work. | **PENDING PHYSICAL ANDROID TEST** |
| 10 | **Android CSV File Share** | Open **History** → **Export CSV** → **Save / Share File**. | Saves `.csv` with `reading_id`, `OLD DATA`/`MANUAL`/`BLE HARDWARE` source & opens Android Share Sheet. | **PENDING PHYSICAL ANDROID TEST** |
| 11 | **Unexpected Drop & Reconnect** | Power-cycle ESP32 without tapping Disconnect. | `Reconnecting (Attempt X/3)` restores GATT subscription automatically. | **PENDING HARDWARE INTEGRATION** |
| 12 | **Manual Disconnect Stops Retry** | Tap **Disconnect** during link or retry. | Cancels retries cleanly and updates status to `Disconnected`. | **PENDING HARDWARE INTEGRATION** |
| 13 | **Configurable Interval Sync (`30m`–`2h`) & Overdue Check** | Select `30 min`, `1 hr`, `1 hr 30 min`, and `2 hrs` in Settings with ESP32 connected, then disconnect past a due tick. | ESP32 receives `set_interval`, replies with `interval_ack`, triggers measurements at chosen cadence, warns overdue only past `interval + 30s`, and logs missed slots cleanly when off. | **PENDING HARDWARE INTEGRATION** |
