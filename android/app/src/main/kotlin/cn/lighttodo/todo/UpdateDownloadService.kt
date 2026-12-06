package cn.lighttodo.todo

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import java.io.File

/**
 * 更新包下载的前台服务 —— 唯一职责是挂一条带进度条的常驻通知。
 *
 * 下载本身由 Flutter 侧的 ApkUpdater 驱动（断点续传、错误分类都只在那边
 * 实现一份），这个服务解决的是「用户把 App 切到后台，下载进度看不见」：
 * 挂上常驻通知后，进度条直接显示在通知栏，下完把通知换成「点此安装」。
 *
 * 为什么不用 WorkManager / 在原生里下载：45 MB 的包几分钟就完，下载逻辑
 * 留在 Dart 就没有第二份实现要维护；服务只是把它「钉」在通知栏。
 *
 * 系统限制（换任何库都一样）：
 * - Android 8.0 起应用不能自己装包，通知点「安装」也只到系统弹框为止；
 * - Android 14+ 前台服务要声明类型，dataSync 需要 FOREGROUND_SERVICE_DATA_SYNC
 *   （普通权限，安装即授予）；Android 15 起 dataSync 单次最多 6 小时，够用；
 * - Android 13+ 没有通知权限时通知栏看不到进度，下载本身不受影响。
 */
class UpdateDownloadService : Service() {

    /** 完成/失败后把通知留在通知栏、服务退出；取消则通知一起撤。 */
    private var keepNotification = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        ensureChannel()
        // 先进前台再干别的：Android 8+ 起服务启动后 5 秒内不 startForeground
        // 会直接 ANR 崩掉，所以哪怕第一版通知是 0% 也要马上挂上。
        startForeground(NOTIF_ID, buildNotification(0, 0))
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 版本号由 Dart 每次 start 时带过来，通知标题要写「v0.19.19」。
        intent?.getStringExtra(EXTRA_VERSION)?.let { version = it }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            startForeground(NOTIF_ID, buildNotification(lastReceived, lastTotal))
        }
        // 下载由 Flutter 驱动，被系统杀了不用自动重启：残包下次会断点续传。
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        instance = null
        if (!keepNotification) {
            NotificationManagerCompat.from(this).cancel(NOTIF_ID)
        }
        super.onDestroy()
    }

    private fun ensureChannel() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "更新下载",
                // LOW：这是进度条，不是提醒。每秒刷新一次的提示音会把人逼疯。
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "下载新版本安装包时显示进度"
            },
        )
    }

    /** 进度通知。总大小未知（0）时转圈，不显示一个永远 0% 的条骗人。 */
    private fun buildNotification(received: Long, total: Long): android.app.Notification {
        val title = "正在下载新版本 v$version"
        val sizeText = if (total > 0) {
            "${formatSize(received)} / ${formatSize(total)}"
        } else {
            formatSize(received)
        }
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setShowWhen(false)
        if (total > 0) {
            val percent = (received * 100 / total).toInt().coerceIn(0, 100)
            builder.setProgress(100, percent, false).setContentText("$sizeText · $percent%")
        } else {
            builder.setProgress(0, 0, true).setContentText(sizeText)
        }
        return builder.build()
    }

    companion object {
        private const val NOTIF_ID = 7100
        private const val CHANNEL_ID = "app_update_download"
        private const val EXTRA_VERSION = "version"

        /** 活着的服务实例：完成时要摘前台但留通知，只能通过它。 */
        @Volatile
        private var instance: UpdateDownloadService? = null

        @Volatile
        private var version: String = ""

        @Volatile
        private var lastReceived: Long = 0

        @Volatile
        private var lastTotal: Long = 0

        /** 起服务、挂上进度通知。幂等：重复调用只更新版本号。 */
        fun start(context: Context, version: String?) {
            this.version = version?.takeIf { it.isNotBlank() } ?: this.version
            lastReceived = 0
            lastTotal = 0
            val intent = Intent(context, UpdateDownloadService::class.java)
                .putExtra(EXTRA_VERSION, this.version)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        /** 进度刷新。Dart 侧已节流，这里只把数字写进通知。 */
        fun progress(context: Context, received: Long, total: Long) {
            lastReceived = received
            lastTotal = total
            val service = instance ?: return
            if (!notificationsEnabled(context)) return
            try {
                NotificationManagerCompat.from(context)
                    .notify(NOTIF_ID, service.buildNotification(received, total))
            } catch (_: Exception) {
            }
        }

        /**
         * 下载完成：通知换成「点此安装」，点击直接拉起系统安装界面。
         *
         * 用 PendingIntent.getActivity 指向 ACTION_VIEW 是通知栏唯一合法的
         * 启动方式 —— Android 12+ 禁止从通知里的 Service/BroadcastReceiver
         * 中转启动 Activity（notification trampoline）。
         */
        fun complete(context: Context, path: String?, version: String?) {
            this.version = version?.takeIf { it.isNotBlank() } ?: this.version
            val file = File(path?.trim().orEmpty())
            if (!file.isFile || file.length() <= 0L) {
                fail(context, "安装包文件不见了，请重新下载", this.version)
                return
            }
            try {
                val uri = FileProvider.getUriForFile(
                    context,
                    "${context.packageName}.fileprovider",
                    file,
                )
                val install = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                val pending = PendingIntent.getActivity(
                    context,
                    0,
                    install,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                val notification = NotificationCompat.Builder(context, CHANNEL_ID)
                    .setSmallIcon(android.R.drawable.stat_sys_download_done)
                    .setContentTitle("新版本 v${this.version} 已下载")
                    .setContentText("点此安装 · ${formatSize(file.length())}")
                    .setContentIntent(pending)
                    .setAutoCancel(true)
                    .setOngoing(false)
                    .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                    .build()
                NotificationManagerCompat.from(context).notify(NOTIF_ID, notification)
            } catch (_: Exception) {
                fail(context, "没能准备安装入口，请到 App 里点安装", this.version)
                return
            }
            instance?.keepNotification = true
            release(context)
        }

        /** 下载失败：通知报一句原因，点开回 App。 */
        fun fail(context: Context, message: String?, version: String?) {
            this.version = version?.takeIf { it.isNotBlank() } ?: this.version
            try {
                val launch = context.packageManager
                    .getLaunchIntentForPackage(context.packageName)
                    ?.apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                val pending = launch?.let {
                    PendingIntent.getActivity(
                        context,
                        0,
                        it,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    )
                }
                val notification = NotificationCompat.Builder(context, CHANNEL_ID)
                    .setSmallIcon(android.R.drawable.stat_notify_error)
                    .setContentTitle("新版本没下载成功")
                    .setContentText(message ?: "点开可以重试")
                    .setContentIntent(pending)
                    .setAutoCancel(true)
                    .setOngoing(false)
                    .build()
                NotificationManagerCompat.from(context).notify(NOTIF_ID, notification)
            } catch (_: Exception) {
            }
            instance?.keepNotification = true
            release(context)
        }

        /** 用户点了取消：撤掉通知、停掉服务。 */
        fun stop(context: Context) {
            try {
                NotificationManagerCompat.from(context).cancel(NOTIF_ID)
            } catch (_: Exception) {
            }
            val service = instance
            service?.keepNotification = false
            release(context)
        }

        /**
         * 服务退出但通知留不留由 [keepNotification] 决定：
         * 完成/失败先置 true 再调这里，取消则置 false。
         * stopService 会走 onDestroy，那里按标志决定撤不撤通知。
         */
        private fun release(context: Context) {
            val service = instance
            if (service != null) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    service.stopForeground(
                        if (service.keepNotification) Service.STOP_FOREGROUND_DETACH
                        else Service.STOP_FOREGROUND_REMOVE,
                    )
                }
                service.stopSelf()
            } else {
                try {
                    context.stopService(Intent(context, UpdateDownloadService::class.java))
                } catch (_: Exception) {
                }
            }
        }

        private fun notificationsEnabled(context: Context): Boolean = try {
            // Android 13+ 没通知权限时 notify 会抛 SecurityException；
            // 下载本身不受影响，只是通知栏看不见进度。
            NotificationManagerCompat.from(context).areNotificationsEnabled()
        } catch (_: Exception) {
            false
        }

        private fun formatSize(bytes: Long): String {
            if (bytes < 1024) return "$bytes B"
            val kb = bytes / 1024.0
            if (kb < 1024) return "%.0f KB".format(kb)
            val mb = kb / 1024.0
            return if (mb < 1024) "%.1f MB".format(mb) else "%.2f GB".format(mb / 1024.0)
        }
    }
}
