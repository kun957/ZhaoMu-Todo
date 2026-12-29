package cn.lighttodo.todo

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import org.json.JSONArray
import java.io.File
import java.util.Calendar
import java.util.UUID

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
 * 写入（新建、编辑、完成和撤销）也走这里。写完后 sync_queue 触发器会自动把这一行
 * 记成待同步，App 回到前台时补一次推送即可；重复任务的「下一次」由 Dart 侧
 * 补生成（见 lib/data/home_widget.dart），原生这边只负责把该任务记进回执队列。
 */
object TodoWidgetData {

    /** 和 Dart 侧 HomeWidgetBridge 共用的私有偏好文件名，不跟业务数据混。 */
    private const val PREFS_NAME = "todo_widget"
    private const val KEY_DB_NAME = "db_name"
    private const val KEY_PENDING_COMPLETED = "pending_completed"
    private const val KEY_SPACE_REVISION = "space_revision"

    /** 当前排序方式（[SortMode.key]）和「桌面上刚选好、等 App 来取」的那一个。 */
    private const val KEY_SORT_MODE = "sort_mode"
    private const val KEY_PENDING_SORT_MODE = "pending_sort_mode"

    /** 是否按标签分组（和 App 的 task_grouping 同一套名字：`none` / `tag`）。 */
    private const val KEY_GROUP_MODE = "group_mode"

    /** 用户手动拖出来的标签分组顺序（JSON 字符串数组）。 */
    private const val KEY_TAG_ORDER = "tag_order"

    /**
     * 还没被 Dart 侧告知当前空间时用的库名。
     *
     * `qingdan` 是本机空间的库（也是老版本唯一的库），绝大多数用户就是这个。
     */
    private const val DEFAULT_DB_NAME = "qingdan"

    /** SQLite 忙等上限：App 正在写库时稍等一下，别直接失败。 */
    private const val BUSY_TIMEOUT_MS = 2500

    /**
     * 小组件的排序方式。
     *
     * [key] 就是 Dart 侧 `TaskSortMode` 的枚举名，两边各存一份、按名字对齐：
     * 名字对不上（老版本、手改坏了）就退回「时间」，不会让卡片空掉。
     */
    enum class SortMode(val key: String) {
        /** 先到期的在前；同一天先建的在前。默认值，和升级前的顺序一致。 */
        DUE_DATE("dueDate"),

        /** 高优先级在前，同一优先级组内按时间 / 组内拖出来的顺序。 */
        PRIORITY("priority"),

        /** 长按拖拽出来的顺序。 */
        CUSTOM("custom");

        /** 点一下排序按钮切到的下一种，转一圈回到开头。 */
        fun next(): SortMode = values()[(ordinal + 1) % values().size]

        companion object {
            val DEFAULT: SortMode = DUE_DATE

            fun parseOrNull(raw: String?): SortMode? =
                values().firstOrNull { it.key == raw }

            fun parse(raw: String?): SortMode = parseOrNull(raw) ?: DEFAULT
        }
    }

    /** 桌面小组件的分组方式（和 App 的 `TaskGrouping` 对齐）。 */
    enum class GroupMode(val key: String) {
        NONE("none"),
        TAG("tag");

        companion object {
            fun parseOrNull(raw: String?): GroupMode? =
                values().firstOrNull { it.key == raw }

            fun parse(raw: String?): GroupMode = parseOrNull(raw) ?: NONE
        }
    }

    /** 每张卡片独立选范围，排序仍跟 App 共用。时间区间按本地自然日左闭右开。 */
    enum class Scope(val label: Int, val empty: Int) {
        TODAY(R.string.widget_today, R.string.widget_empty),
        TOMORROW(R.string.widget_tomorrow, R.string.widget_empty_tomorrow),
        WEEK(R.string.widget_week, R.string.widget_empty_week),
        OVERDUE(R.string.widget_overdue_label, R.string.widget_empty_overdue),
        INBOX(R.string.widget_inbox, R.string.widget_empty_inbox),
        HIGH(R.string.widget_high, R.string.widget_empty_high),
        ALL(R.string.widget_all, R.string.widget_empty_all),
        DONE(R.string.widget_done, R.string.widget_empty_done);

        fun initialDate(): Long? = when (this) {
            INBOX -> null
            TOMORROW -> startOfDay(1) / 1000
            else -> startOfDay() / 1000
        }

        fun where(): String {
            val today = startOfDay() / 1000
            val tomorrow = startOfDay(1) / 1000
            val filter = when (this) {
                TODAY -> "due_at < $tomorrow"
                TOMORROW -> "due_at >= $tomorrow AND due_at < ${startOfDay(2) / 1000}"
                WEEK -> "due_at >= $today AND due_at < ${startOfDay(7) / 1000}"
                OVERDUE -> "due_at < $today"
                INBOX -> "due_at IS NULL"
                HIGH -> "priority = 2"
                ALL -> "1"
                DONE -> return "deleted = 0 AND done = 1 AND completed_at >= $today AND completed_at < $tomorrow"
            }
            return "deleted = 0 AND done = 0 AND $filter"
        }
    }

    fun scope(context: Context, id: Int): Scope {
        val key = prefs(context).getString("scope_$id", null)
        return Scope.values().firstOrNull { it.name == key } ?: Scope.TODAY
    }

    fun setScope(context: Context, id: Int, scope: Scope) {
        prefs(context).edit().putString("scope_$id", scope.name).apply()
    }

    data class WidgetTask(
        val id: String,
        val title: String,
        val dueAt: Long?,
        val priority: Int,
        val done: Boolean,
        val createdAt: Long,
        val updatedAt: Long,
        val tag: String? = null,
        val notes: String = "",
        val markdown: String? = null,
    )

    /** 小组件列表里的一行：标签分组头，或者一条任务。 */
    sealed class WidgetItem {
        data class Section(val tag: String?) : WidgetItem()
        data class Entry(val task: WidgetTask) : WidgetItem()
    }

    /**
     * 待办标签规范化（和 Dart 的 `normalizeTag` 对齐）：去首尾空白、合并连续空白、
     * 按 Unicode 码点限制 20 字；空串归一成 null（未分类）。
     */
    fun normalizeTag(raw: String?): String? {
        val text = raw?.trim()?.replace(Regex("\\s+"), " ") ?: return null
        if (text.isEmpty()) return null
        val count = text.codePointCount(0, text.length)
        if (count <= 20) return text
        return text.substring(0, text.offsetByCodePoints(0, 20))
    }

    /** 输入的新标签和已有标签忽略大小写相同时，沿用已有写法。 */
    fun resolveTag(raw: String?, existing: List<String>): String? {
        val normalized = normalizeTag(raw) ?: return null
        return existing.firstOrNull { it.equals(normalized, ignoreCase = true) } ?: normalized
    }

    fun spaceRevision(context: Context): Int = prefs(context).getInt(KEY_SPACE_REVISION, 0)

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
    @Synchronized
    fun setDbName(context: Context, name: String) {
        val value = name.trim()
        if (value.isEmpty() || value == dbName(context)) return
        prefs(context).edit().putString(KEY_DB_NAME, value)
            .putInt(KEY_SPACE_REVISION, spaceRevision(context) + 1).apply()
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

    private const val COLUMNS = "id, title, due_at, priority, done, created_at, updated_at, tag"

    private fun android.database.Cursor.task() = WidgetTask(
        getString(0), getString(1).orEmpty(), if (isNull(2)) null else getLong(2),
        getInt(3), getInt(4) != 0, getLong(5), getLong(6),
        if (isNull(7)) null else normalizeTag(getString(7)),
    )

    // 外壳只要总数，列表只要行。两处共用同一个筛选条件，避免每次重画查两遍。
    fun count(context: Context, scope: Scope): Int? = withDb(context) { db ->
        db.rawQuery("SELECT COUNT(*) FROM tasks WHERE ${scope.where()}", null).use {
            it.moveToFirst()
            it.getInt(0)
        }
    }

    /** 当前库里所有标签，按 App 里的分组顺序（手动顺序优先）排。 */
    fun allTags(context: Context): List<String> =
        withDb(context) { db -> mergeTagOrder(tagOrderFromDb(db), tagOrder(context)) }.orEmpty()

    /**
     * 按当前处理方式读列表：不分组时是一串任务；按标签分组时在组前插入
     * [WidgetItem.Section]（未分类固定最后）。排序规则和 App 列表一致：
     * 分组内的自定义顺序使用独立的 `tag_rank`，不是平铺时的 `sort_order`。
     */
    fun loadItems(context: Context, scope: Scope): List<WidgetItem> = withDb(context) { db ->
        val mode = sortMode(context)
        if (scope == Scope.DONE) {
            val order = "ORDER BY completed_at DESC, id ASC"
            val sql = "SELECT $COLUMNS FROM tasks WHERE ${scope.where()} $order LIMIT ${TodoWidgetRenderer.MAX_ITEMS}"
            val tasks = db.rawQuery(sql, null).use { cursor ->
                buildList { while (cursor.moveToNext()) add(cursor.task()) }
            }
            return@withDb tasks.map { WidgetItem.Entry(it) }
        }

        if (groupMode(context) != GroupMode.TAG) {
            val sql = "SELECT $COLUMNS FROM tasks WHERE ${scope.where()} ${orderBy(mode)} LIMIT ${TodoWidgetRenderer.MAX_ITEMS}"
            val tasks = db.rawQuery(sql, null).use { cursor ->
                buildList { while (cursor.moveToNext()) add(cursor.task()) }
            }
            return@withDb tasks.map { WidgetItem.Entry(it) }
        }

        val order = if (mode == SortMode.CUSTOM) {
            "ORDER BY tag_rank IS NULL, tag_rank ASC, due_at IS NULL, due_at ASC, created_at ASC, id ASC"
        } else {
            orderBy(mode)
        }
        val sql = "SELECT $COLUMNS FROM tasks WHERE ${scope.where()} $order LIMIT ${TodoWidgetRenderer.MAX_ITEMS}"
        val tasks = db.rawQuery(sql, null).use { cursor ->
            buildList { while (cursor.moveToNext()) add(cursor.task()) }
        }
        val effectiveOrder = mergeTagOrder(tagOrderFromDb(db), tagOrder(context))
        val byTag = LinkedHashMap<String, MutableList<WidgetTask>>()
        var untagged: MutableList<WidgetTask>? = null
        for (task in tasks) {
            val tag = task.tag
            if (tag == null) {
                (untagged ?: mutableListOf<WidgetTask>().also { untagged = it }).add(task)
            } else {
                byTag.getOrPut(tag) { mutableListOf() }.add(task)
            }
        }
        val result = mutableListOf<WidgetItem>()
        val ordered = mutableListOf<String>()
        for (tag in effectiveOrder) {
            if (byTag.containsKey(tag) && tag !in ordered) ordered.add(tag)
        }
        ordered.addAll(byTag.keys.filter { it !in ordered }.sorted())
        for (tag in ordered) {
            result.add(WidgetItem.Section(tag))
            byTag[tag]?.forEach { result.add(WidgetItem.Entry(it)) }
        }
        untagged?.let { list ->
            result.add(WidgetItem.Section(null))
            list.forEach { result.add(WidgetItem.Entry(it)) }
        }
        result
    }.orEmpty()

    private fun tagOrderFromDb(db: SQLiteDatabase): List<String> {
        val out = mutableListOf<String>()
        db.rawQuery(
            "SELECT tag FROM tasks WHERE deleted = 0 AND tag IS NOT NULL AND TRIM(tag) != '' " +
                "GROUP BY tag ORDER BY MIN(created_at) ASC, tag ASC",
            null,
        ).use { cursor ->
            while (cursor.moveToNext()) {
                normalizeTag(cursor.getString(0))?.let { if (it !in out) out.add(it) }
            }
        }
        return out
    }

    private fun mergeTagOrder(derived: List<String>, manual: List<String>): List<String> {
        val existing = derived.toSet()
        val out = mutableListOf<String>()
        val seen = mutableSetOf<String>()
        for (tag in manual) {
            if (tag in existing && seen.add(tag)) out.add(tag)
        }
        for (tag in derived) {
            if (seen.add(tag)) out.add(tag)
        }
        return out
    }

    private fun find(db: SQLiteDatabase, id: String): WidgetTask? = db.rawQuery(
        // 正文只在编辑时加载，避免把长笔记放进桌面列表或点击 Intent。
        "SELECT $COLUMNS, notes, note_markdown FROM tasks WHERE id = ? AND deleted = 0", arrayOf(id),
    ).use { cursor ->
        if (!cursor.moveToFirst()) null else cursor.task().copy(
            notes = cursor.getString(8).orEmpty(), markdown = cursor.getString(9),
        )
    }

    fun find(context: Context, id: String): WidgetTask? = withDb(context) { find(it, id) }

    /**
     * 三种排序对应的 ORDER BY，逐字对齐 App 里 `sortedTasks` 的规则：
     *
     * * 时间 = 截止日期升序 → 创建时间 → 手动顺序；
     * * 紧急 = 优先级降序 → 组内手动顺序（没拖过的 [priority_rank] 为 null，
     *   用 `IS NULL` 把它们排在后面）→ 截止日期 → 创建时间；
     * * 自定义 = 只按手动顺序（[sort_order]）。
     *
     * 末尾都补 `id` 兜底：两条任务字段全一样时，顺序也得稳定，不能每次刷新
     * 都换一下位置。
     */
    private fun orderBy(mode: SortMode): String = when (mode) {
        SortMode.DUE_DATE -> "ORDER BY due_at IS NULL, due_at ASC, created_at ASC, sort_order ASC, id ASC"
        SortMode.PRIORITY -> "ORDER BY priority DESC, priority_rank IS NULL, " +
            "priority_rank ASC, due_at IS NULL, due_at ASC, created_at ASC, id ASC"
        SortMode.CUSTOM -> "ORDER BY sort_order ASC, created_at ASC, id ASC"
    }

    // ------------------------------------------------------------ 桌面写入

    /** 完成和还原是两条明确指令。旧画面上连点两下不会把刚完成的任务再反选。 */
    fun setDone(context: Context, revision: Int, id: String, done: Boolean): Boolean =
        write(context, revision, if (done) id else null) { db ->
            val now = System.currentTimeMillis() / 1000
            val values = ContentValues().apply {
                put("done", if (done) 1 else 0)
                if (done) put("completed_at", now) else putNull("completed_at")
                put("updated_at", now)
            }
            db.update("tasks", values, "id = ? AND done = ? AND deleted = 0",
                arrayOf(id, if (done) "0" else "1")) == 1
        }

    /** 只写桌面表单里的字段。编辑期间任务被删除、完成或在别处改过时不覆盖。 */
    fun save(
        context: Context, revision: Int, original: WidgetTask?, title: String,
        dueAt: Long?, priority: Int, notes: String, draft: WidgetNoteDraft, tag: String?,
    ): Boolean = write(context, revision) { db ->
        val markdown = draft.text
        val taskId = original?.id ?: UUID.randomUUID().toString()
        val text = title.trim()
        if (text.length !in 1..300 || priority !in 0..2) return@write false
        if (original != null && (original.done || find(db, original.id) != original)) return@write false
        val normalizedTag = normalizeTag(tag)
        val oldTag = normalizeTag(original?.tag)
        val now = System.currentTimeMillis() / 1000
        val values = ContentValues().apply {
            put("title", text)
            // 与 TaskRepository 一致，备注是纯文本，清空笔记存 NULL。
            // 只改时间或优先级时，旧笔记的换行和缩进原样保留。
            if (original == null || notes != original.notes) put("notes", notes.trim())
            if (markdown != original?.markdown.orEmpty()) {
                val body = markdown.trim()
                if (body.isEmpty()) putNull("note_markdown") else put("note_markdown", body)
            }
            put("due_at", dueAt)
            put("priority", priority)
            put("updated_at", now)
            if (original == null || original.priority != priority) {
                put("priority_rank", rankFor(db, priority, dueAt, original?.createdAt ?: now))
            }
            if (original == null || normalizedTag != oldTag) {
                if (normalizedTag == null) putNull("tag") else put("tag", normalizedTag)
                val rank = tagRankFor(db, normalizedTag)
                if (rank == null) putNull("tag_rank") else put("tag_rank", rank)
            }
        }
        val saved = if (original == null) {
            val day = if (dueAt == null) "due_at IS NULL" else "due_at = $dueAt"
            val order = db.rawQuery(
                "SELECT MAX(sort_order) FROM tasks WHERE deleted = 0 AND $day", null,
            ).use { it.moveToFirst(); it.getDouble(0) + 1000.0 }
            values.put("id", taskId)
            values.put("created_at", now)
            values.put("sort_order", order)
            db.insertOrThrow("tasks", null, values) != -1L
        } else {
            db.update("tasks", values, "id = ? AND deleted = 0 AND done = 0", arrayOf(original.id)) == 1
        }
        if (saved && markdown != original?.markdown.orEmpty()) {
            draft.attach(db, taskId, original?.markdown.orEmpty(), now)
        }
        saved
    }.also { draft.finishWrite(it) }

    /** 对齐 TaskRepository._tagRankFor：只在标签组拖过之后才有值，新任务排到组尾。 */
    private fun tagRankFor(db: SQLiteDatabase, tag: String?): Double? {
        if (tag == null) return null
        return db.rawQuery(
            "SELECT MAX(tag_rank) FROM tasks WHERE deleted = 0 AND tag = ? AND tag_rank IS NOT NULL",
            arrayOf(tag),
        ).use { cursor ->
            if (!cursor.moveToFirst() || cursor.isNull(0)) null else cursor.getDouble(0) + 1000.0
        }
    }

    /** 对齐 TaskRepository._priorityRankFor，拖过的分组按相邻位置的中值插入。 */
    private fun rankFor(db: SQLiteDatabase, priority: Int, dueAt: Long?, createdAt: Long): Double? {
        var previous: Double? = null
        db.rawQuery(
            "SELECT priority_rank, due_at, created_at FROM tasks WHERE deleted = 0 " +
                "AND priority = ? AND priority_rank IS NOT NULL ORDER BY priority_rank",
            arrayOf(priority.toString()),
        ).use { rows ->
            while (rows.moveToNext()) {
                val rank = rows.getDouble(0)
                val day = if (rows.isNull(1)) Long.MAX_VALUE else rows.getLong(1)
                val target = dueAt ?: Long.MAX_VALUE
                if (day > target || (day == target && rows.getLong(2) > createdAt)) {
                    return previous?.let { (it + rank) / 2 } ?: (rank - 1000)
                }
                previous = rank
            }
        }
        return previous?.plus(1000.0)
    }

    private fun <T> withDb(context: Context, writable: Boolean = false, block: (SQLiteDatabase) -> T): T? {
        val file = databaseFile(context) ?: return null
        val db = openOrNull(file, writable) ?: return null
        return try {
            db.use(block)
        } catch (e: Exception) {
            android.util.Log.w(TAG, "小组件数据库操作失败", e)
            null
        }
    }

    // 切换空间后，旧卡片和未关闭的表单不能把内容写到另一个库。
    @Synchronized
    private fun write(
        context: Context, revision: Int, completedId: String? = null,
        block: (SQLiteDatabase) -> Boolean,
    ): Boolean {
        if (revision != spaceRevision(context)) return false
        val success = withDb(context, writable = true) { db ->
            db.beginTransactionNonExclusive()
            try {
                block(db).also { if (it) db.setTransactionSuccessful() }
            } finally {
                db.endTransaction()
            }
        } == true
        if (!success) return false
        val prefs = prefs(context)
        val name = dbName(context)
        val editor = prefs.edit().putBoolean("changed_$name", true)
        if (completedId != null) {
            val key = "completed_$name"
            val ids = prefs.getStringSet(key, null).orEmpty() + completedId
            editor.putStringSet(key, ids)
        }
        editor.apply()
        return true
    }

    /** 按空间领取回执，旧版未消费的完成记录也保留。 */
    @Synchronized
    fun takeChanges(context: Context, name: String): Map<String, Any> {
        val prefs = prefs(context)
        val key = "completed_$name"
        val ids = prefs.getStringSet(key, null).orEmpty().toMutableSet()
        val editor = prefs.edit().remove(key).remove("changed_$name")
        if (name == dbName(context)) {
            ids.addAll(prefs.getStringSet(KEY_PENDING_COMPLETED, null).orEmpty())
            editor.remove(KEY_PENDING_COMPLETED)
        }
        val changed = ids.isNotEmpty() || prefs.getBoolean("changed_$name", false)
        if (changed) editor.apply()
        return mapOf("changed" to changed, "completed" to ids.toList())
    }

    // ------------------------------------------------------------ 跨天遗留自动移动

    /**
     * Flutter shared_preferences 在 Android 上的落盘文件名和键前缀（插件的固定约定）。
     *
     * 「每日遗留提醒」的开关和模式归 Dart 侧管，小组件不另存一份镜像，
     * 系统刷新卡片时直接读这个文件：用户关掉开关，下一次刷新就停手，
     * 不用等 App 把设置推过来。小组件回调跑在 App 进程里，读的是同一份
     * SharedPreferences 缓存；进程被系统拉起来重画时读到的也是已落盘的值。
     */
    private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
    private const val FLUTTER_KEY_CATCH_UP_ENABLED = "flutter.catch_up_enabled"
    private const val FLUTTER_KEY_CATCH_UP_MODE = "flutter.catch_up_mode"

    /** 小组件上一次执行「自动移到今天」的自然日（yyyy-MM-dd），和 Dart 侧同格式。 */
    private const val KEY_AUTO_MOVED_DAY = "auto_moved_day"

    /** 用户是否在 App 里选了「自动移到今天」（总开关开着 + 模式是 auto）。 */
    private fun autoCatchUpOn(context: Context): Boolean {
        val flutter =
            context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
        return flutter.getBoolean(FLUTTER_KEY_CATCH_UP_ENABLED, true) &&
            flutter.getString(FLUTTER_KEY_CATCH_UP_MODE, "prompt") == "auto"
    }

    /**
     * 「自动移到今天」模式下，把全部遗留待办挪到今天；返回挪走的条数。
     *
     * 为什么要小组件这边也做一份：App 进程过了零点可能根本不在跑，只等
     * Dart 侧挪的话，卡片上的「逾期」要红到用户下次打开 App。系统至少每
     * 30 分钟刷新一次卡片（见 widget_todo_info.xml），顺手在这里处理掉。
     *
     * 和 App 侧同一条规矩——**一个自然日只动一次手**：当天第一次刷新就
     * 处理完并记下日子，之后用户故意新建一条「昨天」的待办不会被挪走。
     * 挪动的字段和 [TaskRepository.moveToDay] 完全对齐（due_at / sort_order /
     * updated_at），重复任务不受影响——「下一次」只在完成时生成，跟日期无关。
     */
    fun autoMoveOverdueToToday(context: Context): Int {
        if (!autoCatchUpOn(context)) return 0
        val prefs = prefs(context)
        val dayLabel = todayLabel()
        if (prefs.getString(KEY_AUTO_MOVED_DAY, null) == dayLabel) return 0
        // 先记日子再动数据：哪怕一条都没挪，今天也算「处理过了」。
        prefs.edit().putString(KEY_AUTO_MOVED_DAY, dayLabel).apply()

        val pending = withDb(context) { db -> overdueIds(db).size } ?: 0
        if (pending == 0) return 0

        var moved = 0
        val done = write(context, spaceRevision(context)) { db ->
            moved = moveOverdueToToday(db)
            true
        }
        return if (done) moved else 0
    }

    /** 本地时区的今天 00:00 之前的未完成待办，按日期升序（和 Dart 的 watchOverdueBefore 一致）。 */
    private fun overdueIds(db: SQLiteDatabase): List<String> = db.rawQuery(
        "SELECT id FROM tasks WHERE deleted = 0 AND done = 0 AND due_at IS NOT NULL " +
            "AND due_at < ${startOfDay() / 1000} ORDER BY due_at ASC, created_at ASC", null,
    ).use { cursor -> buildList { while (cursor.moveToNext()) add(cursor.getString(0)) } }

    /** 逐条改到今天末尾，每档 1000，对齐 TaskRepository.moveToDay 的排法。 */
    private fun moveOverdueToToday(db: SQLiteDatabase): Int {
        val ids = overdueIds(db)
        if (ids.isEmpty()) return 0
        val today = startOfDay() / 1000
        val tomorrow = startOfDay(1) / 1000
        var order = db.rawQuery(
            "SELECT COALESCE(MAX(sort_order), 0) FROM tasks " +
                "WHERE deleted = 0 AND due_at >= $today AND due_at < $tomorrow", null,
        ).use { it.moveToFirst(); it.getDouble(0) } + 1000.0
        val now = System.currentTimeMillis() / 1000
        var moved = 0
        for (id in ids) {
            val values = ContentValues().apply {
                put("due_at", today)
                put("sort_order", order)
                put("updated_at", now)
            }
            if (db.update("tasks", values, "id = ? AND deleted = 0 AND done = 0", arrayOf(id)) == 1) {
                moved++
                order += 1000.0
            }
        }
        return moved
    }

    /** `yyyy-MM-dd`，人肉排查偏好文件时一眼能看懂，和 Dart 侧 [_formatDay] 同格式。 */
    private fun todayLabel(): String {
        val calendar = Calendar.getInstance()
        return "%04d-%02d-%02d".format(
            calendar.get(Calendar.YEAR),
            calendar.get(Calendar.MONTH) + 1,
            calendar.get(Calendar.DAY_OF_MONTH),
        )
    }

    // ------------------------------------------------------------ 排序方式

    /** 小组件当前按哪种方式排。没设置过就是 [SortMode.DEFAULT]。 */
    fun sortMode(context: Context): SortMode =
        SortMode.parse(prefs(context).getString(KEY_SORT_MODE, null))

    /**
     * App 侧告诉我们「列表现在按哪种方式排」——排序方式全局一份，桌面跟着改。
     *
     * 认不出来的名字直接忽略并返回 false（不会把未知值写成默认值）。
     */
    fun setSortMode(context: Context, raw: String): Boolean {
        val mode = SortMode.parseOrNull(raw) ?: return false
        return storeSortMode(context, mode)
    }

    /**
     * 在桌面上点了排序按钮：切到下一种，并记一条回执等 App 来取。
     *
     * 回执不能省：App 回到前台时靠它把 App 列表的排序也切过去，否则桌面按
     * 「紧急」排、App 按「时间」排，用户会以为两处数据不一样。
     */
    fun cycleSortMode(context: Context): SortMode {
        val next = sortMode(context).next()
        storeSortMode(context, next)
        prefs(context).edit().putString(KEY_PENDING_SORT_MODE, next.key).apply()
        return next
    }

    /**
     * 取出「桌面上选好的排序方式」并清空回执；没有就返回 null。
     *
     * 返回的是枚举名（和 Dart 的 `TaskSortMode.name` 一致），Dart 侧直接按名字
     * 解析；名字对不上（比如以后删掉了一种排序）就当没这回事。
     */
    fun takePendingSortMode(context: Context): String? {
        val prefs = prefs(context)
        val raw = prefs.getString(KEY_PENDING_SORT_MODE, null) ?: return null
        prefs.edit().remove(KEY_PENDING_SORT_MODE).apply()
        return if (SortMode.parseOrNull(raw) == null) null else raw
    }

    /** 写进偏好；返回 true 表示真的变了（调用方据此决定要不要重画）。 */
    private fun storeSortMode(context: Context, mode: SortMode): Boolean {
        if (sortMode(context) == mode) return false
        prefs(context).edit().putString(KEY_SORT_MODE, mode.key).apply()
        return true
    }

    // ------------------------------------------------------------ 分组方式与顺序

    fun groupMode(context: Context): GroupMode =
        GroupMode.parse(prefs(context).getString(KEY_GROUP_MODE, null))

    /** App 推来分组方式；认不出来就忽略，返回 true 表示真的变了。 */
    fun setGroupMode(context: Context, raw: String): Boolean {
        val mode = GroupMode.parseOrNull(raw) ?: return false
        if (groupMode(context) == mode) return false
        prefs(context).edit().putString(KEY_GROUP_MODE, mode.key).apply()
        return true
    }

    fun tagOrder(context: Context): List<String> {
        val raw = prefs(context).getString(KEY_TAG_ORDER, null) ?: return emptyList()
        return runCatching {
            val array = JSONArray(raw)
            buildList {
                for (i in 0 until array.length()) {
                    normalizeTag(array.optString(i))?.let { if (it !in this) add(it) }
                }
            }
        }.getOrDefault(emptyList())
    }

    /** App 推来完整的分组顺序；返回 true 表示真的变了。 */
    fun setTagOrder(context: Context, order: List<String>): Boolean {
        val clean = mutableListOf<String>()
        for (item in order) {
            normalizeTag(item)?.let { if (it !in clean) clean.add(it) }
        }
        if (clean == tagOrder(context)) return false
        val array = JSONArray()
        clean.forEach { array.put(it) }
        prefs(context).edit().putString(KEY_TAG_ORDER, array.toString()).apply()
        return true
    }

    // ------------------------------------------------------------ 刷新指纹

    /**
     * 上一次画出来的「外壳文案」（日期 + 空状态提示）。null 表示还没画过。
     *
     * 用来避免每次数据变化都重建整份 RemoteViews：重建会把列表的滚动位置
     * 弹回顶部（用户滑到一半看下面的待办，App 里改个别的东西就跳回去了）。
     * 文案没变时只让列表重读数据，外壳不动。
     */
    fun signature(context: Context, appWidgetId: Int): String? =
        prefs(context).getString(signatureKey(appWidgetId), null)

    fun rememberSignature(context: Context, appWidgetId: Int, value: String) {
        prefs(context).edit().putString(signatureKey(appWidgetId), value).apply()
    }

    /** 小组件被移除时清掉，免得以后再添加时误判成「和上次一样」。 */
    fun forgetWidget(context: Context, appWidgetId: Int) {
        prefs(context).edit().remove(signatureKey(appWidgetId)).remove("scope_$appWidgetId").apply()
    }

    private fun signatureKey(appWidgetId: Int) = "signature_$appWidgetId"

    // ------------------------------------------------------------ 内部

    /** 小组件自己的偏好（库名、排序、外观都在这里）；[WidgetAppearance] 也用这一份。 */
    internal fun prefs(context: Context) =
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
                    db.rawQuery("PRAGMA busy_timeout=$BUSY_TIMEOUT_MS", null).use { it.moveToFirst() }
                }
            }
        } catch (e: Exception) {
            android.util.Log.d(TAG, "打开数据库失败：${e.message}")
            null
        }
    }

    private const val TAG = "TodoWidget"
}
