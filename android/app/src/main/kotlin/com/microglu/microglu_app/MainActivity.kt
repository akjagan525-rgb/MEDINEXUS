package com.microglu.microglu_app

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.location.LocationManagerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val csvChannel = "com.microglu.microglu_app/csv_export"
    private val androidBleInfoChannel = "com.microglu.microglu_app/android_ble_info"
    private val androidPeripheralChannel = "com.microglu.microglu_app/android_ble_peripheral"
    private val androidClassicChannel = "com.microglu.microglu_app/android_classic_bt"
    private val androidClassicEvents = "com.microglu.microglu_app/android_classic_events"
    private val alarmChannel = "com.microglu.microglu_app/alarm"
    private val hourlySchedulerChannel = "com.microglu.microglu_app/hourly_scheduler"

    private var peripheralServer: MicroGluBlePeripheralServer? = null
    private var classicManager: MicroGluClassicBluetoothManager? = null
    private var toneGenerator: ToneGenerator? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val peripheralMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            androidPeripheralChannel
        )
        peripheralServer = MicroGluBlePeripheralServer(applicationContext) { intervalSec ->
            peripheralMethodChannel.invokeMethod("onIntervalUpdated", intervalSec)
        }
        classicManager = MicroGluClassicBluetoothManager(applicationContext)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, csvChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "shareCsvFile") {
                    val filePath = call.argument<String>("filePath")
                    val subject = call.argument<String>("subject")
                        ?: "MicroGlu Readings CSV"
                    if (filePath.isNullOrBlank()) {
                        result.error("INVALID_PATH", "Missing CSV file path.", null)
                        return@setMethodCallHandler
                    }
                    try {
                        shareCsv(filePath, subject)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("SHARE_FAILED", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, androidBleInfoChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getEnvironmentInfo" -> {
                        val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
                        val locationEnabled = lm != null && LocationManagerCompat.isLocationEnabled(lm)
                        val hasBle = packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)
                        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                        val adapter: BluetoothAdapter? = bm?.adapter
                        val bluetoothEnabled = try {
                            adapter?.isEnabled ?: false
                        } catch (_: SecurityException) {
                            false
                        }
                        result.success(
                            mapOf(
                                "sdkInt" to Build.VERSION.SDK_INT,
                                "locationEnabled" to locationEnabled,
                                "hasBleFeature" to hasBle,
                                "bluetoothEnabled" to bluetoothEnabled
                            )
                        )
                    }
                    "openLocationSettings" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SETTINGS_FAILED", e.message, null)
                        }
                    }
                    "openBluetoothSettings" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SETTINGS_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        peripheralMethodChannel
            .setMethodCallHandler { call, result ->
                val server = peripheralServer
                if (server == null) {
                    result.error("UNAVAILABLE", "Peripheral server unavailable.", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "getStatus" -> result.success(server.getStatus())
                    "start" -> {
                        val serviceUuid = call.argument<String>("serviceUuid")
                            ?: "12345678-1234-1234-1234-123456789000"
                        val charUuid = call.argument<String>("characteristicUuid")
                            ?: "12345678-1234-1234-1234-123456789001"
                        server.start(serviceUuid, charUuid) { outcome ->
                            runOnUiThread {
                                outcome.onSuccess { status -> result.success(status) }
                                outcome.onFailure { err ->
                                    result.error(
                                        "PERIPHERAL_START_FAILED",
                                        err.message ?: "Failed to start BLE peripheral.",
                                        null
                                    )
                                }
                            }
                        }
                    }
                    "sendNotification" -> {
                        val payload = call.argument<String>("payload") ?: ""
                        try {
                            result.success(server.sendNotification(payload))
                        } catch (e: Exception) {
                            result.error("NOTIFY_FAILED", e.message, null)
                        }
                    }
                    "stop" -> {
                        server.stop()
                        result.success(server.getStatus())
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, androidClassicEvents)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    classicManager?.attachEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    classicManager?.attachEventSink(null)
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, androidClassicChannel)
            .setMethodCallHandler { call, result ->
                val classic = classicManager
                if (classic == null) {
                    result.error("UNAVAILABLE", "Classic Bluetooth manager unavailable.", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "getStatus" -> result.success(classic.getEnvironmentStatus())
                    "getBondedDevices" -> result.success(classic.getBondedDevices())
                    "startDiscovery" -> {
                        try {
                            result.success(classic.startDiscovery())
                        } catch (e: Exception) {
                            result.error("DISCOVERY_FAILED", e.message, null)
                        }
                    }
                    "stopDiscovery" -> {
                        classic.stopDiscovery()
                        result.success(true)
                    }
                    "connect" -> {
                        val address = call.argument<String>("address")
                        if (address.isNullOrBlank()) {
                            result.error("INVALID_ADDRESS", "Device MAC address is required.", null)
                            return@setMethodCallHandler
                        }
                        classic.connectSpp(address) { outcome ->
                            outcome.onSuccess { info -> result.success(info) }
                            outcome.onFailure { err ->
                                result.error(
                                    "CLASSIC_CONNECT_FAILED",
                                    err.message ?: "Unable to connect Classic RFCOMM device.",
                                    null
                                )
                            }
                        }
                    }
                    "sendText" -> {
                        val payload = call.argument<String>("payload") ?: ""
                        try {
                            result.success(classic.sendText(payload))
                        } catch (e: Exception) {
                            result.error("CLASSIC_WRITE_FAILED", e.message, null)
                        }
                    }
                    "disconnect" -> {
                        classic.disconnect()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, alarmChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "playBeep" -> {
                        val isHigh = call.argument<Boolean>("isHigh") ?: true
                        try {
                            if (toneGenerator == null) {
                                toneGenerator = ToneGenerator(AudioManager.STREAM_ALARM, 90)
                            }
                            val tone = if (isHigh) {
                                ToneGenerator.TONE_CDMA_HIGH_L
                            } else {
                                ToneGenerator.TONE_CDMA_LOW_L
                            }
                            toneGenerator?.startTone(tone, 350)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "stopBeep" -> {
                        try {
                            toneGenerator?.stopTone()
                        } catch (_: Exception) {}
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        val schedulerMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            hourlySchedulerChannel
        )
        MicroGluHourlyScheduler.attachChannel(schedulerMethodChannel)
        schedulerMethodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startForeground" -> {
                    result.success(MicroGluHourlyScheduler.startForegroundMonitoring(applicationContext))
                }
                "scheduleAlarm" -> {
                    val triggerAt = call.argument<Number>("triggerAtMillis")?.toLong()
                        ?: (System.currentTimeMillis() + 3_600_000L)
                    result.success(MicroGluHourlyScheduler.scheduleHourlyAlarm(applicationContext, triggerAt))
                }
                "stopScheduler" -> {
                    MicroGluHourlyScheduler.stopAll(applicationContext)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        MicroGluHourlyScheduler.attachChannel(null)
        peripheralServer?.stop()
        classicManager?.dispose()
        try {
            toneGenerator?.stopTone()
            toneGenerator?.release()
        } catch (_: Exception) {}
        toneGenerator = null
        super.onDestroy()
    }

    private fun shareCsv(sourcePath: String, subject: String) {
        val sourceFile = File(sourcePath)
        require(sourceFile.exists()) { "CSV export file not found: $sourcePath" }

        val shareDir = File(cacheDir, "shared_exports").apply { mkdirs() }
        val stagedFile = File(shareDir, sourceFile.name)
        sourceFile.copyTo(stagedFile, overwrite = true)

        val contentUri = FileProvider.getUriForFile(
            this,
            "${applicationContext.packageName}.fileprovider",
            stagedFile
        )

        val shareIntent = Intent(Intent.ACTION_SEND).apply {
            type = "text/csv"
            putExtra(Intent.EXTRA_STREAM, contentUri)
            putExtra(Intent.EXTRA_SUBJECT, subject)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }

        startActivity(Intent.createChooser(shareIntent, subject))
    }
}
