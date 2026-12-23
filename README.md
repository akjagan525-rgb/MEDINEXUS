# MicroGlu – Smart Sweat-Based Glucose Monitoring System

**Complete Team Project** (`microglu_app`)  
**Stack:** Flutter, Dart, Android, `flutter_blue_plus`, SQLite (`sqflite`), `provider`, `fl_chart`

> **Mandatory Safety & Research Disclaimer:** MicroGlu is an experimental sweat-sensing research prototype. Sensor readings are not clinically validated blood glucose measurements and must not be used for medical diagnosis or treatment decisions. Raw electrochemical outputs are displayed in `sensor units` unless a validated hardware calibration protocol is implemented and confirmed.

---

## 1. Medical IoT SaaS Design System & Theme Configuration

Defined in `lib/config/app_config.dart` (with `Inter` webfont configured in `web/index.html` and offline system fallback):

- **Primary Background:** `#FFFFFF` (`AppConfig.primaryBackground`)
- **Fixed Left Sidebar / Brand Navy:** `#142238` (`AppConfig.sidebarNavy`)
- **Primary Accent:** Teal `#0DAB96` (`AppConfig.primaryTeal`)
- **Secondary Accent:** Soft Blue `#4779B8` (`AppConfig.secondaryBlue`)
- **Subtle Card Surface & Borders:** Off-white `#F7FAFC` (`AppConfig.subtleCardBg`) with `1px` `#E2E8F0` borders (`AppConfig.borderTint`) and `16px` rounded corners (`AppConfig.cardRadius`)
- **Theme Presets (`MicroGluThemeStyle`):** Switchable in **Settings → Workspace Surface Theme** (`Clinical White` and `Soft Clinical Slate`) and persisted via `SharedPreferences`.

---

## 2. Updated Screen Structure & Reusable Widgets

### Adaptive Shell (`lib/main.dart`)
- **Desktop & Laptop (`>= 1024px`, verified at `1440px` & `1366px`)**: Fixed `256px` deep-navy (`#142238`) sidebar (`_NavySidebar`), `68px` top header bar (`_TopHeaderBar`) with page title/subtitle, stale-telemetry alert pill, connection status pill (`BLE HARDWARE` / `OLD DATA` / `OFFLINE`), global threshold & disconnection alert banners, and profile quick access to Settings.
- **Tablet (`640–1023px`, verified at `768px`)**: Top header menu button opening the matching `#142238` navigation `Drawer`.
- **Mobile (`< 640px`, verified at `390px`)**: Top header + drawer + bottom `NavigationBar`.

### Screens (`lib/screens/`)
1. `splash_screen.dart` — Startup branding with shared `MicroGluBrandLogo` molecular emblem.
2. `dashboard_screen.dart` — Welcome banner (`Welcome to MicroGlu`), **Add Manual Reading** button, **Current Alert Status** card (`READING WITHIN CONFIGURED RANGE` / `HIGH READING DETECTED` / `LOW READING DETECTED` with `Stop Alarm`, `Acknowledge`, and `Test Alarm`), explicit Data Scope selector (`All readings`, `Old data`, `Manual readings`, `BLE hardware readings`), Old Data `Start` / `Pause` / `Reset` bar, KPI summary cards, `LiveSensorChart`, device status card, and `Recent Readings` (scheduled collection runs silently in the background without cluttering the Dashboard).
3. `live_monitoring_screen.dart` — Large sensor readout, `HourlyScheduleCard` (`Scheduled BLE Collection` countdown & official reading status), `Start / Stop Monitoring` stream controls, measured `Sampling Interval`, `Last Packet Received`, `Data Freshness Indicator` & overdue/stale warning banner, range alert status, `LiveSensorChart`, and split `Parsing Errors` / `Storage Errors` diagnostics.
4. `device_connection_screen.dart` — Simplified single-flow **MicroGlu Bluetooth Connection** interface with unrestricted BLE discovery (`acceptAllDevices: true` + configurable/standard `optionalServices`), `Scan BLE Devices`, `Stop Scan`, discovered device list with RSSI, `Connect` / `Disconnect` / `Reconnect`, `ConnectionStatusCard`, GATT service/characteristic inspector (`Read` / `Write` / `Subscribe`), diagnostics, and communication logs.
5. `history_screen.dart` — Search box, sort order (`Newest`, `Oldest`, `Highest Value`, `Lowest Value`), date range & 4 source filters (`All readings`, `Old data`, `Manual readings`, `BLE hardware readings`), Alert Status per reading (`NORMAL`, `HIGH`, `LOW`), persisted **Alert History** section, persisted **Missed Hourly Intervals** log (`missed_intervals`), trend chart, responsive `DataTable` / mobile cards, and CSV export (`Save / Share File` + `Copy CSV`).
6. `settings_screen.dart` — **Reading Range & Alerts** (editable Lower/Upper limits defaulting to example `100` & `150` with `lower < upper` validation & `Test Alarm`), **Old Data Playback** (`Start` / `Pause` / `Reset`), **Sensor Reading Interval** selector (`30 min / 1800s`, default `1 hr / 3600s`, `1 hr 30 min / 5400s`, `2 hrs / 7200s` with BLE GATT write synchronization & ESP32 confirmation status), configurable provisional BLE GATT contract (`MICROGLU_ESP32` + UUID validation), Workspace Surface Theme preset, data management, and `About MicroGlu` (`Complete Team Project`).

### New & Updated Reusable Widgets (`lib/widgets/`)
- `microglu_brand_logo.dart` — Shared molecular sweat-biosensor emblem across Splash, Sidebar, and About.
- `app_surface_card.dart` — Standardized `16px` rounded healthcare card with subtle shadow, `1px` border, and desktop hover highlight.
- `kpi_stat_card.dart` — Fixed-proportion KPI card with status pill and click navigation.
- `skeleton_box.dart` — `SkeletonBox` and `HistorySkeletonView` loading states.
- `hourly_schedule_card.dart` — 1-hour automatic `BLE HARDWARE` countdown, latest official reading, missed-interval summary, and `DEVICE DISCONNECTED` status card.
- `connection_status_card.dart`, `sensor_value_card.dart`, `live_sensor_chart.dart`, `reading_history_tile.dart`, `manual_reading_dialog.dart`.

---

## 2B. Configurable Scheduled BLE Collection & Android Backgrounding

- **Selectable Intervals (`SensorReadingInterval`)**: `30 Minutes` (`1800 s`), `1 Hour` (`3600 s`, default), `1 Hour 30 Minutes` (`5400 s`), or `2 Hours` (`7200 s`) stored locally and applied synchronously to **BOTH** `OLD DATA` simulated reading generation (`SensorDataService.updateOldDataInterval`) and `ESP32 BLE HARDWARE` measurements (`{"cmd":"set_interval","interval_seconds":...}` -> `interval_ack`). Changing the interval cancels previous schedules cleanly without creating duplicate readings.
- **Zero 2s / 5s Continuous Sensor Polling**: Neither `OLD DATA` nor `BLE HARDWARE` uses a 2-second or 5-second generation loop. Both schedules advance strictly once per configured interval (`AppConfig.oldDataSamplingInterval = Duration(hours: 1)` default), ignore refresh-induced generation, and preserve restart schedules via `SharedPreferences`. [esp32_ble_example.ino](hardware/esp32_ble_example.ino) uses an explicit non-blocking state machine (`STATE_WAITING` -> `STATE_MEASURING` -> `STATE_SENDING`) with `[SCHEDULE]` / `[SENSOR]` / `[BLE]` serial logs.
- **Dashboard Summary & Overdue Checks**: Dashboard **Summary** displays active **Sensor Interval**, **Latest OLD DATA** with timestamp, **Latest BLE HARDWARE** with timestamp, and **Next Scheduled** timestamps without extra panels. `MANUAL` entries remain unrestricted anytime. Disconnected BLE devices show **`DEVICE DISCONNECTED`**, generate zero fake hardware readings or catch-up bursts, record missed intervals in SQLite `missed_intervals` (`databaseVersion = 3`), and automatically resync the interval on reconnect.
- **Independent Sources**: `MANUAL` entries and `OLD DATA` remain unrestricted by the scheduled BLE interval.
- **Android Backgrounding (`MicroGluHourlyScheduler.kt`)**: Uses `MicroGluHourlyForegroundService` (`FOREGROUND_SERVICE_CONNECTED_DEVICE`) and `AlarmManager` Doze-safe wakeups wired through `MainActivity.kt` (`com.microglu.microglu_app/hourly_scheduler`) so hourly wakeups survive app backgrounding and screen locking on Android.

---

## 3. Dependencies

Direct Web Bluetooth browser interop (`lib/services/web_bluetooth_adapter_web.dart`) uses `package:web` (`^1.1.2`, already cached in `pubspec.lock`) and `dart:js_interop` alongside the existing dependencies (`fl_chart`, `flutter_blue_plus`, `intl`, `path`, `path_provider`, `permission_handler`, `provider`, `shared_preferences`, `sqflite`, plus `flutter_lints` and `sqflite_common_ffi` for tests). On Flutter Web, `web/index.html` links Google Fonts `Inter` with system sans-serif fallback.

---

## 4. Verification & Hardware Status

- **Software & Responsive UI Verified**: `flutter pub get --offline`, `flutter analyze --no-fatal-infos` (`0` errors, `0` warnings), all automated unit & responsive widget tests (`1440px`, `1366px`, `768px`, `390px`), `flutter build web`, and `flutter build apk --release`.
- **Hardware Status**: Physical ESP32 BLE telemetry, LMP91000/biosensor ADC calibration, and on-device physical Android APK radio verification require attached hardware.

```powershell
cd C:\Users\Asus\.gemini\antigravity\scratch\microglu_app
flutter pub get --offline
flutter analyze --no-fatal-infos
flutter test
flutter build web
flutter build apk --debug
flutter build apk --release
```

Further documentation:
- [docs/ESP32_INTEGRATION.md](docs/ESP32_INTEGRATION.md)
- [docs/TESTING_CHECKLIST.md](docs/TESTING_CHECKLIST.md)
- [docs/BUILD_AND_TROUBLESHOOTING.md](docs/BUILD_AND_TROUBLESHOOTING.md)

---

## 5. GitHub & Netlify Web Deployment

- **Release Web Build:** `flutter build web --release` outputs to `build/web`.
- **Netlify Configuration:** [netlify.toml](netlify.toml) and `web/_redirects` configure `publish = "build/web"`, SPA `200` fallback routing, HTTPS headers, and `Permissions-Policy: bluetooth=(self)`.
- **CI/CD Workflow:** [.github/workflows/deploy.yml](.github/workflows/deploy.yml) automatically runs `flutter pub get`, `flutter analyze --no-fatal-infos`, `flutter test`, `flutter build web --release`, and deploys `build/web` to Netlify on every push to `main` using repository secrets `NETLIFY_AUTH_TOKEN` and `NETLIFY_SITE_ID`.
- **Browser Web Bluetooth Support:** Supported on HTTPS desktop/Android Chrome and Microsoft Edge (`navigator.bluetooth.requestDevice()` requires a user click; background scanning, RSSI, Bluetooth Classic, and Android Peripheral server mode are unavailable in web browsers and require the Android APK).
