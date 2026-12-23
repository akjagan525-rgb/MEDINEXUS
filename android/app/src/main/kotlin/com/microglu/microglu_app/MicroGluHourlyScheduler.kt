package com.microglu.microglu_app

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel

/**
 * Coordinates Android background survival (connectedDevice foreground service)
 * and Doze-safe 1-hour AlarmManager wakeups for automatic BLE hardware reading
 * collection.
 */
object MicroGluHourlyScheduler {
    private const val ACTION_HOURLY_WAKEUP = "com.microglu.microglu_app.HOURLY_WAKEUP"
    private const val CHANNEL_ID = "microglu_hourly_collection"
    private const val NOTIFICATION_ID = 3104
    private const val REQUEST_CODE = 3105

    @Volatile
    private var channel: MethodChannel? = null

    fun attachChannel(methodChannel: MethodChannel?) {
        channel = methodChannel
    }

    fun startForegroundMonitoring(context: Context): Boolean {
        return try {
            val intent = Intent(context, MicroGluHourlyForegroundService::class.java)
            ContextCompat.startForegroundService(context, intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun stopAll(context: Context) {
        try {
            cancelAlarm(context)
            context.stopService(Intent(context, MicroGluHourlyForegroundService::class.java))
        } catch (_: Exception) {}
    }

    fun scheduleHourlyAlarm(context: Context, triggerAtMillis: Long): Boolean {
        return try {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
                ?: return false
            val pi = createPendingIntent(context)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                if (alarmManager.canScheduleExactAlarms()) {
                    alarmManager.setExactAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMillis,
                        pi
                    )
                } else {
                    alarmManager.setAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMillis,
                        pi
                    )
                }
            } else {
                alarmManager.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pi
                )
            }
            true
        } catch (_: SecurityException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    fun cancelAlarm(context: Context) {
        try {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
                ?: return
            alarmManager.cancel(createPendingIntent(context))
        } catch (_: Exception) {}
    }

    fun notifyWakeup() {
        Handler(Looper.getMainLooper()).post {
            try {
                channel?.invokeMethod("onHourlyWakeup", System.currentTimeMillis())
            } catch (_: Exception) {}
        }
    }

    private fun createPendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, MicroGluHourlyAlarmReceiver::class.java).apply {
            action = ACTION_HOURLY_WAKEUP
        }
        return PendingIntent.getBroadcast(
            context,
            REQUEST_CODE,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    internal fun buildNotification(context: Context): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            val existing = nm?.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val created = NotificationChannel(
                    CHANNEL_ID,
                    "MicroGlu Hourly Collection",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Keeps automatic 1-hour BLE hardware reading collection active."
                }
                nm?.createNotificationChannel(created)
            }
        }

        val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
        val contentIntent = launchIntent?.let {
            PendingIntent.getActivity(
                context,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        return NotificationCompat.Builder(context, CHANNEL_ID)
            .setContentTitle("MicroGlu Automatic Collection")
            .setContentText("Monitoring BLE patch for 1-hour scheduled readings.")
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(contentIntent)
            .build()
    }
}

class MicroGluHourlyForegroundService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = MicroGluHourlyScheduler.buildNotification(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                3104,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
            )
        } else {
            startForeground(3104, notification)
        }
        return START_STICKY
    }
}

class MicroGluHourlyAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val wakeLock = pm?.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "microglu:HourlyCollectionWakeLock"
        )
        try {
            wakeLock?.acquire(45_000L)
            MicroGluHourlyScheduler.notifyWakeup()
        } finally {
            try {
                if (wakeLock?.isHeld == true) {
                    wakeLock.release()
                }
            } catch (_: Exception) {}
        }
    }
}
