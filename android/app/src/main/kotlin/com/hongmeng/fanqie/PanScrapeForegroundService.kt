package com.hongmeng.fanqie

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
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * 网盘刮削前台服务（12.88 后台刮削批）：刮削队列在 Dart 侧跑，
 * 本服务只做承载——常驻「网盘刮削中」低优先级通知 + PARTIAL_WAKE_LOCK，
 * 用户退后台/从最近任务划掉时进程不被轻易回收，刮削继续。
 * 刮完/关开关由 Dart 侧 stop：换一条可划除的结果通知后撤前台身份。
 * 撞限流退避等待期间不 stop，保活到自动续跑。
 * 与数据库导入前台服务分开，避免两边通知互相顶掉。
 */
class PanScrapeForegroundService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        runningSinceMs = System.currentTimeMillis()
        createNotificationChannel()
        acquireWakeLock()
    }

    override fun onDestroy() {
        runningSinceMs = 0L
        releaseWakeLock()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                val success = intent.getBooleanExtra(EXTRA_SUCCESS, true)
                val text = intent.getStringExtra(EXTRA_TEXT)
                    ?: if (success) "网盘刮削完成" else "网盘刮削已停下"
                postResultNotification(success, text)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_UPDATE -> {
                val text = intent.getStringExtra(EXTRA_TEXT) ?: currentText
                val fraction = intent.getDoubleExtra(EXTRA_FRACTION, -1.0)
                currentText = text
                // 刮削可能跑很久：每次进度更新续一次唤醒锁。
                acquireWakeLock()
                notifyProgress(text, fraction)
                return START_STICKY
            }
            else -> {
                val text = intent?.getStringExtra(EXTRA_TEXT) ?: currentText
                currentText = text
                val notification = buildProgressNotification(text, -1.0)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    ServiceCompat.startForeground(
                        this,
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                return START_STICKY
            }
        }
    }

    private fun notifyProgress(text: String, fraction: Double) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildProgressNotification(text, fraction))
    }

    private fun buildProgressNotification(text: String, fraction: Double): Notification {
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("网盘刮削中")
            .setContentText(text)
            .setContentIntent(contentIntent())
            .setOngoing(true)
            .setSilent(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPriority(NotificationCompat.PRIORITY_LOW)
        if (fraction >= 0) {
            builder.setProgress(100, (fraction * 100).toInt().coerceIn(0, 100), false)
        } else {
            builder.setProgress(0, 0, true)
        }
        return builder.build()
    }

    private fun postResultNotification(success: Boolean, text: String) {
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(if (success) "网盘刮削完成" else "网盘刮削已停下")
            .setContentText(text)
            .setContentIntent(contentIntent())
            .setOngoing(false)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(RESULT_NOTIFICATION_ID, notification)
    }

    private fun contentIntent(): PendingIntent? {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        } ?: return null
        return PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "网盘刮削",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "网盘刮削后台进度"
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    private fun acquireWakeLock() {
        try {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            val lock = wakeLock ?: power.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "fqapp:pan_scrape"
            ).apply { setReferenceCounted(false) }
            wakeLock = lock
            // 兜底超时 6 小时，进度更新时续锁，防异常永久持锁。
            lock.acquire(6 * 60 * 60 * 1000L)
        } catch (_: Throwable) {
            wakeLock = null
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Throwable) {
        }
        wakeLock = null
    }

    companion object {
        const val CHANNEL_ID = "pan_scrape"
        const val NOTIFICATION_ID = 50
        const val RESULT_NOTIFICATION_ID = 51

        const val ACTION_UPDATE = "com.hongmeng.fanqie.PAN_SCRAPE_UPDATE"
        const val ACTION_STOP = "com.hongmeng.fanqie.PAN_SCRAPE_STOP"

        const val EXTRA_TEXT = "text"
        const val EXTRA_FRACTION = "fraction"
        const val EXTRA_SUCCESS = "success"

        @Volatile
        private var currentText: String = "正在刮削网盘视频…"

        @Volatile
        var runningSinceMs: Long = 0L
    }
}
