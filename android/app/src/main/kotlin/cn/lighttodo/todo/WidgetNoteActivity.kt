package cn.lighttodo.todo

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.graphics.BitmapFactory
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/** 每个待办弹窗持有自己的草稿。大段 Markdown 和图片不经过 Intent。 */
class WidgetNoteDraft(context: Context, val revision: Int, var text: String) {
    val id = UUID.randomUUID().toString()
    val cache = File(context.cacheDir, "widget-note-$id")
    var root: File? = null
    private val copied = mutableListOf<File>()
    private val removed = mutableListOf<File>()

    fun dispose() {
        active.remove(id)
        cache.listFiles()?.forEach { it.delete() }
        cache.delete()
    }

    /** 仅提交正文仍引用的草稿图。附件记录、上传队列和任务使用同一事务。 */
    fun attach(db: SQLiteDatabase, taskId: String, original: String, now: Long) {
        val directory = root ?: return
        val keep = names(text)
        val existing = names(original)
        for (name in keep - existing) {
            require(newImage.matches(name))
            val source = File(cache, name)
            val target = File(directory, name)
            val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(source.path, size)
            require(size.outWidth > 0 && size.outHeight > 0 && target.createNewFile())
            copied.add(target)
            source.inputStream().use { input -> target.outputStream().use { input.copyTo(it) } }
            val values = ContentValues().apply {
                put("id", name.removeSuffix(".jpg"))
                put("file_name", name)
                put("byte_size", target.length())
            }
            db.insertOrThrow("attachments", null, ContentValues(values).apply {
                put("task_id", taskId)
                put("width", size.outWidth)
                put("height", size.outHeight)
                put("created_at", now)
            })
            db.insertOrThrow("attachment_uploads", null, values.apply {
                put("next_try_at", now)
                put("queued_at", now)
            })
        }
        for (name in existing - keep) {
            if (!newImage.matches(name)) continue
            if (db.delete("attachments", "task_id = ? AND file_name = ?", arrayOf(taskId, name)) > 0) {
                db.delete("attachment_uploads", "file_name = ?", arrayOf(name))
                removed.add(File(directory, name))
            }
        }
    }

    fun finishWrite(success: Boolean) {
        // 失败时保留草稿以便重试。旧图只有在成功提交后才清理。
        (if (success) removed else copied).forEach { it.delete() }
        removed.clear()
        copied.clear()
    }

    companion object {
        val active = ConcurrentHashMap<String, WidgetNoteDraft>()
        private val imageLink = Regex("""!\[[^\]]*\]\(attachments/([^)\s]+)\)""")
        private val newImage = Regex("""[a-f0-9-]{36}\.jpg""")
        fun names(text: String) = imageLink.findAll(text).map { it.groupValues[1] }.toSet()
    }
}

/** 独立透明窗口，只启动笔记编辑器，关闭后回到原生待办弹窗。 */
class WidgetNoteActivity : FlutterActivity() {
    override fun getDartEntrypointFunctionName() = "widgetNoteMain"
    override fun getBackgroundMode() = BackgroundMode.transparent

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val draft = WidgetNoteDraft.active[intent.getStringExtra("draft").orEmpty()]
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cn.lighttodo.todo/widget_note")
            .setMethodCallHandler { call, result ->
                if (draft == null || draft.revision != TodoWidgetData.spaceRevision(this)) {
                    result.error("stale", "当前空间已变更", null)
                    finish()
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "read" -> result.success(mapOf(
                        "text" to draft.text, "cache" to draft.cache.path,
                        "database" to TodoWidgetData.dbName(this),
                    ))
                    "done" -> {
                        val root = File(call.argument<String>("root").orEmpty()).canonicalFile
                        val base = File(filesDir, "attachments").canonicalFile
                        if (root != base && !root.path.startsWith(base.path + File.separator)) {
                            result.error("directory", "图片目录不可用", null)
                            return@setMethodCallHandler
                        }
                        draft.root = root
                        draft.text = call.argument<String>("text").orEmpty()
                        result.success(null)
                        setResult(RESULT_OK)
                        finish()
                    }
                    "cancel" -> { result.success(null); finish() }
                    else -> result.notImplemented()
                }
            }
    }
}
