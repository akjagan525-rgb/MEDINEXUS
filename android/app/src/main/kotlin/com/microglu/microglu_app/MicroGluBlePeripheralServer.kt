package com.microglu.microglu_app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import java.nio.charset.StandardCharsets
import java.util.UUID
import java.util.concurrent.CopyOnWriteArraySet

/**
 * Native Android BLE Peripheral & GATT Server used for testing MicroGlu
 * communication directly from an Android phone when hardware is supported.
 *
 * Hosts the configured MicroGlu GATT Service + Telemetry Characteristic
 * (READ | WRITE | NOTIFY + BLE2902 CCCD) and obeys configured intervals.
 */
class MicroGluBlePeripheralServer(
    private val context: Context,
    private val onIntervalUpdated: ((Int) -> Unit)? = null
) {

    companion object {
        private val CCCD_UUID: UUID =
            UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private val ALLOWED_INTERVALS = setOf(1800, 3600, 5400, 7200)
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val subscribedDevices = CopyOnWriteArraySet<BluetoothDevice>()

    private var gattServer: BluetoothGattServer? = null
    private var advertiser: BluetoothLeAdvertiser? = null
    private var telemetryCharacteristic: BluetoothGattCharacteristic? = null

    private var activeServiceUuid: String = "12345678-1234-1234-1234-123456789000"
    private var activeCharUuid: String = "12345678-1234-1234-1234-123456789001"
    private var advertisedName: String = "MICROGLU_ANDROID"
    private var configuredIntervalSeconds: Int = 3600
    private var latestPayloadBytes: ByteArray =
        "{\"type\":\"heartbeat\",\"measurement_interval_seconds\":180,\"interval_seconds\":3600,\"status\":\"waiting\"}\n"
            .toByteArray(StandardCharsets.UTF_8)

    private var isAdvertising = false
    private var serverRunning = false
    private var packetsSent = 0
    private var lastStatusMessage = "Ready to check Android BLE peripheral support."

    private var advertiseCallback: AdvertiseCallback? = null

    private val gattCallback = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(
            device: BluetoothDevice,
            status: Int,
            newState: Int
        ) {
            if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                subscribedDevices.remove(device)
            }
        }

        @SuppressLint("MissingPermission")
        override fun onCharacteristicReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            characteristic: BluetoothGattCharacteristic
        ) {
            val server = gattServer ?: return
            if (characteristic.uuid.toString().equals(activeCharUuid, ignoreCase = true)) {
                val slice = if (offset >= latestPayloadBytes.size) {
                    ByteArray(0)
                } else {
                    latestPayloadBytes.copyOfRange(offset, latestPayloadBytes.size)
                }
                server.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, slice)
            } else {
                server.sendResponse(device, requestId, BluetoothGatt.GATT_FAILURE, 0, null)
            }
        }

        @SuppressLint("MissingPermission")
        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            characteristic: BluetoothGattCharacteristic,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray?
        ) {
            val server = gattServer ?: return
            if (!characteristic.uuid.toString().equals(activeCharUuid, ignoreCase = true) || value == null) {
                if (responseNeeded) {
                    server.sendResponse(device, requestId, BluetoothGatt.GATT_FAILURE, 0, null)
                }
                return
            }

            val text = String(value, StandardCharsets.UTF_8).trim()
            if (responseNeeded) {
                server.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
            }

            val match = Regex("\"interval_seconds\"\\s*:\\s*(\\d+)").find(text)
            val requested = match?.groupValues?.getOrNull(1)?.toIntOrNull()
            if (requested != null && ALLOWED_INTERVALS.contains(requested)) {
                configuredIntervalSeconds = requested
                lastStatusMessage = "Confirmed storage interval: $requested s (3-min measurement)"
                val ackJson =
                    "{\"type\":\"interval_ack\",\"interval_seconds\":$requested,\"measurement_interval_seconds\":180,\"status\":\"confirmed\"}\n"
                notifyRawBytes(ackJson.toByteArray(StandardCharsets.UTF_8))
                mainHandler.post { onIntervalUpdated?.invoke(requested) }
            }
        }

        @SuppressLint("MissingPermission")
        override fun onDescriptorReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            descriptor: BluetoothGattDescriptor
        ) {
            val server = gattServer ?: return
            if (descriptor.uuid == CCCD_UUID) {
                val enabled = subscribedDevices.contains(device)
                val value = if (enabled) {
                    BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                } else {
                    BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
                }
                server.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
            } else {
                server.sendResponse(device, requestId, BluetoothGatt.GATT_FAILURE, 0, null)
            }
        }

        @SuppressLint("MissingPermission")
        override fun onDescriptorWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray?
        ) {
            val server = gattServer ?: return
            if (descriptor.uuid == CCCD_UUID) {
                if (value != null && value.contentEquals(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)) {
                    subscribedDevices.add(device)
                    lastStatusMessage = "Central subscribed for Android BLE test notifications."
                } else if (value != null && value.contentEquals(BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE)) {
                    subscribedDevices.remove(device)
                }
                if (responseNeeded) {
                    server.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
                }
            } else if (responseNeeded) {
                server.sendResponse(device, requestId, BluetoothGatt.GATT_FAILURE, 0, null)
            }
        }
    }

    fun getStatus(): Map<String, Any?> {
        val bm = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter: BluetoothAdapter? = bm?.adapter
        val enabled = try {
            adapter?.isEnabled ?: false
        } catch (_: SecurityException) {
            false
        }
        val multiAdv = try {
            adapter != null && enabled && adapter.isMultipleAdvertisementSupported && adapter.bluetoothLeAdvertiser != null
        } catch (_: Throwable) {
            false
        }

        val currentMsg = if (serverRunning || isAdvertising) {
            lastStatusMessage
        } else if (adapter == null) {
            "No Bluetooth adapter detected on this device."
        } else if (!enabled) {
            "Enable Bluetooth on this Android phone to use Peripheral Test Mode."
        } else if (!multiAdv) {
            "This phone's Bluetooth chipset/ROM reports BLE peripheral advertising unsupported (isMultipleAdvertisementSupported=false)."
        } else {
            lastStatusMessage
        }

        return mapOf(
            "supported" to multiAdv,
            "isAdvertising" to isAdvertising,
            "serverRunning" to serverRunning,
            "deviceName" to advertisedName,
            "serviceUuid" to activeServiceUuid,
            "characteristicUuid" to activeCharUuid,
            "subscribedCount" to subscribedDevices.size,
            "packetsSent" to packetsSent,
            "statusMessage" to currentMsg
        )
    }

    @SuppressLint("MissingPermission")
    fun start(
        serviceUuid: String,
        characteristicUuid: String,
        onComplete: (Result<Map<String, Any?>>) -> Unit
    ) {
        val bm = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter
        if (bm == null || adapter == null || !adapter.isEnabled) {
            onComplete(
                Result.failure(
                    IllegalStateException("Bluetooth must be enabled on this Android device first.")
                )
            )
            return
        }

        if (!adapter.isMultipleAdvertisementSupported || adapter.bluetoothLeAdvertiser == null) {
            onComplete(
                Result.failure(
                    UnsupportedOperationException(
                        "Android BLE Peripheral advertising is not supported on this device hardware."
                    )
                )
            )
            return
        }

        stop()

        activeServiceUuid = serviceUuid
        activeCharUuid = characteristicUuid
        val svcUuid = UUID.fromString(serviceUuid)
        val charUuid = UUID.fromString(characteristicUuid)

        val server = bm.openGattServer(context, gattCallback)
        if (server == null) {
            onComplete(Result.failure(IllegalStateException("Unable to open Android BluetoothGattServer.")))
            return
        }
        gattServer = server

        val characteristic = BluetoothGattCharacteristic(
            charUuid,
            BluetoothGattCharacteristic.PROPERTY_READ or
                BluetoothGattCharacteristic.PROPERTY_WRITE or
                BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_READ or
                BluetoothGattCharacteristic.PERMISSION_WRITE
        )
        val cccd = BluetoothGattDescriptor(
            CCCD_UUID,
            BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE
        )
        characteristic.addDescriptor(cccd)
        telemetryCharacteristic = characteristic

        val service = BluetoothGattService(svcUuid, BluetoothGattService.SERVICE_TYPE_PRIMARY)
        service.addCharacteristic(characteristic)
        server.addService(service)
        serverRunning = true

        val bleAdvertiser = adapter.bluetoothLeAdvertiser
        advertiser = bleAdvertiser

        val settings = AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
            .setConnectable(true)
            .setTimeout(0)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
            .build()

        // Put the 128-bit MicroGlu Service UUID in primary advertising data and
        // local device name in scan response to stay inside the 31-byte ADV limit.
        val advData = AdvertiseData.Builder()
            .setIncludeDeviceName(false)
            .addServiceUuid(ParcelUuid(svcUuid))
            .build()

        val scanResp = AdvertiseData.Builder()
            .setIncludeDeviceName(true)
            .build()

        advertisedName = try {
            val adapterName = adapter.name
            if (!adapterName.isNullOrBlank()) adapterName else "MICROGLU_ANDROID"
        } catch (_: SecurityException) {
            "MICROGLU_ANDROID"
        }

        advertiseCallback = object : AdvertiseCallback() {
            override fun onStartSuccess(settingsInEffect: AdvertiseSettings) {
                isAdvertising = true
                lastStatusMessage =
                    "Advertising BLE Peripheral ($advertisedName) with GATT Service $activeServiceUuid"
                onComplete(Result.success(getStatus()))
            }

            override fun onStartFailure(errorCode: Int) {
                isAdvertising = false
                lastStatusMessage = "BLE advertising failed with Android errorCode=$errorCode."
                onComplete(
                    Result.failure(
                        IllegalStateException("BLE advertising failed (errorCode=$errorCode).")
                    )
                )
            }
        }

        bleAdvertiser.startAdvertising(settings, advData, scanResp, advertiseCallback)
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private fun notifyRawBytes(bytes: ByteArray) {
        val server = gattServer ?: return
        val char = telemetryCharacteristic ?: return
        for (device in subscribedDevices) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                server.notifyCharacteristicChanged(device, char, false, bytes)
            } else {
                char.value = bytes
                server.notifyCharacteristicChanged(device, char, false)
            }
        }
    }

    @SuppressLint("MissingPermission")
    fun sendNotification(payloadJson: String): Map<String, Any?> {
        if (!serverRunning || gattServer == null || telemetryCharacteristic == null) {
            throw IllegalStateException("Android GATT server is not running.")
        }

        val bytes = payloadJson.toByteArray(StandardCharsets.UTF_8)
        latestPayloadBytes = bytes
        notifyRawBytes(bytes)
        packetsSent += 1
        lastStatusMessage =
            "Transmitted scheduled payload #$packetsSent (${subscribedDevices.size} central(s) subscribed, interval=${configuredIntervalSeconds}s)."
        return getStatus()
    }

    @SuppressLint("MissingPermission")
    fun stop() {
        val cb = advertiseCallback
        if (cb != null) {
            try {
                advertiser?.stopAdvertising(cb)
            } catch (_: Throwable) {
            }
            advertiseCallback = null
        }
        isAdvertising = false
        try {
            gattServer?.clearServices()
            gattServer?.close()
        } catch (_: Throwable) {
        }
        gattServer = null
        telemetryCharacteristic = null
        subscribedDevices.clear()
        serverRunning = false
        lastStatusMessage = "Android BLE Peripheral server stopped."
    }
}
