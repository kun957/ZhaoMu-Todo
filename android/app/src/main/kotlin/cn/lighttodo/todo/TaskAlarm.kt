package cn.lighttodo.todo

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONObject

/**
 * 闹钟式待办提醒的原生实现。
 *
 * 为什么不走 flutter_local_notifications 的 fullScreenIntent：插件的全屏 Intent
 * 固定拉起 launch intent（也就是 MainActivity），到点只有主界面、没有关闹钟的
 * 地方；铃声响到用户自己划掉通知才停。这里自己挂 AlarmManager，到点发一条
 * 闹钟通知（系统闹钟铃声 + USAGE_ALARM + FLAG_INSISTENT），全屏 Intent 指向
 * [AlarmRingActivity]，通知上也有「关闭闹钟」按钮。
 *
 * 状态落在 SharedPreferences：系统重启 / App 升级后由 [TaskAlarmBootReceiver]
 * 重新挂回 AlarmManager。
 */
object TaskAlarm {
    const val CHANNEL_ID = "todo_alarm_v2"
    const val EXTRA_ID = "alarm_id"
    const val EXTRA_TITLE = "alarm_title"
    const val EXTRA_BODY = "alarm_body"

    const val ACTION_RING = "cn.lighttodo.todo.alarm.RING"
    const val ACTION_DISMISS = "cn.lighttodo.todo.alarm.DISMISS"

    private const val PREFS = "task_alarm"
    private const val KEY_PREFIX = "alarm_"
    private const val ACTIVE_KEY = "active_ringing"
    private const val ALARM_ALERT_URI = "content://settings/system/alarm_alert"

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun key(id: Int) = "$KEY_PREFIX$id"

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "待办闹钟",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "待办的闹钟式提醒（锁屏弹出、闹钟铃声）"
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .build()
            setSound(Uri.parse(ALARM_ALERT_URI), attrs)
            enableVibration(true)
        }
        nm.createNotificationChannel(channel)
    }

    private fun ringPendingIntent(context: Context, id: Int): PendingIntent {
        val intent = Intent(context, TaskAlarmReceiver::class.java).apply {
            action = ACTION_RING
            putExtra(EXTRA_ID, id)
        }
        return PendingIntent.getBroadcast(
            context,
            id,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /**
     * 注册一条闹钟。返回 false 只在 AlarmManager 抛异常时出现。
     *
     * 用 setAlarmClock 而不是 setExactAndAllowWhileIdle：后者在 vivo 等国产 ROM
     * 息屏进入 Doze 后会被省电策略推迟到下一个维护窗口（真机实测 15:08 的闹钟
     * 被推到 15:11:49 才响）。setAlarmClock 是系统闹钟专用的最高优先级接口，
     * Doze / 省电模式下也按时唤醒，还会在状态栏显示闹钟图标。
     */
    fun schedule(context: Context, id: Int, whenMs: Long, title: String, body: String): Boolean {
        ensureChannel(context)
        val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return false
        val pi = ringPendingIntent(context, id)
        fun persist() {
            prefs(context).edit().putString(
                key(id),
                JSONObject().apply {
                    put("when", whenMs)
                    put("title", title)
                    put("body", body)
                }.toString(),
            ).apply()
        }
        return try {
            val showIntent = PendingIntent.getActivity(
                context,
                id,
                Intent(context, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            am.setAlarmClock(AlarmManager.AlarmClockInfo(whenMs, showIntent), pi)
            persist()
            true
        } catch (e: Exception) {
            Log.w("TaskAlarm", "setAlarmClock failed: ${e.message}, fallback")
            try {
                val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                    am.canScheduleExactAlarms()
                if (canExact) {
                    am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, whenMs, pi)
                } else {
                    am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, whenMs, pi)
                }
                persist()
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    /** 取消闹钟并撤掉正在响的通知（重复调用安全）。 */
    fun cancel(context: Context, id: Int) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
        runCatching { am?.cancel(ringPendingIntent(context, id)) }
        val edit = prefs(context).edit().remove(key(id))
        val active = prefs(context).getString(ACTIVE_KEY, null)
        if (active != null) {
            val activeId = runCatching { JSONObject(active).optInt("id") }.getOrNull()
            if (activeId == id) edit.remove(ACTIVE_KEY)
        }
        edit.apply()
        runCatching { NotificationManagerCompat.from(context).cancel(id) }
    }

    /** 正在响铃的闹钟（id, title, body）；没有则返回 null。 */
    fun currentRinging(context: Context): Triple<Int, String, String>? {
        val raw = prefs(context).getString(ACTIVE_KEY, null) ?: return null
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        val id = json.optInt("id", 0)
        if (id == 0) return null
        return Triple(id, json.optString("title"), json.optString("body"))
    }

    /** 到点：发闹钟通知（铃声由通知通道播放），并尽量拉起全屏闹钟界面。 */
    fun ring(context: Context, id: Int) {
        val raw = prefs(context).getString(key(id), null)
        val json = runCatching { JSONObject(raw ?: "{}") }.getOrNull() ?: JSONObject()
        val title = json.optString("title").ifEmpty { "待办提醒" }
        val body = json.optString("body")
        // 已触发：从待恢复列表里移除，免得重启后被当成未触发再响一遍。
        prefs(context).edit()
            .remove(key(id))
            .putString(
                ACTIVE_KEY,
                JSONObject().apply {
                    put("id", id)
                    put("title", title)
                    put("body", body)
                }.toString(),
            )
            .apply()
        Log.i("TaskAlarm", "ring id=$id title=$title")

        ensureChannel(context)
        val ringIntent = Intent(context, AlarmRingActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP,
            )
            putExtra(EXTRA_ID, id)
            putExtra(EXTRA_TITLE, title)
            putExtra(EXTRA_BODY, body)
        }
        val fullScreenPi = PendingIntent.getActivity(
            context,
            id,
            ringIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val dismissPi = PendingIntent.getBroadcast(
            context,
            id,
            Intent(context, TaskAlarmReceiver::class.java).apply {
                action = ACTION_DISMISS
                putExtra(EXTRA_ID, id)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val canNotify = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        if (canNotify) {
            val builder = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setContentTitle(title)
                .setContentText(body)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setContentIntent(fullScreenPi)
                .setFullScreenIntent(fullScreenPi, true)
                // 从通知栏划掉也停止响铃（和点「关闭闹钟」等效）
                .setDeleteIntent(dismissPi)
                .addAction(android.R.drawable.ic_lock_idle_alarm, "关闭闹钟", dismissPi)
            val notification = builder.build()
            // FLAG_INSISTENT：铃声循环到通知被关闭为止
            notification.flags = notification.flags or Notification.FLAG_INSISTENT
            runCatching { NotificationManagerCompat.from(context).notify(id, notification) }
                .onFailure { Log.w("TaskAlarm", "notify failed: ${it.message}") }
        }
        // 界面由通知的 fullScreenIntent 拉起：系统按全屏通知权限决定是否弹。
        // 不要在接收器里自己 startActivity——Android 10+ 一律被后台启动限制拦掉
        // （BAL_BLOCK），真机上反而会留下一条被系统立即取消的启动记录、把全屏
        // 拉起的那次也冲掉（表现为界面一闪而过）。
    }

    /** 开机 / 升级后把还没到点的闹钟重新挂回 AlarmManager。 */
    fun rescheduleAll(context: Context) {
        val now = System.currentTimeMillis()
        val entries = HashMap(prefs(context).all)
        for ((k, v) in entries) {
            if (!k.startsWith(KEY_PREFIX)) continue
            val id = k.removePrefix(KEY_PREFIX).toIntOrNull() ?: continue
            val json = runCatching { JSONObject(v as? String ?: "") }.getOrNull()
            if (json == null) {
                prefs(context).edit().remove(k).apply()
                continue
            }
            val whenMs = json.optLong("when", 0L)
            if (whenMs <= now) {
                prefs(context).edit().remove(k).apply()
                continue
            }
            schedule(
                context,
                id,
                whenMs,
                json.optString("title"),
                json.optString("body"),
            )
        }
    }
}

/** 闹钟到点 / 用户点「关闭闹钟」/ 通过通知进入页面的广播入口。 */
class TaskAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getIntExtra(TaskAlarm.EXTRA_ID, 0)
        when (intent.action) {
            TaskAlarm.ACTION_RING -> TaskAlarm.ring(context, id)
            TaskAlarm.ACTION_DISMISS -> TaskAlarm.cancel(context, id)
        }
    }
}

/** 重启 / 覆盖安装后系统会清空 AlarmManager 里的闹钟，这里补挂回去。 */
class TaskAlarmBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            "android.intent.action.QUICKBOOT_POWERON",
            -> runCatching { TaskAlarm.rescheduleAll(context) }
        }
    }
}
