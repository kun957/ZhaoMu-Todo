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
 * 闹钟式提醒的原生实现：待办提醒 + 番茄专注到点提醒共用这一套。
 *
 * 为什么不走 flutter_local_notifications 的 fullScreenIntent：插件的全屏 Intent
 * 固定拉起 launch intent（也就是 MainActivity），到点只有主界面、没有关闹钟的
 * 地方；铃声响到用户自己划掉通知才停。这里自己挂 AlarmManager，到点发一条
 * 闹钟通知（系统闹钟铃声 + USAGE_ALARM + FLAG_INSISTENT），全屏 Intent 指向
 * [AlarmRingActivity]，通知上也有「关闭闹钟」按钮。
 *
 * 番茄专注和待办用不同的 alarm id 区间，并把 kind 写进 SharedPreferences：
 * 两者都是持久的，开机 / 升级后由 [TaskAlarmBootReceiver] 把还没到点的闹钟
 * 重新挂回；番茄专注的倒计时另外落在 Dart 侧 SharedPreferences，重进 App 时
 * 按绝对结束时间继续，若后台期间已经到点则补写专注记录、不再重复响铃。
 */
object TaskAlarm {
    const val CHANNEL_ID = "todo_alarm_v2"
    const val SILENT_CHANNEL_ID = "todo_alarm_silent_v1"
    const val EXTRA_ID = "alarm_id"
    const val EXTRA_TITLE = "alarm_title"
    const val EXTRA_BODY = "alarm_body"

    /** 番茄专注的闹钟 id：待办通知 id 从 100000 起，绝不会撞。 */
    const val FOCUS_ALARM_ID = 1
    private const val KIND_TASK = "task"
    private const val KIND_FOCUS = "focus"

    const val ACTION_RING = "cn.lighttodo.todo.alarm.RING"
    const val ACTION_DISMISS = "cn.lighttodo.todo.alarm.DISMISS"

    private const val PREFS = "task_alarm"
    private const val KEY_PREFIX = "alarm_"
    private const val ACTIVE_KEY = "active_ringing"
    private const val KEY_RING_IN_DND_FOCUS = "ring_in_dnd_focus"
    private const val ALARM_ALERT_URI = "content://settings/system/alarm_alert"

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun key(id: Int) = "$KEY_PREFIX$id"

    /** 番茄专注在勿扰模式下是否仍响铃，默认开（沿用系统闹钟通道的穿透规则）。 */
    fun focusRingInDnd(context: Context): Boolean =
        prefs(context).getBoolean(KEY_RING_IN_DND_FOCUS, true)

    fun setFocusRingInDnd(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_RING_IN_DND_FOCUS, enabled).apply()
    }

    /**
     * 系统是否处于勿扰模式：重要打扰 / 仅闹钟 / 完全静音都算。
     * 读当前中断过滤器不需要任何权限（修改才需要 ACCESS_NOTIFICATION_POLICY）。
     */
    private fun isDndActive(context: Context): Boolean {
        val nm = context.getSystemService(NotificationManager::class.java) ?: return false
        return runCatching {
            nm.currentInterruptionFilter != NotificationManager.INTERRUPTION_FILTER_ALL
        }.getOrDefault(false)
    }

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        val name = "闹钟提醒"
        val description = "待办与番茄专注的闹钟式提醒（锁屏弹出、闹钟铃声）"
        val existing = nm.getNotificationChannel(CHANNEL_ID)
        if (existing != null) {
            // 通道创建后声音/音频流不可改，但名称和描述可以更新，老用户也会看到新名字。
            if (existing.name != name || existing.description != description) {
                existing.setName(name)
                existing.description = description
                nm.createNotificationChannel(existing)
            }
        } else {
            val channel = NotificationChannel(
                CHANNEL_ID,
                name,
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                this.description = description
                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .build()
                setSound(Uri.parse(ALARM_ALERT_URI), attrs)
                enableVibration(true)
            }
            nm.createNotificationChannel(channel)
        }
        // 勿扰期间关掉响铃时走这条无声、无震动、不弹全屏的静默通道。
        val silentName = "勿扰静默提醒"
        val silentDescription = "勿扰模式下关闭响铃时的番茄专注静默通知"
        val silentExisting = nm.getNotificationChannel(SILENT_CHANNEL_ID)
        if (silentExisting == null) {
            nm.createNotificationChannel(
                NotificationChannel(
                    SILENT_CHANNEL_ID,
                    silentName,
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setDescription(silentDescription)
                    setSound(null, null)
                    enableVibration(false)
                },
            )
        } else if (silentExisting.name != silentName ||
            silentExisting.description != silentDescription
        ) {
            silentExisting.setName(silentName)
            silentExisting.setDescription(silentDescription)
            nm.createNotificationChannel(silentExisting)
        }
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
    fun schedule(
        context: Context,
        id: Int,
        whenMs: Long,
        title: String,
        body: String,
        kind: String = KIND_TASK,
    ): Boolean {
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
                    put("kind", kind)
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

    /** 番茄专注这一轮结束的闹钟（与待办分开的 id 和 kind）。 */
    fun scheduleFocus(context: Context, whenMs: Long, title: String, body: String): Boolean =
        schedule(context, FOCUS_ALARM_ID, whenMs, title, body, kind = KIND_FOCUS)

    /** 取消番茄专注的闹钟（暂停 / 放弃 / 改时长时）。 */
    fun cancelFocus(context: Context) = cancel(context, FOCUS_ALARM_ID)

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

    /**
     * 到点：发闹钟通知（铃声由通知通道播放），并尽量拉起全屏闹钟界面。
     *
     * 若这是番茄专注的闹钟、系统正处于勿扰模式、且用户关了专注页的「勿扰时响铃」，
     * 则改发一条静默通知：无声、无震动、不弹全屏，只在通知栏留下提醒。
     * 待办闹钟不受这个开关影响。Android 不允许三方 App 强行绕过系统勿扰规则，
     * 所以开关打开时仍是走闹钟通道、由系统决定闹钟能否穿透。
     */
    fun ring(context: Context, id: Int) {
        val raw = prefs(context).getString(key(id), null)
        val json = runCatching { JSONObject(raw ?: "{}") }.getOrNull() ?: JSONObject()
        val title = json.optString("title").ifEmpty { "闹钟提醒" }
        val body = json.optString("body")
        val silent = json.optString("kind", KIND_TASK) == KIND_FOCUS &&
            isDndActive(context) && !focusRingInDnd(context)
        // 已触发：从待恢复列表里移除，免得重启后被当成未触发再响一遍。
        // 静默分支不动 ACTIVE_KEY，免得冲掉上一条可能还在响的闹钟。
        val edit = prefs(context).edit().remove(key(id))
        if (!silent) {
            edit.putString(
                ACTIVE_KEY,
                JSONObject().apply {
                    put("id", id)
                    put("title", title)
                    put("body", body)
                }.toString(),
            )
        }
        edit.apply()
        Log.i("TaskAlarm", "ring id=$id title=$title silent=$silent")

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
            val notification = if (silent) {
                val openAppPi = PendingIntent.getActivity(
                    context,
                    id,
                    Intent(context, MainActivity::class.java).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                NotificationCompat.Builder(context, SILENT_CHANNEL_ID)
                    .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setPriority(NotificationCompat.PRIORITY_LOW)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .setContentIntent(openAppPi)
                    .setDeleteIntent(dismissPi)
                    .build()
            } else {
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
                    .addAction(
                        android.R.drawable.ic_lock_idle_alarm,
                        "关闭闹钟",
                        dismissPi,
                    )
                builder.build().apply {
                    // FLAG_INSISTENT：铃声循环到通知被关闭为止
                    flags = flags or Notification.FLAG_INSISTENT
                }
            }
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
                kind = json.optString("kind", KIND_TASK),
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
