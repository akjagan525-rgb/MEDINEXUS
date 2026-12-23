// MicroGlu BLE Interface Reference Example (ESP32 Arduino)
// ===========================================================
// Complete Team Project – BLE & Mobile Application Integration Contract
//
// MEASUREMENT & STORAGE ARCHITECTURE:
// - Physical sensor measurement frequency is FIXED at 3 minutes (180 seconds).
// - Every 180 seconds, the ESP32 activates once, takes one measurement, and
//   transmits the reading over BLE notifications while keeping BLE connected.
// - Between measurements, ESP32 stays idle in STATE_WAITING (zero 2s loops
//   and zero continuous polling).
// - History storage frequency (30m / 1h / 1h30m / 2h) is managed separately by
//   the Flutter application.
// - IMPORTANT HARDWARE BOUNDARY NOTICE:
//   Replace ONLY `performScheduledMeasurement()` with actual LMP91000 / ADC
//   acquisition from the sweat biosensor hardware once assembled.
// - Set `#define MICROGLU_DEV_10S_TEST 1` ONLY during short bench verification
//   (uses 10 seconds), then restore to `0` (180 seconds) for production.

#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <stdlib.h>
#include <string.h>

#define MICROGLU_DEV_10S_TEST 0

// ---------------------------------------------------------------------------
// Configurable BLE Contract (Must match lib/config/ble_config.dart / Settings)
// Status: PROVISIONAL PLACEHOLDER CONTRACT
// ---------------------------------------------------------------------------
static const char* DEVICE_NAME         = "MICROGLU_ESP32";
static const char* SERVICE_UUID        = "12345678-1234-1234-1234-123456789000";
static const char* CHARACTERISTIC_UUID = "12345678-1234-1234-1234-123456789001";

enum MeasurementState {
  STATE_IDLE,
  STATE_WAITING,
  STATE_MEASURING,
  STATE_SENDING
};

// Fixed Sensor Measurement Interval: 3 minutes (180 seconds) in production,
// or 10 seconds during temporary bench verification when MICROGLU_DEV_10S_TEST == 1.
#if MICROGLU_DEV_10S_TEST
static const unsigned long MEASUREMENT_INTERVAL_SECONDS = 10UL;
#else
static const unsigned long MEASUREMENT_INTERVAL_SECONDS = 180UL;
#endif
static const unsigned long long MEASUREMENT_INTERVAL_MS =
    static_cast<unsigned long long>(MEASUREMENT_INTERVAL_SECONDS) * 1000ULL;

// Optional History storage interval preference echoed back to mobile app
// (does NOT slow down or alter the fixed 3-minute hardware measurement schedule).
static unsigned long hostStorageIntervalSeconds = 3600UL;

BLECharacteristic* dataCharacteristic = nullptr;
bool deviceConnected = false;
bool oldDeviceConnected = false;

MeasurementState sensorState = STATE_IDLE;
unsigned long long totalElapsedMs = 0ULL;
unsigned long lastTickMs = 0UL;
unsigned long long scheduleStartMs = 0ULL;

// ---------------------------------------------------------------------------
// Simulated Test Signal State (REPLACE WITH REAL HARDWARE OUTPUT LATER)
// ---------------------------------------------------------------------------
float simulatedSignal = 125.60f;
float simulatedCurrentUa = 0.850f;

static bool isAllowedStorageIntervalSeconds(unsigned long sec) {
  return sec == 1800UL || sec == 3600UL || sec == 5400UL || sec == 7200UL;
}

static void sendIntervalAck(unsigned long storageSec) {
  if (!deviceConnected || dataCharacteristic == nullptr) return;
  char ackPayload[160];
  snprintf(
    ackPayload,
    sizeof(ackPayload),
    "{\"type\":\"interval_ack\",\"interval_seconds\":%lu,\"measurement_interval_seconds\":%lu,\"status\":\"confirmed\"}\n",
    storageSec,
    MEASUREMENT_INTERVAL_SECONDS
  );
  dataCharacteristic->setValue(
    reinterpret_cast<uint8_t*>(ackPayload),
    strlen(ackPayload)
  );
  dataCharacteristic->notify();
}

static void performScheduledMeasurement() {
  Serial.println("[SENSOR] Measurement started");

  // =========================================================================
  // STEP 1 (PENDING HARDWARE INTEGRATION):
  // Activate and sample the LMP91000 potentiostat / ESP32 ADC ONCE here when
  // the 1-minute timer expires. Never sample inside loop() between waits.
  // =========================================================================
  simulatedSignal += 0.45f;
  if (simulatedSignal > 132.0f) simulatedSignal = 122.0f;
  simulatedCurrentUa = (simulatedSignal - 80.0f) * 0.018f;

  Serial.println("[SENSOR] Measurement completed");
}

static void sendScheduledMeasurementBle() {
  if (!deviceConnected || dataCharacteristic == nullptr) return;

  const char* operationalStatus = "simulated_test";
  char payload[224];
  snprintf(
    payload,
    sizeof(payload),
    "{\"packet_type\":\"measurement\",\"sensor_value\":%.2f,\"current\":%.3f,\"measurement_interval_seconds\":%lu,\"status\":\"%s\"}\n",
    simulatedSignal,
    simulatedCurrentUa,
    MEASUREMENT_INTERVAL_SECONDS,
    operationalStatus
  );

  Serial.println("[BLE] Sending scheduled 3-min measurement");
  dataCharacteristic->setValue(
    reinterpret_cast<uint8_t*>(payload),
    strlen(payload)
  );
  dataCharacteristic->notify();
}

static void enterWaitingState() {
  scheduleStartMs = totalElapsedMs;
  sensorState = STATE_WAITING;
  Serial.print("[SENSOR] Waiting ");
  Serial.print(MEASUREMENT_INTERVAL_SECONDS);
  Serial.println("s for next scheduled measurement");
}

class MicroGluServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer* server) override {
    deviceConnected = true;
    Serial.println("[BLE] Central connected (keeping BLE active between 3-min reads).");
  }

  void onDisconnect(BLEServer* server) override {
    deviceConnected = false;
    Serial.println("[BLE] Central disconnected.");
  }
};

class MicroGluCharacteristicCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* characteristic) override {
    String rx = characteristic->getValue();
    if (rx.length() == 0) return;

    // Host may share its DB storage preference:
    // {"cmd":"set_interval","interval_seconds":3600}
    // Note: Physical sensor measurement stays fixed at 60 seconds.
    if (rx.indexOf("set_interval") >= 0 || rx.indexOf("set_storage_interval") >= 0) {
      int idx = rx.indexOf("\"interval_seconds\"");
      if (idx >= 0) {
        int colon = rx.indexOf(':', idx);
        if (colon >= 0) {
          unsigned long requested = strtoul(rx.substring(colon + 1).c_str(), nullptr, 10);
          if (isAllowedStorageIntervalSeconds(requested)) {
            hostStorageIntervalSeconds = requested;
            Serial.print("[STORAGE] App DB storage interval: ");
            Serial.print(hostStorageIntervalSeconds);
            Serial.print("s | Fixed measurement interval: ");
            Serial.print(MEASUREMENT_INTERVAL_SECONDS);
            Serial.println("s");
            sendIntervalAck(hostStorageIntervalSeconds);
          }
        }
      }
    }
  }
};

void setup() {
  Serial.begin(115200);
  Serial.println("[MicroGlu] Booting ESP32 BLE peripheral (fixed 3-min sensor measurement)...");

  // 1. Initialize BLE peripheral with configurable advertised device name.
  BLEDevice::init(DEVICE_NAME);
  BLEDevice::setMTU(128);

  // 2. Create BLE GATT Server and attach connect/disconnect callbacks.
  BLEServer* server = BLEDevice::createServer();
  server->setCallbacks(new MicroGluServerCallbacks());

  // 3. Create MicroGlu Service & Read/Write/Notify Telemetry + Config Characteristic.
  BLEService* service = server->createService(SERVICE_UUID);
  dataCharacteristic = service->createCharacteristic(
    CHARACTERISTIC_UUID,
    BLECharacteristic::PROPERTY_READ |
    BLECharacteristic::PROPERTY_WRITE |
    BLECharacteristic::PROPERTY_NOTIFY
  );

  // CRITICAL: BLE2902 CCCD is mandatory for BLE notification subscription.
  dataCharacteristic->addDescriptor(new BLE2902());
  dataCharacteristic->setCallbacks(new MicroGluCharacteristicCallbacks());
  dataCharacteristic->setValue(
    "{\"type\":\"heartbeat\",\"measurement_interval_seconds\":180,\"status\":\"waiting\"}"
  );

  service->start();

  // 4. Start passive BLE advertising (BLE maintenance independent from schedule).
  BLEAdvertising* advertising = BLEDevice::getAdvertising();
  advertising->addServiceUUID(SERVICE_UUID);
  advertising->setScanResponse(true);
  advertising->setMinPreferred(0x06);
  advertising->setMinPreferred(0x12);
  BLEDevice::startAdvertising();

  lastTickMs = millis();
  Serial.print("[SCHEDULE] Fixed sensor measurement interval: ");
  Serial.print(MEASUREMENT_INTERVAL_SECONDS);
  Serial.println(" seconds");
}

void loop() {
  unsigned long nowMs = millis();
  unsigned long deltaMs = nowMs - lastTickMs; // Wrap-safe elapsed ms
  lastTickMs = nowMs;
  totalElapsedMs += deltaMs;

  // Separate BLE connection / advertising maintenance.
  if (!deviceConnected && oldDeviceConnected) {
    BLEDevice::startAdvertising();
    Serial.println("[BLE] Restarted advertising for reconnection.");
    oldDeviceConnected = deviceConnected;
    sensorState = STATE_IDLE;
  }
  if (deviceConnected && !oldDeviceConnected) {
    oldDeviceConnected = deviceConnected;
    if (sensorState == STATE_IDLE) {
      enterWaitingState();
    }
  }

  // Non-blocking 3-minute measurement state machine: ZERO 2s loop or polling.
  if (deviceConnected &&
      sensorState == STATE_WAITING &&
      (totalElapsedMs - scheduleStartMs >= MEASUREMENT_INTERVAL_MS)) {
    sensorState = STATE_MEASURING;
    performScheduledMeasurement();

    sensorState = STATE_SENDING;
    sendScheduledMeasurementBle();

    enterWaitingState();
  }
}
