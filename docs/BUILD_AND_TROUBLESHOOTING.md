# Android & Web Configuration, Build, Troubleshooting & Known Limitations

**Project:** MicroGlu – Smart Sweat-Based Glucose Monitoring System  
**Attribution:** Complete Team Project

---

## 1. Theme, Assets & Android Configuration Summary

- **UI Theme & Typography (`lib/config/app_config.dart`, `web/index.html`)**:
  - Primary `#FFFFFF` background, `#142238` deep-navy sidebar, `#0DAB96` teal primary accent, `#4779B8` soft blue secondary accent, `#F7FAFC` subtle cards with `16px` rounded corners and `1px` `#E2E8F0` borders.
  - `Inter` font stack loaded in `web/index.html` with local sans-serif fallbacks.
  - Selectable `MicroGluThemeStyle` presets (`Clinical White` and `Soft Clinical Slate`) persisted in `SharedPreferences`.
- **`android/app/src/main/AndroidManifest.xml`**:
  - `<uses-feature android:name="android.hardware.bluetooth_le" android:required="false" />`
  - Android 12+ (`API 31+`): `BLUETOOTH_SCAN` (`android:usesPermissionFlags="neverForLocation"`) and `BLUETOOTH_CONNECT`.
  - Android 11 and below (`API <= 30`): `BLUETOOTH`, `BLUETOOTH_ADMIN`, `ACCESS_FINE_LOCATION` (`maxSdkVersion="30"`), and `ACCESS_COARSE_LOCATION` (`maxSdkVersion="28"`).
  - `androidx.core.content.FileProvider` (`${applicationId}.fileprovider`) backed by `res/xml/file_paths.xml` for native CSV file sharing.
- **`android/app/build.gradle.kts`**:
  - `minSdk = 24`, `compileSdk = 36`, `targetSdk = 35`.
  - Reads `android/key.properties` (`microglu-release.jks`) for release signing if present; falls back safely to debug signing when gitignored keystore files are absent.
  - Configures ProGuard (`proguard-rules.pro`) preserving `flutter_blue_plus` classes.

---

## 2. Build & Run Instructions

### Dependencies, Static Analysis & Automated Tests
```powershell
cd C:\Users\Asus\.gemini\antigravity\scratch\microglu_app
flutter pub get --offline
flutter analyze --no-fatal-infos
flutter test
```

### Web Dashboard Build & Local Laptop Launch
```powershell
flutter build web
dart tool\serve_web.dart build\web 8080
```
Or double-click `Open_MicroGlu_On_Laptop.bat` and open `http://127.0.0.1:8080/` in Chrome or Edge.

### Android Debug & Release APKs
```powershell
flutter build apk --debug
flutter build apk --release
```
- Debug APK output: `build\app\outputs\flutter-apk\app-debug.apk`
- Release APK output: `build\app\outputs\flutter-apk\app-release.apk`
- Install on a USB-connected physical Android phone (`USB Debugging` enabled): `flutter install` or `adb install -r build\app\outputs\flutter-apk\app-release.apk`

---

## 3. Android Native vs Web Bluetooth, Classic Bluetooth & Capacitor Architecture Note

1. **Android Native BLE (`flutter_blue_plus`)**: The Android APK (`app-debug.apk` / `app-release.apk`) uses native `BluetoothLeScanner` / `BluetoothGatt` rather than WebView/Web Bluetooth, querying exact `Build.VERSION.SDK_INT` via `com.microglu.microglu_app/android_ble_info`:
   - **Android 12+ (API 31+)**: Requests `BLUETOOTH_SCAN` (`neverForLocation`) + `BLUETOOTH_CONNECT` and scans with `androidCheckLocationServices: false` so GPS/Location need not be turned on.
   - **Android 11 & earlier (API <= 30)**: Requests `ACCESS_FINE_LOCATION` and verifies system Location Services are enabled before starting `BluetoothLeScanner`.
2. **Native Android Bluetooth Classic (`BR/EDR` & `RFCOMM SPP`) — Architecture Evaluation**:
   - **Why Native Flutter Android Kotlin Instead of Rewriting to Capacitor**: Converting this Flutter/Dart project to a Capacitor JavaScript shell would require discarding the existing Flutter UI, `fl_chart`, SQLite `sqflite` persistence, Provider state, and `flutter_blue_plus` GATT pipeline. Because Flutter compiles directly to an Android APK with native Kotlin platform channels (`MainActivity.kt` -> `MicroGluClassicBluetoothManager.kt`), MicroGlu achieves direct native Android `BluetoothAdapter.startDiscovery()` + `BluetoothDevice.createRfcommSocketToServiceRecord(00001101-...)` **inside the existing APK** while preserving 100% of existing BLE/ESP32 features.
   - **Strict Protocol Separation**: Bluetooth Classic (`ClassicBluetoothService` / `ClassicBluetoothProvider`) and BLE (`BleService` / `BleProvider`) never share state or sockets. Classic devices without SPP (such as A2DP headphones or HID keyboards) can be discovered and their device type/class/SDP UUIDs inspected, but they do not accept arbitrary serial RFCOMM connections unless they expose Serial Port Profile (`0x1101`).
3. **Web Bluetooth on Browsers (`WebBluetoothBleAdapter`) & Honest Limitations**:
   - Works on desktop/Android Google Chrome and Microsoft Edge over HTTPS or `http://127.0.0.1` via `navigator.bluetooth.requestDevice({ acceptAllDevices: true, optionalServices: [...] })`, including MicroGlu's provisional UUID and common Bluetooth SIG GATT services (`0x1800`–`0x1822`, Nordic UART, `0xFFE0`).
   - Web Bluetooth is **not** supported in Mozilla Firefox, iOS Safari/WebKit, or embedded Android WebViews — use the native Android APK on mobile phones.
   - **Web Bluetooth does NOT support Bluetooth Classic (`BR/EDR`, paired device listing, RFCOMM/SPP, or audio profiles)** by W3C browser security specification. Selecting **Classic Bluetooth (APK Only)** in the web UI explicitly explains this limitation.
4. **Note on Discoverability**: Enabling Bluetooth in Android settings allows the phone to **scan** nearby BLE peripherals (`MICROGLU_ESP32`), but does **not** make a phone advertise itself as a BLE peripheral unless running a dedicated GATT server app or the built-in **Android Phone BLE Peripheral Test Mode** (`MicroGluBlePeripheralServer.kt`).
5. **Physical Hardware Pending**: Real ESP32 BLE telemetry, physical Android phone BLE/Classic testing, and LMP91000 sweat-glucose calibration remain **PENDING HARDWARE INTEGRATION / ON-DEVICE TESTING**.
6. **Provisional BLE UUIDs**: `MICROGLU_ESP32`, `12345678-1234-1234-1234-123456789000`, and `12345678-1234-1234-1234-123456789001` are placeholders until confirmed with the hardware team. Raw electrochemical outputs remain displayed in `sensor units`.

---

## 4. Common Troubleshooting

| Symptom | Likely Cause | Fix |
|---|---|---|
| **No devices appear in scan** | Bluetooth Off, Location Off on Android <= 11, ESP32 advertising Classic BT instead of BLE, or running on unsupported browser | On Android <= 11 tap **Enable Location**; confirm ESP32 advertises BLE (`BLEDevice::init`); on browsers use Chrome/Edge at `http://127.0.0.1:8080/`. |
| **`N` devices detected, list shows 0** | `Highlight / Filter MicroGlu Target Only` enabled while peripherals don't advertise `MICROGLU_ESP32` | Tap **Show All Nearby Devices** on **Device Connection** or toggle off the target filter. |
| **GATT Service / Characteristic error** | Mismatched UUIDs or stale Android GATT cache | Confirm provisional UUIDs match ESP32 firmware in **Settings**; toggle Android Bluetooth off/on to clear GATT cache. |
| **Connected, no readings updating** | Telemetry characteristic missing `BLE2902` CCCD descriptor or `PROPERTY_NOTIFY` | Ensure firmware includes `addDescriptor(new BLE2902())` and `PROPERTY_NOTIFY`. |
| **Stale Data Warning active** | No new packet arrived within configured timeout (or monitoring paused) | Check ESP32 power/loop, tap **Start Monitoring** if paused, or adjust timeout in **Settings**. |
| **Native Windows desktop `.exe` build fails** | Visual Studio `"Desktop development with C++"` workload not installed | Use Android APK (`app-debug.apk`/`app-release.apk`) or Web dashboard (`Open_MicroGlu_On_Laptop.bat`). |
