package cn.lighttodo.todo

import android.app.Activity
import android.app.AlertDialog
import android.app.DatePickerDialog
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.graphics.drawable.Drawable
import android.os.Bundle
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ImageSpan
import android.view.LayoutInflater
import android.view.View
import android.view.WindowManager
import android.widget.EditText
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.TextView
import android.widget.Toast
import cn.lighttodo.todo.TodoWidgetData.Scope
import cn.lighttodo.todo.TodoWidgetData.WidgetTask
import java.util.Calendar
import java.util.concurrent.Executors

/** 只在桌面显示一个轻量弹窗。集合行共用一个显式 Activity 模板，勾选时不弹窗。 */
class WidgetActionActivity : Activity() {
    private val widgetId by lazy {
        intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
    }
    private val revision by lazy { intent.getIntExtra(REVISION, -1) }
    private val scope by lazy { TodoWidgetData.scope(this, widgetId) }
    private var dialog: AlertDialog? = null
    private var saving = false
    private var note: WidgetNoteDraft? = null
    private var noteButton: TextView? = null

    private fun displayNote() {
        val text = note?.text.orEmpty()
        noteButton?.setText(if (text.isBlank()) R.string.widget_write_note else R.string.widget_has_note)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == NOTE_REQUEST) displayNote()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // 避免系统重建 Activity 时重放点击，尤其是已经提交的写操作。
        if (state != null || widgetId == AppWidgetManager.INVALID_APPWIDGET_ID ||
            revision != TodoWidgetData.spaceRevision(this)) {
            finish()
            return
        }
        when (intent.action) {
            SCOPE -> pickScope()
            ADD -> edit(null)
            ROW -> handleRow()
            else -> finish()
        }
    }

    private fun handleRow() {
        val id = intent.getStringExtra(TASK_ID)
        if (id.isNullOrBlank() || intent.getIntExtra(ROW_REVISION, -1) != revision) {
            finish()
            return
        }
        when (val action = intent.getStringExtra(ROW_ACTION)) {
            COMPLETE, RESTORE -> submit {
                TodoWidgetData.setDone(applicationContext, revision, id, action == COMPLETE)
            }
            EDIT -> io.execute {
                val task = TodoWidgetData.find(applicationContext, id)
                runOnUiThread {
                    if (isFinishing || isDestroyed) return@runOnUiThread
                    when {
                        task == null || revision != TodoWidgetData.spaceRevision(this) -> {
                            toast(R.string.widget_stale)
                            finish()
                        }
                        task.done -> openDetails(id)
                        else -> edit(task)
                    }
                }
            }
            else -> finish()
        }
    }

    private fun builder(): AlertDialog.Builder = WidgetPopup.builder(this)

    private fun show(builder: AlertDialog.Builder): AlertDialog {
        val current = builder.create()
        dialog = current
        current.setOnDismissListener { finish() }
        current.show()
        // 弹窗底色 / 文字 / 强调色来自外观设置（默认跟随卡片配色）。
        WidgetPopup.style(current)
        return current
    }

    private fun pickScope() {
        val scopes = Scope.values()
        val labels = scopes.map { getString(when (it) {
            Scope.TODAY -> R.string.widget_today_inclusive
            Scope.WEEK -> R.string.widget_week_inclusive
            Scope.DONE -> R.string.widget_completed_today
            else -> it.label
        }) }.toTypedArray()
        show(builder().setTitle(R.string.widget_pick_scope)
            .setSingleChoiceItems(labels, scope.ordinal) { picker, index ->
                TodoWidgetData.setScope(this, widgetId, scopes[index])
                io.execute {
                    val context = applicationContext
                    TodoWidgetRenderer.update(context, AppWidgetManager.getInstance(context), widgetId, force = true)
                }
                picker.dismiss()
            }
            .setNegativeButton(R.string.widget_cancel, null))
    }

    private fun edit(task: WidgetTask?) {
        val builder = builder()
        val view = LayoutInflater.from(builder.context).inflate(R.layout.widget_task_editor, null)
        val title = view.findViewById<EditText>(R.id.editor_title)
        val notes = view.findViewById<EditText>(R.id.editor_notes)
        notes.setText(task?.notes.orEmpty())
        val draft = WidgetNoteDraft(this, revision, task?.markdown.orEmpty())
        note = draft
        noteButton = view.findViewById<TextView>(R.id.editor_note_button).apply {
            setOnClickListener {
                if (saving) return@setOnClickListener
                WidgetNoteDraft.active[draft.id] = draft
                startActivityForResult(Intent(this@WidgetActionActivity, WidgetNoteActivity::class.java)
                    .putExtra("draft", draft.id), NOTE_REQUEST)
            }
        }
        displayNote()
        val dates = view.findViewById<RadioGroup>(R.id.editor_dates)
        val priorities = view.findViewById<RadioGroup>(R.id.editor_priorities)
        val dateLabel = view.findViewById<TextView>(R.id.editor_date_label)
        val custom = view.findViewById<RadioButton>(R.id.editor_pick)
        val today = TodoWidgetData.startOfDay() / 1000
        val tomorrow = TodoWidgetData.startOfDay(1) / 1000
        var due = if (task == null) scope.initialDate() else task.dueAt
        title.setText(task?.title.orEmpty())
        title.setSelection(title.length())
        val priorityIds = intArrayOf(R.id.editor_low, R.id.editor_mid, R.id.editor_high)
        val priority = task?.priority ?: if (scope == Scope.HIGH) 2 else 1
        priorities.check(priorityIds[priority.coerceIn(0, 2)])

        // 标签：单选一个已有标签、未分类，或新建一个标签（和 App 的规则一致）。
        val tagView = view.findViewById<TextView>(R.id.editor_tag)
        val oldTag = TodoWidgetData.normalizeTag(task?.tag)
        var selectedTag: String? = oldTag
        fun displayTag() {
            tagView.text = selectedTag ?: getString(R.string.widget_untagged)
        }
        displayTag()
        tagView.setOnClickListener {
            if (saving) return@setOnClickListener
            pickTag(selectedTag) { picked ->
                selectedTag = picked
                displayTag()
            }
        }

        // 圆点做成文字的一部分（ImageSpan），而不是 drawableStart：
        // WidgetChoice 是 gravity=center，drawableStart 会被钉在格子最左、文字却在
        // 剩余区域居中，两者之间裂开一大段空白。拼进文字后整段一起居中，圆点和
        // 「低 / 中 / 高」紧挨着。ImageSpan 画的是 drawable，tint 改文字颜色不影响它。
        val dotRes = intArrayOf(R.drawable.widget_dot_low, R.drawable.widget_dot_mid,
            R.drawable.widget_dot_high)
        for (i in priorityIds.indices) {
            val button = view.findViewById<RadioButton>(priorityIds[i])
            val label = button.text.toString()
            val dot = resources.getDrawable(dotRes[i], theme)
            val size = (8 * resources.displayMetrics.density).toInt()
            dot.setBounds(0, 0, size, size)
            // 圆点后面跟一个普通空格当间距，整段作为文字被 gravity=center 居中。
            val text = SpannableString("  $label")
            text.setSpan(ImageSpan(dot, ImageSpan.ALIGN_CENTER), 0, 1,
                Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            button.text = text
        }

        // 新建和编辑用同一张表单，只换顶部那句标题 / 说明。
        view.findViewById<TextView>(R.id.editor_heading).setText(
            if (task == null) R.string.widget_add_action else R.string.widget_edit,
        )
        view.findViewById<TextView>(R.id.editor_hint).setText(
            if (task == null) R.string.widget_create_hint else R.string.widget_edit_hint,
        )

        fun displayDate() {
            val selected = due
            dates.check(when (selected) {
                null -> R.id.editor_inbox
                today -> R.id.editor_today
                tomorrow -> R.id.editor_tomorrow
                else -> R.id.editor_pick
            })
            dateLabel.text = if (selected == null) getString(R.string.widget_undated) else {
                val day = Calendar.getInstance().apply { timeInMillis = selected * 1000 }
                getString(R.string.widget_due_label, day.get(Calendar.YEAR), day.get(Calendar.MONTH) + 1,
                    day.get(Calendar.DAY_OF_MONTH), WEEKDAYS[day.get(Calendar.DAY_OF_WEEK) - 1])
            }
        }
        displayDate()
        dates.setOnCheckedChangeListener { _, checked ->
            due = when (checked) {
                R.id.editor_today -> today
                R.id.editor_tomorrow -> tomorrow
                R.id.editor_inbox -> null
                else -> return@setOnCheckedChangeListener
            }
            displayDate()
        }
        custom.setOnClickListener {
            val day = Calendar.getInstance().apply { timeInMillis = (due ?: today) * 1000 }
            DatePickerDialog(builder.context, { _, year, month, date ->
                day.clear()
                day.set(year, month, date)
                due = day.timeInMillis / 1000
            }, day.get(Calendar.YEAR), day.get(Calendar.MONTH), day.get(Calendar.DAY_OF_MONTH))
                .apply { setOnDismissListener { displayDate() } }.show()
        }
        // 底部按钮做在表单里（打开详情 / 取消 / 保存），不用系统按钮区：
        // 系统那排按钮字号和正文一样大，和上面的表单对不齐。
        builder.setView(view)
        val current = show(builder)
        WidgetPopup.flush(current, view)
        fun save(details: Boolean) {
            val text = title.text.toString().trim()
            if (text.isEmpty()) {
                title.error = getString(R.string.widget_title_required)
                title.requestFocus()
                return
            }
            val remark = notes.text.toString()
            val body = draft.text
            val level = priorityIds.indexOf(priorities.checkedRadioButtonId)
            val chosen = due
            if (task != null && text == task.title && chosen == task.dueAt &&
                level == task.priority && remark == task.notes && body == task.markdown.orEmpty() &&
                selectedTag == oldTag) {
                if (details) openDetails(task.id) else finish()
                return
            }
            submit(if (details) task?.id else null, chosen, task == null) {
                TodoWidgetData.save(applicationContext, revision, task, text, chosen, level, remark, draft, selectedTag)
            }
        }
        current.findViewById<View>(R.id.editor_save).setOnClickListener { save(false) }
        current.findViewById<View>(R.id.editor_cancel).setOnClickListener { finish() }
        val details = current.findViewById<View>(R.id.editor_details)
        if (task != null) details.setOnClickListener { save(true) } else details.visibility = View.GONE
        if (task == null) {
            title.requestFocus()
            current.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        }
    }

    private fun pickTag(current: String?, onPicked: (String?) -> Unit) {
        val existing = TodoWidgetData.allTags(applicationContext)
        val labels = mutableListOf(getString(R.string.widget_untagged))
        labels.addAll(existing)
        labels.add(getString(R.string.widget_tag_new))
        val index = if (current == null) -1 else
            existing.indexOfFirst { it.equals(current, ignoreCase = true) }
        val checked = if (index >= 0) index + 1 else 0
        val dialog = builder()
            .setTitle(R.string.widget_tag_label)
            .setSingleChoiceItems(labels.toTypedArray(), checked) { d, which ->
                when {
                    which == 0 -> {
                        onPicked(null)
                        d.dismiss()
                    }
                    which <= existing.size -> {
                        onPicked(existing[which - 1])
                        d.dismiss()
                    }
                    else -> {
                        d.dismiss()
                        newTagDialog(existing, onPicked)
                    }
                }
            }
            .setNegativeButton(R.string.widget_cancel, null)
            .create()
        dialog.show()
        WidgetPopup.style(dialog)
    }

    private fun newTagDialog(existing: List<String>, onPicked: (String?) -> Unit) {
        val view = LayoutInflater.from(this).inflate(R.layout.widget_new_tag_dialog, null)
        val input = view.findViewById<EditText>(R.id.new_tag_input)
        // 这是叠在编辑表单之上的子弹窗：关掉它要回到表单，不能走 show() 的
        // dismiss → finish，所以自己 create / show / style。
        val current = builder().setView(view).create()
        current.show()
        WidgetPopup.style(current)
        // 去掉系统给自定义 content 包的三层留白，左右间距由布局自己给。
        WidgetPopup.flush(current, view)

        fun confirm() {
            val normalized = TodoWidgetData.normalizeTag(input.text?.toString())
            if (normalized == null) {
                input.error = getString(R.string.widget_tag_required)
                input.requestFocus()
                return
            }
            onPicked(TodoWidgetData.resolveTag(normalized, existing) ?: normalized)
            current.dismiss()
        }

        current.findViewById<View>(R.id.new_tag_confirm).setOnClickListener { confirm() }
        current.findViewById<View>(R.id.new_tag_cancel).setOnClickListener { current.dismiss() }
        input.requestFocus()
        current.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        input.setOnEditorActionListener { _, _, _ ->
            confirm()
            true
        }
    }

    private fun submit(
        detailsId: String? = null, due: Long? = null, creating: Boolean = false, write: () -> Boolean,
    ) {
        if (saving) return
        saving = true
        val context = applicationContext
        io.execute {
            val saved = write()
            runOnUiThread {
                if (isFinishing || isDestroyed) return@runOnUiThread
                if (!saved) {
                    saving = false
                    toast(if (dialog == null) R.string.widget_stale else R.string.widget_save_failed)
                    if (dialog == null) finish()
                } else {
                    if (creating) toast(if (due == null) R.string.widget_saved_inbox else R.string.widget_saved)
                    if (detailsId == null) finish() else openDetails(detailsId)
                }
            }
            TodoWidgetProvider.refreshAll(context)
        }
    }

    private fun openDetails(id: String) {
        if (revision == TodoWidgetData.spaceRevision(this)) startActivity(TodoWidgetRenderer.appIntent(this, id))
        finish()
    }

    private fun toast(message: Int) = Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT).show()

    override fun onDestroy() {
        note?.let { draft -> io.execute { draft.dispose() } }
        dialog?.setOnDismissListener(null)
        dialog?.dismiss()
        super.onDestroy()
    }

    companion object {
        private val io = Executors.newSingleThreadExecutor()
        private const val NOTE_REQUEST = 100

        /** 和卡片标题行的 dateLabel 同一套写法（周日在前，和 Calendar 的下标对齐）。 */
        private val WEEKDAYS = arrayOf("周日", "周一", "周二", "周三", "周四", "周五", "周六")
        const val SCOPE = "scope"
        const val ADD = "add"
        const val ROW = "row"
        const val REVISION = "revision"
        const val ROW_REVISION = "row_revision"
        const val TASK_ID = "task_id"
        const val ROW_ACTION = "row_action"
        const val EDIT = "edit"
        const val COMPLETE = "complete"
        const val RESTORE = "restore"
    }
}
