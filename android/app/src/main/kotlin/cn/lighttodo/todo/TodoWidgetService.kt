package cn.lighttodo.todo

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import java.util.Calendar
import cn.lighttodo.todo.TodoWidgetData.Scope

/**
 * 桌面小组件里那张「可滑动的待办列表」的数据源。
 *
 * 为什么不直接用 LinearLayout 把行加进去：RemoteViews 不支持 ScrollView，
 * 想让超出一屏的待办能被手指滑出来，只能用集合视图（ListView），而集合视图的
 * 行必须由 RemoteViewsService 提供。好处是行数交给系统按卡片的真实高度裁，
 * 不再像以前那样在代码里估「110dp 能放几行」——估少了卡片底部空一块，
 * 估多了最后一行被裁掉半截。
 *
 * 数据仍然直接读本地 SQLite（见 [TodoWidgetData]），App 没启动时也能画。
 */
class TodoWidgetService : RemoteViewsService() {

    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        TodoWidgetFactory(applicationContext, intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID,
        ))
}

/**
 * 每次系统要数据时重读一遍库，再按条生成行布局。
 *
 * 实例由系统（桌面）创建和销毁，生命周期不可控，所以每次
 * [onDataSetChanged] 都重新读库，不依赖构造时的那份快照。
 */
class TodoWidgetFactory(private val context: Context, private val widgetId: Int) : RemoteViewsService.RemoteViewsFactory {

    private var items: List<TodoWidgetData.WidgetItem> = emptyList()

    private var today = 0L
    private var tomorrow = 0L
    private var revision = 0
    private var scope = Scope.TODAY

    /** 行数据重读时才解析一次外观，别在 [getViewAt] 里对每一行都读偏好 + 解析 JSON。 */
    private var appearance = WidgetAppearance.DEFAULT
    private var look: WidgetLook = WidgetLook.of(context, WidgetAppearance.DEFAULT)

    override fun onCreate() = reload()
    override fun onDataSetChanged() = reload()
    override fun onDestroy() { items = emptyList() }

    private fun reload() {
        today = TodoWidgetData.startOfDay() / 1000
        tomorrow = TodoWidgetData.startOfDay(1) / 1000
        revision = TodoWidgetData.spaceRevision(context)
        scope = TodoWidgetData.scope(context, widgetId)
        appearance = WidgetAppearance.of(context)
        look = WidgetLook.of(context, appearance)
        items = TodoWidgetData.loadItems(context, scope)
    }

    override fun getCount(): Int = items.size

    override fun getViewAt(position: Int): RemoteViews {
        val item = items.getOrNull(position)
        if (item is TodoWidgetData.WidgetItem.Section) {
            val header = RemoteViews(context.packageName, R.layout.widget_todo_group)
            val untagged = item.tag == null
            header.setTextViewText(R.id.group_title, item.tag ?: context.getString(R.string.widget_untagged))
            header.setTextColor(R.id.group_title, if (untagged) look.muted else look.accent)
            header.setTextViewTextSize(R.id.group_title, TypedValue.COMPLEX_UNIT_SP, 11.5f * appearance.fontScale)
            return header
        }
        val row = RemoteViews(context.packageName, R.layout.widget_todo_row)
        val task = (item as? TodoWidgetData.WidgetItem.Entry)?.task ?: return row
        val due = task.dueAt
        val overdue = !task.done && due != null && due < today
        val tag = when {
            task.done -> ""
            overdue -> context.getString(R.string.widget_overdue_label)
            scope == Scope.TODAY || scope == Scope.TOMORROW || scope == Scope.INBOX -> ""
            due == null -> context.getString(R.string.widget_inbox)
            due < tomorrow -> context.getString(R.string.widget_today)
            due == tomorrow -> context.getString(R.string.widget_tomorrow)
            else -> Calendar.getInstance().apply { timeInMillis = due * 1000 }.let {
                "${it.get(Calendar.MONTH) + 1}/${it.get(Calendar.DAY_OF_MONTH)}"
            }
        }
        // 字号可调：文字、行高一起缩放，放大后不会把笔画裁掉。
        val scale = appearance.fontScale
        row.setTextViewText(R.id.row_title, task.title)
        row.setTextViewTextSize(R.id.row_title, TypedValue.COMPLEX_UNIT_SP, 13.5f * scale)
        row.setTextColor(R.id.row_title, when {
            task.done -> look.muted
            overdue -> look.overdue
            else -> look.text
        })
        // 行高固定成 dp，交给桌面进程按自己的 density 解析。
        // 不能像以前那样在 App 进程算好 px 再 setMinimumHeight：RemoteViews 是在
        // 桌面进程 inflate 的，部分 ROM（小米澎湃 OS）会把传过去的整数再当 dp
        // 换算一次，33dp 被放大，待办之间就空出一大截；vivo 正常，所以两边看着差很多。
        // 固定高度还有个好处：桌面不会再把 wrap_content 的行按卡片可用高度均分。
        row.setViewLayoutHeight(
            R.id.row_root,
            33f * scale,
            TypedValue.COMPLEX_UNIT_DIP,
        )
        row.setImageViewResource(R.id.row_check, if (task.done) R.drawable.widget_checked
            else TodoWidgetRenderer.ringFor(task.priority))
        row.setContentDescription(R.id.row_check, context.getString(
            if (task.done) R.string.widget_restore_action else R.string.widget_complete_action, task.title,
        ))
        row.setTextViewText(R.id.row_tag, tag)
        row.setTextViewTextSize(R.id.row_tag, TypedValue.COMPLEX_UNIT_SP, 11f * scale)
        row.setTextColor(R.id.row_tag, if (overdue) look.overdue else look.muted)
        row.setViewVisibility(
            R.id.row_tag,
            if (appearance.showTag && tag.isNotEmpty()) View.VISIBLE else View.GONE,
        )

        fun action(kind: String) = Intent().apply {
            putExtra(WidgetActionActivity.TASK_ID, task.id)
            putExtra(WidgetActionActivity.ROW_ACTION, kind)
            putExtra(WidgetActionActivity.ROW_REVISION, revision)
        }
        row.setOnClickFillInIntent(R.id.row_root, action(WidgetActionActivity.EDIT))
        row.setOnClickFillInIntent(R.id.row_check, action(
            if (task.done) WidgetActionActivity.RESTORE else WidgetActionActivity.COMPLETE,
        ))
        return row
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 2

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = false
}
