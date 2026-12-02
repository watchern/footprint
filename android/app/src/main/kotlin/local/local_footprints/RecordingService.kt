package local.local_footprints

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * 轨迹记录期间运行的前台服务。
 *
 * 为什么需要它：Android 会回收后台进程。应用被切走、锁屏或系统内存紧张时，
 * 定位流与 Dart 侧代码会一起停止，正在进行的记录也会丢失。
 * 前台服务让进程拿到前台优先级，系统不会随意杀掉它；
 * 同时用一条常驻通知让用户清楚知道「还在记录」。
 *
 * 通知里的时长与里程由 Dart 侧通过 [updateNotification] 实时刷新。
 */
class RecordingService : Service() {

    companion object {
        const val CHANNEL_ID = "recording_channel"
        const val NOTIFICATION_ID = 0x1053
        const val ACTION_START = "local.local_footprints.action.START"
        const val ACTION_STOP = "local.local_footprints.action.STOP"
        const val EXTRA_TITLE = "extra_title"
        const val EXTRA_TEXT = "extra_text"

        @Volatile
        private var instance: RecordingService? = null

        /**
         * 直接更新常驻通知内容。
         *
         * 走静态引用而不是再发一次 Intent：应用在后台时系统会限制后台启动服务，
         * 而服务本身已经在运行，更新通知没有启动新服务的必要。
         */
        fun updateNotification(title: String, text: String) {
            instance?.showNotification(title, text)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onDestroy() {
        instance = null
        stopForegroundCompat()
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                if (intent == null) {
                    // 系统在进程被杀后重启服务：此时已没有记录上下文，直接退出，避免留下僵尸通知
                    stopSelf()
                    return START_NOT_STICKY
                }
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "正在记录轨迹"
                val text = intent.getStringExtra(EXTRA_TEXT) ?: "正在采集定位"
                startForegroundCompat(title, text)
                return START_NOT_STICKY
            }
        }
    }

    private fun startForegroundCompat(title: String, text: String) {
        val notification = buildNotification(title, text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // Android 10+ 必须显式声明前台服务类型，否则会抛异常
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    private fun showNotification(title: String, text: String) {
        val manager =
            getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildNotification(title, text))
    }

    @Suppress("DEPRECATION")
    private fun buildNotification(title: String, text: String): Notification {
        val manager =
            getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "轨迹记录",
                    NotificationManager.IMPORTANCE_LOW
                )
                channel.setShowBadge(false)
                channel.description = "记录运动轨迹时显示，显示已记录时长与里程"
                manager.createNotificationChannel(channel)
            }
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }

        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        if (launchIntent != null) {
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            builder.setContentIntent(
                PendingIntent.getActivity(this, 0, launchIntent, flags)
            )
        }

        builder.setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_stat_track)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(Notification.PRIORITY_LOW)
        return builder.build()
    }
}
