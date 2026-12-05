package cn.lighttodo.todo

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import java.io.File
import java.util.Calendar

/**
 * 桌面小组件的数据读写。
 *
 * 为什么不把数据交给 Flutter 传：小组件必须能在 **App 没启动时** 显示 ——
 * 开机后、系统每 30 分钟定时刷新时、用户在桌面上一直放着不动时。这些时机
 * Dart 进程根本不存在，唯一始终可用的数据源就是 drift 建的那个 SQLite 文件。
 *
 * 所以这里直接读库，字段格式按 drift 的约定来（不要凭感觉改）：
 * * `due_at` / `completed_at` / `updated_at` 存的是 **unix 秒**（drift 默认的
 *   DateTime 存储方式，不是毫秒）；
 * * `done` / `deleted` 存 0/1；
 * * 库文件名 = 当前空间名 + `.sqlite`，目录是 `getApplicationDocumentsDirectory()`
 *   在 Android 上的落地位置 —— 也就是 `context.getDir("flutter", MODE_PRIVATE)`。
 *
 * 写入（在桌面上勾选完成）也走这里。写完后 sync_queue 触发器会自动把这一行
 * 记成待同步，App 回到前台时补一次推送即可；重复任务的「下一次」由 Dart 侧
 * 补生成（见 lib/data/home_widget.dart），原生这边只负责把该任务记进回执队列。
 */
object TodoWidgetData {

    /** 和 Dart 侧 HomeWidgetBridge 共用的私有偏好文件名，不跟业务数据混。 */
    private const val PREFS_NAME = "todo_widget"
    private const val KEY_DB_NAME = "db_name"
    private const val KEY_PENDING_RECURRING = "pending_recurring"

    /**
     * 还没被 Dart 侧告知当前空间时用的库名。
     *
     * `qingdan` 是本机空间的库（也是老版本唯一的库），绝大多数用户就是这个。
     */
    private const val DEFAULT_DB_NAME = "qingdan"

    /** SQLite 忙等上限：App 正在写库时稍等一下，别直接失败。 */
    private const val BUSY_TIMEOUT_MS = 2500

    /** 一次读进内存的一条待办。 */
    class WidgetTask(
        val id: String,
        val title: String,
        /** unix 秒；调用方已保证非空。 */
        val dueAt: Long,
        val priority: Int,
    )

    /** 刷新一次小组件要用到的全部数据。 */
    class Snapshot(val tasks: List<WidgetTask>, val total: Int)

    // ------------------------------------------------------------ 库位置

    /**
     * 当前空间的数据库文件；还没建库（全新安装、从没打开过 App）时返回 null。
     *
     * 用 `getDir("flutter", ...)` 而不是硬编码路径：path_provider 的
     * getApplicationDocumentsDirectory() 在 Android 上就是
     * `Context.getDir("flutter", MODE_PRIVATE).path`（见 path_provider_android 源码），
     * 两者必须指向同一个目录，否则小组件读的是一个不存在的文件。
     */
    fun databaseFile(context: Context): File? {
        val name = dbName(context)
        if (name.isBlank()) return null
        val dir = context.getDir("flutter", Context.MODE_PRIVATE)
        val file = File(dir, "$name.sqlite")
        return if (file.exists()) file else null
    }

    fun dbName(context: Context): String {
        val stored = prefs(context).getString(KEY_DB_NAME, null)?.trim().orEmpty()
        return stored.ifEmpty { DEFAULT_DB_NAME }
    }

    /**
     * Dart 侧在启动 / 切空间时告诉我们「现在用的是哪个库」。
     *
     * 只记名字，不动文件；下一次刷新就会读这个库。
     */
    fun setDbName(context: Context, name: String) {
        val value = name.trim()
        if (value.isEmpty() || value == dbName(context)) return
        prefs(context).edit().putString(KEY_DB_NAME, value).apply()
    }

    // ------------------------------------------------------------ 时间

    /** [offsetDays] 天后的 00:00（本地时区），单位毫秒。 */
    fun startOfDay(offsetDays: Int = 0): Long {
        val calendar = Calendar.getInstance()
        calendar.set(Calendar.HOUR_OF_DAY, 0)
        calendar.set(Calendar.MINUTE, 0)
        calendar.set(Calendar.SECOND, 0)
        calendar.set(Calendar.MILLISECOND, 0)
        if (offsetDays != 0) {
            calendar.add(Calendar.DAY_OF_YEAR, offsetDays)
        }
        return calendar.timeInMillis
    }

    /** 标题行右侧的日期文案，例如「11月16日 周日」。 */
    fun dateLabel(): String {
        val calendar = Calendar.getInstance()
        val week = arrayOf("周日", "周一", "周二", "周三", "周四", "周五", "周六")
        val index = calendar.get(Calendar.DAY_OF_WEEK) - 1
        return "${calendar.get(Calendar.MONTH) + 1}月" +
            "${calendar.get(Calendar.DAY_OF_MONTH)}日 ${week[index]}"
    }

    // ------------------------------------------------------------ 读

    /**
     * 读「今天 + 逾期」的未完成待办。
     *
     * 返回 null 表示**读失败**（库被锁、文件损坏等），调用方要保留上一次的画面，
     * 而不是显示成「今天没有待办」——那会让用户以为数据没了。
     */
    fun loadToday(context: Context, limit: Int): Snapshot? {
        val file = databaseFile(context) ?: return Snapshot(emptyList(), 0)
        val db = openOrNull(file, writable = false) ?: return null
        return try {
            // 只算到「今天结束」：明天及以后的事不该占小组件的位置。
            val beforeSeconds = startOfDay(1) / 1000
            val total = countOpen(db, beforeSeconds)
            val tasks = if (total == 0) emptyList() else queryOpen(db, beforeSeconds, limit)
            Snapshot(tasks, total)
        } catch (e: Exception) {
            android.util.Log.d(TAG, "读取小组件数据失败：${e.message}")
            null
        } finally {
            runCatching { db.close() }
        }
    }

    private fun countOpen(db: SQLiteDatabase, beforeSeconds: Long): Int {
        db.rawQuery(
            "SELECT COUNT(*) FROM tasks " +
                "WHERE deleted = 0 AND done = 0 AND due_at IS NOT NULL AND due_at < ?",
            arrayOf(beforeSeconds.toString()),
        ).use { cursor ->
            return if (cursor.moveToFirst()) cursor.getInt(0) else 0
        }
    }

    private fun queryOpen(
        db: SQLiteDatabase,
        beforeSeconds: Long,
        limit: Int,
    ): List<WidgetTask> {
        val safeLimit = limit.coerceIn(1, 50)
        val tasks = mutableListOf<WidgetTask>()
        // LIMIT 直接拼字符串：safeLimit 是内部算出来的整数，不存在注入面。
        db.rawQuery(
            "SELECT id, title, due_at, priority FROM tasks " +
                "WHERE deleted = 0 AND done = 0 AND due_at IS NOT NULL AND due_at < ? " +
                "ORDER BY due_at ASC, sort_order ASC LIMIT $safeLimit",
            arrayOf(beforeSeconds.toString()),
        ).use { cursor ->
            while (cursor.moveToNext()) {
                tasks.add(
                    WidgetTask(
                        id = cursor.getString(0) ?: continue,
                        title = cursor.getString(1).orEmpty(),
                        dueAt = cursor.getLong(2),
                        priority = cursor.getInt(3),
                    ),
                )
            }
        }
        return tasks
    }

    // ------------------------------------------------------------ 写（勾选完成）

    /**
     * 在桌面上把一条待办勾成完成。
     *
     * 只更新 `done` / `completed_at` / `updated_at` 三列，其他字段一律不碰，
     * 和 Dart 侧 TaskRepository.toggle() 写入的内容保持一致。重复任务这里
     * **不生成下一次**：那套规则（含「同一天已有实例就不重复创建」）在 Dart 里，
     * 这里只把 id 记进回执队列，App 下次回到前台时补上。
     *
     * 返回 true 表示真的写成了一行（任务已删、已完成、id 不存在都会返回 false）。
     */
    fun complete(context: Context, taskId: String): Boolean {
        if (taskId.isBlank()) return false
        val file = databaseFile(context) ?: return false
        val db = openOrNull(file, writable = true) ?: return false
        return try {
            var recurrence = ""
            db.rawQuery(
                "SELECT recurrence FROM tasks " +
                    "WHERE id = ? AND deleted = 0 AND done = 0",
                arrayOf(taskId),
            ).use { cursor ->
                if (!cursor.moveToFirst()) return false
                recurrence = cursor.getString(0).orEmpty()
            }

            val nowSeconds = System.currentTimeMillis() / 1000
            val values = ContentValues().apply {
                put("done", 1)
                put("completed_at", nowSeconds)
                put("updated_at", nowSeconds)
            }
            val rows = db.update(
                "tasks",
                values,
                "id = ? AND done = 0",
                arrayOf(taskId),
            )
            if (rows <= 0) return false

            if (recurrence.isNotBlank()) {
                rememberPendingRecurring(context, taskId)
            }
            true
        } catch (e: Exception) {
            android.util.Log.d(TAG, "勾选待办失败：${e.message}")
            false
        } finally {
            runCatching { db.close() }
        }
    }

    /**
     * 取出「在桌面上勾掉的重复任务」id 列表，并清空回执。
     *
     * Dart 侧拿它补生成下一次任务。先取后清：即使这次处理中途失败，
     * 任务本身也已经完成了，不会退回到未完成。
     */
    fun takePendingRecurring(context: Context): List<String> {
        val prefs = prefs(context)
        val raw = prefs.getStringSet(KEY_PENDING_RECURRING, null) ?: return emptyList()
        val ids = raw.toList()
        if (ids.isNotEmpty()) {
            prefs.edit().remove(KEY_PENDING_RECURRING).apply()
        }
        return ids
    }

    private fun rememberPendingRecurring(context: Context, taskId: String) {
        val prefs = prefs(context)
        val current = prefs.getStringSet(KEY_PENDING_RECURRING, null)?.toMutableSet()
            ?: mutableSetOf()
        current.add(taskId)
        // 必须传副本：直接传 current 再改会让 SharedPreferences 的 set 处于不一致状态。
        prefs.edit().putStringSet(KEY_PENDING_RECURRING, HashSet(current)).apply()
    }

    // ------------------------------------------------------------ 内部

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    /**
     * 只读 / 可写地打开库。
     *
     * 一律不建库：小组件绝不会替 App 创建一个空数据库。如果文件还不存在，
     * 说明用户从没打开过 App，调用方按「没有待办」处理。
     */
    private fun openOrNull(file: File, writable: Boolean): SQLiteDatabase? {
        return try {
            val flags = if (writable) {
                SQLiteDatabase.OPEN_READWRITE
            } else {
                SQLiteDatabase.OPEN_READONLY
            }
            SQLiteDatabase.openDatabase(file.path, null, flags).also { db ->
                // App 正在写库时会短暂锁住文件，等一会儿比直接失败好。
                runCatching {
                    db.rawQuery("PRAGMA busy_timeout=$BUSY_TIMEOUT_MS", null).use { }
                }
            }
        } catch (e: Exception) {
            android.util.Log.d(TAG, "打开数据库失败：${e.message}")
            null
        }
    }

    private const val TAG = "TodoWidget"
}
