package cn.lighttodo.todo

import android.app.Activity
import android.app.AlertDialog
import android.app.DatePickerDialog
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.content.res.Configuration
import android.os.Bundle
import android.view.LayoutInflater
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

    private fun builder(): AlertDialog.Builder {
        val dark = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        return AlertDialog.Builder(this, if (dark) R.style.WidgetDialogDark else R.style.WidgetDialogLight)
    }

    private fun show(builder: AlertDialog.Builder): AlertDialog {
        val current = builder.create()
        dialog = current
        current.setOnDismissListener { finish() }
        current.show()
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
                    day.get(Calendar.DAY_OF_MONTH))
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
        builder.setTitle(if (task == null) R.string.widget_add_action else R.string.widget_edit)
            .setView(view)
            .setNegativeButton(R.string.widget_cancel, null)
            .setPositiveButton(R.string.widget_save, null)
        if (task != null) builder.setNeutralButton(R.string.widget_details, null)
        val current = show(builder)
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
                level == task.priority && remark == task.notes && body == task.markdown.orEmpty()) {
                if (details) openDetails(task.id) else finish()
                return
            }
            submit(if (details) task?.id else null, chosen, task == null) {
                TodoWidgetData.save(applicationContext, revision, task, text, chosen, level, remark, draft)
            }
        }
        current.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener { save(false) }
        if (task != null) current.getButton(AlertDialog.BUTTON_NEUTRAL).setOnClickListener { save(true) }
        if (task == null) {
            title.requestFocus()
            current.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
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
