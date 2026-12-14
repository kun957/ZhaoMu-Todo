package cn.lighttodo.todo

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import android.widget.Toast

/**
 * 桌面小组件「今日待办」。
 *
 * 每张卡片独立选范围，快捷操作由 WidgetActionActivity 处理。
 * 数据读取在 [TodoWidgetData] 里（直接读本地 SQLite），所以 App 没启动时
 * 也能显示，不依赖 Flutter 进程；列表行由 [TodoWidgetService] 提供，
 * 所以超出一屏的待办可以用手指滑出来（RemoteViews 不支持 ScrollView，
 * 想滚动只能用集合视图）。
 *
 * 标题行里那颗「时间 / 紧急 / 自定义」小胶囊是排序按钮：点一下换下一种，
 * 卡片上的列表当场按新顺序重排。排序方式全局只有一份，和 App 列表共用 ——
 * 切换后同时记一条回执，App 回到前台时在自己的列表上也切过去。
 *
 * 刷新时机：
 * * App 内数据一改（Dart 侧监听 drift 的 tableUpdates，通过 MethodChannel 调 [refreshAll]）；
 * * 用户添加 / 改变小组件尺寸（系统回调，强制重建一次外壳）；
 * * 系统每 30 分钟的定时刷新（兜底，主要防「过了零点还显示昨天」）；
 * * 在桌面上勾掉一条、或者切换了排序方式之后（立刻重画）。
 */
class TodoWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        // 这里必须重建：系统刚添加小组件、或者手机重启/桌面重启之后，
        // 桌面上显示的是 initialLayout（列表还没跟数据源绑定），只发数据变更通知
        // 是画不出来的。
        for (appWidgetId in appWidgetIds) {
            TodoWidgetRenderer.update(context, appWidgetManager, appWidgetId, force = true)
        }
    }

    /** 用户拖动改变小组件大小时重建一次，让标题行和列表按新的宽度 / 高度重排。 */
    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        TodoWidgetRenderer.update(context, appWidgetManager, appWidgetId, force = true)
    }

    /** 小组件被移除：顺手清掉记下来的文案指纹，免得以后再添加时误判成「没变化」。 */
    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        for (appWidgetId in appWidgetIds) {
            TodoWidgetData.forgetWidget(context, appWidgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        // ACTION_APPWIDGET_UPDATE 已经由父类转给 onUpdate，这里只处理自定义刷新。
        if (intent.action == ACTION_REFRESH) {
            refreshAll(context)
        }
    }

    companion object {
        /** 由 App 内部（或需要手动刷新时）发给自己的刷新指令。 */
        const val ACTION_REFRESH = "cn.lighttodo.todo.widget.REFRESH"

        /**
         * 立即刷新所有已添加的小组件。
         *
         * 用增量刷新（[TodoWidgetRenderer.update] 的 force = false）：只有日期或
         * 「共 N 条」变了才重建外壳，否则只让列表重读数据 —— 用户滑到中间看
         * 待办时，App 里随便改点别的东西不该把列表弹回顶部。
         */
        fun refreshAll(context: Context) {
            TodoWidgetRenderer.updateAll(context)
        }
    }
}

/** 排序不需要界面，直接在桌面切换。 */
class TodoWidgetActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_SORT) return
        val mode = TodoWidgetData.cycleSortMode(context)
        TodoWidgetProvider.refreshAll(context)
        val label = context.getString(TodoWidgetRenderer.sortLabelRes(mode))
        Toast.makeText(context, context.getString(R.string.widget_sort_changed, label), Toast.LENGTH_SHORT).show()
    }

    companion object {
        const val ACTION_SORT = "cn.lighttodo.todo.widget.SORT"
    }
}

/** 把数据画成 RemoteViews。 */
object TodoWidgetRenderer {

    /**
     * 列表最多放多少条。
     *
     * 列表能滑了以后不再需要「这个高度能放几行」的估算，但也不能把整年的
     * 逾期待办都塞进去：50 条已经够滑很久，再多也没人会在桌面上翻。
     */
    const val MAX_ITEMS = 50

    /** requestCode 用，避免和「打开 App」的 0 撞。 */
    private const val REQUEST_OPEN_APP = 4100
    private const val REQUEST_SORT = 4300

    fun updateAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        val component = ComponentName(context, TodoWidgetProvider::class.java)
        val ids = manager.getAppWidgetIds(component)
        if (ids.isEmpty()) return
        for (appWidgetId in ids) {
            update(context, manager, appWidgetId, force = false)
        }
    }

    /**
     * 刷新一个小组件。
     *
     * [force] 为 true 时无条件重建外壳（标题、日期、空状态、列表绑定）。
     * 为 false 时旧系统只在文案变了才重建，其余情况只通知列表重读数据 ——
     * 这样普通的「改了一条任务」不会把用户滑到的位置重置回顶部。
     *
     * 排序方式也算在「文案」里：用户在桌面上切了排序，外壳（胶囊上的字）
     * 和列表顺序都得跟着换，所以它一变就必须重建。
     */
    fun update(
        context: Context,
        manager: AppWidgetManager,
        appWidgetId: Int,
        force: Boolean,
    ) {
        val mode = TodoWidgetData.sortMode(context)
        val scope = TodoWidgetData.scope(context, appWidgetId)
        val total = TodoWidgetData.count(context, scope)
        val messageText = context.getString(if (total == null) R.string.widget_read_failed else scope.empty)
        val width = manager.getAppWidgetOptions(appWidgetId).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
        val date = TodoWidgetData.dateLabel()
        val count = if (total == null) "" else context.getString(R.string.widget_count, total)
        val dateText = when {
            total == null -> date
            total > MAX_ITEMS -> context.getString(R.string.widget_limit, MAX_ITEMS, total)
            width >= 310 -> "$count · $date"
            else -> count
        }
        val revision = TodoWidgetData.spaceRevision(context)
        val signature = "$date|$dateText|$messageText|$mode|$scope|$revision"

        // Android 12+ 把行和表头一次提交。新版系统会异步转换旧适配器，
        // 紧跟 notify 时旧表头可能反过来覆盖新表头和计数。
        val inlineRows = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        if (inlineRows || force || TodoWidgetData.signature(context, appWidgetId) != signature) {
            val views = RemoteViews(context.packageName, R.layout.widget_todo)
            val title = context.getString(scope.label)
            views.setTextViewText(R.id.widget_title, context.getString(R.string.widget_scope_button, title))
            views.setContentDescription(R.id.widget_title, context.getString(R.string.widget_switch, title))
            views.setOnClickPendingIntent(R.id.widget_title, actionIntent(context, appWidgetId, WidgetActionActivity.SCOPE))
            val add = actionIntent(context, appWidgetId, WidgetActionActivity.ADD)
            views.setOnClickPendingIntent(R.id.widget_add, add)
            views.setTextViewText(R.id.widget_date, dateText)
            views.setTextViewText(R.id.widget_message, messageText)
            views.setViewVisibility(R.id.widget_sort, if (scope == TodoWidgetData.Scope.DONE) View.GONE else View.VISIBLE)
            views.setTextViewText(R.id.widget_sort, context.getString(sortLabelRes(mode)))
            views.setOnClickPendingIntent(R.id.widget_sort, sortPendingIntent(context, appWidgetId))

            val openApp = openAppPendingIntent(context)
            views.setOnClickPendingIntent(R.id.widget_date, openApp)
            views.setOnClickPendingIntent(R.id.widget_message, if (total == null) openApp else add)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val factory = TodoWidgetFactory(context, appWidgetId)
                factory.onDataSetChanged()
                val rows = RemoteViews.RemoteCollectionItems.Builder().setViewTypeCount(1)
                for (position in 0 until factory.getCount()) {
                    rows.addItem(factory.getItemId(position), factory.getViewAt(position))
                }
                views.setRemoteAdapter(R.id.widget_list, rows.build())
            } else {
                views.setRemoteAdapter(R.id.widget_list, listIntent(context, appWidgetId))
            }
            views.setPendingIntentTemplate(
                R.id.widget_list,
                actionIntent(context, appWidgetId, WidgetActionActivity.ROW),
            )
            // 列表没内容时自动显示提示文字（读不到数据也走这里，文案不同）。
            views.setEmptyView(R.id.widget_list, R.id.widget_message)

            manager.updateAppWidget(appWidgetId, views)
            TodoWidgetData.rememberSignature(context, appWidgetId, signature)
        }

        if (!inlineRows) manager.notifyAppWidgetViewDataChanged(appWidgetId, R.id.widget_list)
    }

    /**
     * 列表数据源的 Intent。
     *
     * 每个小组件必须拿一个「不一样」的 Intent（这里用带 id 的 data），
     * 否则同一个桌面里放两张卡片时，系统会把它们当成同一份数据而串行显示。
     */
    private fun listIntent(context: Context, appWidgetId: Int): Intent =
        Intent(context, TodoWidgetService::class.java).apply {
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
            data = Uri.parse(toUri(Intent.URI_INTENT_SCHEME))
        }

    /** 列表必须允许桌面填入行信息。其他按钮只接收创建时确定的参数。 */
    private fun actionIntent(context: Context, id: Int, kind: String): PendingIntent {
        val revision = TodoWidgetData.spaceRevision(context)
        val intent = Intent(context, WidgetActionActivity::class.java).apply {
            action = kind
            data = Uri.parse("lighttodo://widget/$kind/$id/$revision")
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
            putExtra(WidgetActionActivity.REVISION, revision)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION
        }
        val mutability = when {
            kind != WidgetActionActivity.ROW -> PendingIntent.FLAG_IMMUTABLE
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> PendingIntent.FLAG_MUTABLE
            else -> 0
        }
        return PendingIntent.getActivity(context, id, intent, PendingIntent.FLAG_UPDATE_CURRENT or mutability)
    }

    private fun sortPendingIntent(context: Context, appWidgetId: Int): PendingIntent {
        val intent = Intent(context, TodoWidgetActionReceiver::class.java).apply {
            action = TodoWidgetActionReceiver.ACTION_SORT
            // data 带上 id：一张桌面放两张卡片时，两个 PendingIntent 必须能区分开。
            data = Uri.parse("lighttodo://widget/sort/$appWidgetId")
        }
        return PendingIntent.getBroadcast(
            context,
            REQUEST_SORT + appWidgetId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun sortLabelRes(mode: TodoWidgetData.SortMode): Int = when (mode) {
        TodoWidgetData.SortMode.DUE_DATE -> R.string.widget_sort_time
        TodoWidgetData.SortMode.PRIORITY -> R.string.widget_sort_priority
        TodoWidgetData.SortMode.CUSTOM -> R.string.widget_sort_custom
    }

    fun appIntent(context: Context, taskId: String? = null): Intent =
        Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (taskId != null) putExtra(MainActivity.EXTRA_WIDGET_TASK_ID, taskId)
        }

    private fun openAppPendingIntent(context: Context): PendingIntent =
        PendingIntent.getActivity(
            context,
            REQUEST_OPEN_APP,
            appIntent(context, null),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    /** 未完成圆圈按优先级上色。 */
    fun ringFor(priority: Int): Int = when (priority) {
        2 -> R.drawable.widget_ring_high
        1 -> R.drawable.widget_ring_mid
        else -> R.drawable.widget_ring_low
    }
}
