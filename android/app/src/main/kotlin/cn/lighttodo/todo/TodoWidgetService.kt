package cn.lighttodo.todo

import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService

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
        TodoWidgetFactory(applicationContext)
}

/**
 * 每次系统要数据时重读一遍库，再按条生成行布局。
 *
 * 实例由系统（桌面）创建和销毁，生命周期不可控，所以每次
 * [onDataSetChanged] 都重新读库，不依赖构造时的那份快照。
 */
class TodoWidgetFactory(private val context: Context) : RemoteViewsService.RemoteViewsFactory {

    private var tasks: List<TodoWidgetData.WidgetTask> = emptyList()

    /** 「逾期」的判断基准：今天 00:00。一次刷新算一次，跨零点由外层触发重读。 */
    private var todayStartSeconds = TodoWidgetData.startOfDay(0) / 1000

    override fun onCreate() = reload()

    override fun onDataSetChanged() = reload()

    override fun onDestroy() {
        tasks = emptyList()
    }

    private fun reload() {
        todayStartSeconds = TodoWidgetData.startOfDay(0) / 1000
        // 排序方式每次重读：用户在桌面上切了排序（或者 App 里改了）之后，
        // 系统会通知列表重读数据，这一次就得按新的顺序取。
        tasks = TodoWidgetData
            .loadToday(
                context,
                TodoWidgetRenderer.MAX_ITEMS,
                TodoWidgetData.sortMode(context),
            )
            ?.tasks
            .orEmpty()
    }

    override fun getCount(): Int = tasks.size

    override fun getViewAt(position: Int): RemoteViews {
        val task = tasks.getOrNull(position)
            // 越界不该发生，但宁可给一行空白也不能让系统拿到 null 直接崩掉整个列表。
            ?: return RemoteViews(context.packageName, R.layout.widget_todo_row)

        val row = RemoteViews(context.packageName, R.layout.widget_todo_row)
        row.setTextViewText(R.id.row_title, task.title)
        row.setImageViewResource(R.id.row_check, TodoWidgetRenderer.ringFor(task.priority))

        if (task.dueAt < todayStartSeconds) {
            // 逾期：标题染成警示色，右侧补「逾期」标签。
            row.setTextColor(R.id.row_title, context.getColor(R.color.widget_overdue))
            row.setViewVisibility(R.id.row_tag, View.VISIBLE)
        } else {
            row.setTextColor(R.id.row_title, context.getColor(R.color.widget_text))
            row.setViewVisibility(R.id.row_tag, View.GONE)
        }

        // 集合视图里不能给每行单独设 PendingIntent，只能给父列表一个模板、
        // 每行用 fillInIntent 说明自己要做什么（详见 TodoWidgetActionReceiver）。
        row.setOnClickFillInIntent(R.id.row_root, TodoWidgetRenderer.openRowIntent(task.id))
        row.setOnClickFillInIntent(R.id.row_check, TodoWidgetRenderer.completeRowIntent(task.id))
        return row
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = false
}
