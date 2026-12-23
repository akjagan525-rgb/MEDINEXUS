package com.microglu.microglu_app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.charset.StandardCharsets
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Native Android Bluetooth Classic (BR/EDR & Dual-Mode) discovery and RFCOMM
 * Serial Port Profile (SPP) connection manager.
 *
 * Kept strictly separated from BLE GATT (`flutter_blue_plus`) so Bluetooth
 * Classic BR/EDR sockets never mix with BLE ATT/GATT state.
 */
class MicroGluClassicBluetoothManager(private val context: Context) {

    companion object {
        private val SPP_UUID: UUID =
            UUID.fromString("00001101-0000-1000-8000-00805f9b34fb")
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val discoveredMap = ConcurrentHashMap<String, Map<String, Any?>>()

    private var eventSink: EventChannel.EventSink? = null
    private var receiverRegistered = false
    private var isDiscovering = false
    private val connectInFlight = AtomicBoolean(false)

    private var activeSocket: BluetoothSocket? = null
    private var activeDeviceAddress: String? = null
    private var activeDeviceName: String? = null
    private var inputStream: InputStream? = null
    private var outputStream: OutputStream? = null
    private var readerThread: Thread? = null

    private val discoveryReceiver = object : BroadcastReceiver() {
        @SuppressLint("MissingPermission")
        override fun onReceive(ctx: Context?, intent: Intent?) {
            if (intent == null) return
            when (intent.action) {
                BluetoothDevice.ACTION_FOUND -> {
                    val device: BluetoothDevice? =
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            intent.getParcelableExtra(
                                BluetoothDevice.EXTRA_DEVICE,
                                BluetoothDevice::class.java
                            )
                        } else {
                            @Suppress("DEPRECATION")
                            intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                        }
                    if (device == null) return

                    // Keep pure BLE-only devices out of the Classic discovery list.
                    val typeInt = safeDeviceType(device)
                    if (typeInt == BluetoothDevice.DEVICE_TYPE_LE) return

                    val rssiShort = intent.getShortExtra(
                        BluetoothDevice.EXTRA_RSSI,
                        Short.MIN_VALUE
                    )
                    val rssi: Int? =
                        if (rssiShort != Short.MIN_VALUE) rssiShort.toInt() else null

                    val mapped = mapBluetoothDevice(device, rssiOverride = rssi)
                    discoveredMap[device.address] = mapped
                    emitEvent(
                        mapOf(
                            "type" to "devices",
                            "devices" to discoveredMap.values.toList(),
                            "isDiscovering" to isDiscovering
                        )
                    )
                }

                BluetoothAdapter.ACTION_DISCOVERY_FINISHED -> {
                    isDiscovering = false
                    emitEvent(
                        mapOf(
                            "type" to "discoveryFinished",
                            "devices" to discoveredMap.values.toList(),
                            "isDiscovering" to false
                        )
                    )
                }

                BluetoothDevice.ACTION_ACL_DISCONNECTED -> {
                    val device: BluetoothDevice? =
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            intent.getParcelableExtra(
                                BluetoothDevice.EXTRA_DEVICE,
                                BluetoothDevice::class.java
                            )
                        } else {
                            @Suppress("DEPRECATION")
                            intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                        }
                    if (device != null && device.address == activeDeviceAddress) {
                        closeSocketQuietly()
                        emitEvent(
                            mapOf(
                                "type" to "disconnected",
                                "address" to device.address,
                                "reason" to "Bluetooth Classic ACL link dropped."
                            )
                        )
                    }
                }
            }
        }
    }

    fun attachEventSink(sink: EventChannel.EventSink?) {
        eventSink = sink
        if (sink != null) {
            ensureReceiverRegistered()
        }
    }

    @SuppressLint("UnspecifiedRegisterReceiverFlag")
    private fun ensureReceiverRegistered() {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(BluetoothDevice.ACTION_FOUND)
            addAction(BluetoothAdapter.ACTION_DISCOVERY_FINISHED)
            addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(discoveryReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(discoveryReceiver, filter)
        }
        receiverRegistered = true
    }

    private fun getAdapter(): BluetoothAdapter? {
        val bm = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        return bm?.adapter
    }

    @SuppressLint("MissingPermission")
    fun getEnvironmentStatus(): Map<String, Any?> {
        val adapter = getAdapter()
        val supported = adapter != null
        val enabled = try {
            adapter?.isEnabled ?: false
        } catch (_: SecurityException) {
            false
        }
        return mapOf(
            "supported" to supported,
            "enabled" to enabled,
            "isDiscovering" to isDiscovering,
            "connectedAddress" to activeDeviceAddress,
            "connectedName" to activeDeviceName,
            "sdkInt" to Build.VERSION.SDK_INT
        )
    }

    @SuppressLint("MissingPermission")
    fun getBondedDevices(): List<Map<String, Any?>> {
        val adapter = getAdapter() ?: return emptyList()
        if (!adapter.isEnabled) return emptyList()
        val result = mutableListOf<Map<String, Any?>>()
        val bonded = adapter.bondedDevices ?: return result
        for (device in bonded) {
            val typeInt = safeDeviceType(device)
            if (typeInt == BluetoothDevice.DEVICE_TYPE_LE) continue
            val mapped = mapBluetoothDevice(device, rssiOverride = null)
            discoveredMap[device.address] = mapped
            result.add(mapped)
        }
        return result
    }

    @SuppressLint("MissingPermission")
    fun startDiscovery(): Boolean {
        val adapter = getAdapter()
            ?: throw IllegalStateException("Device has no Bluetooth adapter.")
        if (!adapter.isEnabled) {
            throw IllegalStateException("Bluetooth is turned off. Enable Bluetooth first.")
        }
        ensureReceiverRegistered()

        if (adapter.isDiscovering) {
            adapter.cancelDiscovery()
        }
        discoveredMap.clear()
        // Seed list with currently bonded Classic/Dual-Mode devices first.
        getBondedDevices()

        val started = adapter.startDiscovery()
        isDiscovering = started
        emitEvent(
            mapOf(
                "type" to "devices",
                "devices" to discoveredMap.values.toList(),
                "isDiscovering" to isDiscovering
            )
        )
        return started
    }

    @SuppressLint("MissingPermission")
    fun stopDiscovery() {
        try {
            val adapter = getAdapter()
            if (adapter?.isDiscovering == true) {
                adapter.cancelDiscovery()
            }
        } catch (_: Throwable) {
        }
        isDiscovering = false
    }

    @SuppressLint("MissingPermission")
    fun connectSpp(
        address: String,
        onComplete: (Result<Map<String, Any?>>) -> Unit
    ) {
        if (!connectInFlight.compareAndSet(false, true)) {
            onComplete(Result.failure(IllegalStateException("A Classic connection attempt is already in progress.")))
            return
        }

        val adapter = getAdapter()
        if (adapter == null || !adapter.isEnabled) {
            connectInFlight.set(false)
            onComplete(Result.failure(IllegalStateException("Bluetooth is turned off.")))
            return
        }

        Thread {
            try {
                if (adapter.isDiscovering) {
                    adapter.cancelDiscovery()
                    isDiscovering = false
                }
                closeSocketQuietly()

                val device = adapter.getRemoteDevice(address)
                val targetUuids = try {
                    device.uuids?.map { it.uuid.toString().lowercase() } ?: emptyList()
                } catch (_: SecurityException) {
                    emptyList()
                }

                // Prefer standard Serial Port Profile (0x1101) RFCOMM socket.
                val socket = device.createRfcommSocketToServiceRecord(SPP_UUID)
                socket.connect()

                activeSocket = socket
                activeDeviceAddress = device.address
                activeDeviceName = safeDeviceName(device)
                inputStream = socket.inputStream
                outputStream = socket.outputStream
                startReaderThread(device.address)

                val info = mapOf(
                    "address" to device.address,
                    "name" to activeDeviceName,
                    "serviceUuids" to if (targetUuids.isNotEmpty()) targetUuids else listOf(SPP_UUID.toString()),
                    "profile" to "RFCOMM Serial Port Profile (00001101)"
                )
                mainHandler.post { onComplete(Result.success(info)) }
            } catch (e: IOException) {
                closeSocketQuietly()
                val msg =
                    "RFCOMM/SPP connection failed (${e.message ?: "socket closed"}). " +
                    "Verify the remote Classic device exposes Serial Port Profile (UUID 00001101, e.g. ESP32 BluetoothSerial or HC-05). " +
                    "Audio headsets and non-SPP profiles cannot stream serial telemetry."
                mainHandler.post { onComplete(Result.failure(IOException(msg, e))) }
            } catch (t: Throwable) {
                closeSocketQuietly()
                mainHandler.post { onComplete(Result.failure(t)) }
            } finally {
                connectInFlight.set(false)
            }
        }.start()
    }

    fun sendText(payload: String): Int {
        val out = outputStream
            ?: throw IllegalStateException("No active Classic Bluetooth RFCOMM socket connected.")
        val bytes = payload.toByteArray(StandardCharsets.UTF_8)
        out.write(bytes)
        out.flush()
        return bytes.size
    }

    fun disconnect() {
        closeSocketQuietly()
        emitEvent(
            mapOf(
                "type" to "disconnected",
                "reason" to "Disconnected by user."
            )
        )
    }

    fun dispose() {
        stopDiscovery()
        closeSocketQuietly()
        if (receiverRegistered) {
            try {
                context.unregisterReceiver(discoveryReceiver)
            } catch (_: Throwable) {
            }
            receiverRegistered = false
        }
        eventSink = null
    }

    private fun startReaderThread(address: String) {
        val stream = inputStream ?: return
        readerThread = Thread {
            val buffer = ByteArray(1024)
            try {
                while (activeSocket?.isConnected == true) {
                    val count = stream.read(buffer)
                    if (count <= 0) break
                    val chunk = String(buffer, 0, count, StandardCharsets.UTF_8)
                    emitEvent(
                        mapOf(
                            "type" to "data",
                            "address" to address,
                            "text" to chunk,
                            "byteCount" to count
                        )
                    )
                }
            } catch (_: IOException) {
                // Socket closed cleanly or dropped unexpectedly.
            } finally {
                val droppedUnexpectedly = activeDeviceAddress == address
                if (droppedUnexpectedly) {
                    closeSocketQuietly()
                    emitEvent(
                        mapOf(
                            "type" to "disconnected",
                            "address" to address,
                            "reason" to "Classic Bluetooth RFCOMM stream closed."
                        )
                    )
                }
            }
        }.apply {
            name = "MicroGlu-Classic-RX"
            isDaemon = true
            start()
        }
    }

    private fun closeSocketQuietly() {
        activeDeviceAddress = null
        activeDeviceName = null
        try {
            inputStream?.close()
        } catch (_: Throwable) {
        }
        try {
            outputStream?.close()
        } catch (_: Throwable) {
        }
        try {
            activeSocket?.close()
        } catch (_: Throwable) {
        }
        inputStream = null
        outputStream = null
        activeSocket = null
    }

    @SuppressLint("MissingPermission")
    private fun safeDeviceType(device: BluetoothDevice): Int {
        return try {
            device.type
        } catch (_: SecurityException) {
            BluetoothDevice.DEVICE_TYPE_UNKNOWN
        }
    }

    @SuppressLint("MissingPermission")
    private fun safeDeviceName(device: BluetoothDevice): String {
        return try {
            device.name ?: ""
        } catch (_: SecurityException) {
            ""
        }
    }

    @SuppressLint("MissingPermission")
    private fun mapBluetoothDevice(
        device: BluetoothDevice,
        rssiOverride: Int?
    ): Map<String, Any?> {
        val typeInt = safeDeviceType(device)
        val typeLabel = when (typeInt) {
            BluetoothDevice.DEVICE_TYPE_CLASSIC -> "Classic (BR/EDR)"
            BluetoothDevice.DEVICE_TYPE_DUAL -> "Dual-Mode (Classic + BLE)"
            else -> "Classic / Unclassified"
        }

        val majorClass = try {
            when (device.bluetoothClass?.majorDeviceClass) {
                BluetoothClass.Device.Major.PHONE -> "Phone"
                BluetoothClass.Device.Major.COMPUTER -> "Computer"
                BluetoothClass.Device.Major.AUDIO_VIDEO -> "Audio / Video"
                BluetoothClass.Device.Major.WEARABLE -> "Wearable"
                BluetoothClass.Device.Major.HEALTH -> "Health Device"
                BluetoothClass.Device.Major.PERIPHERAL -> "Peripheral"
                BluetoothClass.Device.Major.UNCATEGORIZED -> "Embedded / Serial / Misc"
                else -> "General Bluetooth Device"
            }
        } catch (_: SecurityException) {
            "General Bluetooth Device"
        }

        val bonded = try {
            device.bondState == BluetoothDevice.BOND_BONDED
        } catch (_: SecurityException) {
            false
        }

        val uuids = try {
            device.uuids?.map { it.uuid.toString().lowercase() } ?: emptyList()
        } catch (_: SecurityException) {
            emptyList()
        }

        return mapOf(
            "address" to device.address,
            "name" to safeDeviceName(device),
            "deviceTypeLabel" to typeLabel,
            "deviceClassLabel" to majorClass,
            "isBonded" to bonded,
            "rssi" to rssiOverride,
            "serviceUuids" to uuids
        )
    }

    private fun emitEvent(event: Map<String, Any?>) {
        val sink = eventSink ?: return
        mainHandler.post {
            try {
                sink.success(event)
            } catch (_: Throwable) {
            }
        }
    }
}
