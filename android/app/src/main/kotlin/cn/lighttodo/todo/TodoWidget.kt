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
import android.util.Log
import android.widget.RemoteViews
import android.widget.Toast

/**
 * 桌面小组件「今日待办」。
 *
 * 只做三件事：把今天和逾期的待办画成一张卡片、点圆圈勾选完成、点标题进 App。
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
            TodoWidgetData.forgetSignature(context, appWidgetId)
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

/**
 * 小组件上的点击动作。
 *
 * 集合视图（ListView）里没法给每一行单独挂 PendingIntent，只能给整个列表挂一个
 * 「模板」，每行再用 fillInIntent 说「我是完成 / 我是打开」。所以完成和打开都
 * 汇总到这里，靠 intent 的 action 区分。
 */
class TodoWidgetActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        // 优先看 fillInIntent 里带的动作，再退回到 intent 自身的 action：
        // 不同启动器合并 fillInIntent 的细节略有差别，两条路都留着才不会
        // 出现「点了圆圈却打开了 App」这种错位。
        val action = intent.getStringExtra(EXTRA_ACTION) ?: intent.action
        when (action) {
            ACTION_COMPLETE -> {
                val taskId = intent.getStringExtra(EXTRA_TASK_ID).orEmpty()
                if (taskId.isNotEmpty() && TodoWidgetData.complete(context, taskId)) {
                    // 勾完立刻重画：这一行会消失，剩下的往上补。
                    TodoWidgetProvider.refreshAll(context)
                }
            }
            // 点标题行里那颗排序胶囊：换下一种排序方式，卡片当场重排。
            // 弹一个 toast 说明现在是哪种 —— 胶囊上的字很小，光看列表顺序
            // 未必能立刻反应过来「刚才切到哪儿了」。
            ACTION_SORT -> {
                val mode = TodoWidgetData.cycleSortMode(context)
                TodoWidgetProvider.refreshAll(context)
                val label = context.getString(TodoWidgetRenderer.sortLabelRes(mode))
                Toast.makeText(
                    context,
                    context.getString(R.string.widget_sort_changed, label),
                    Toast.LENGTH_SHORT,
                ).show()
            }
            // 点某一行 = 打开 App 并跳到那条任务所在的日期；
            // 点列表空白处（模板本身）= 打开 App 首页。
            ACTION_OPEN, ACTION_CLICK -> {
                TodoWidgetRenderer.openApp(context, intent.getStringExtra(EXTRA_TASK_ID))
            }
        }
    }

    companion object {
        const val ACTION_COMPLETE = "cn.lighttodo.todo.widget.COMPLETE"
        const val ACTION_OPEN = "cn.lighttodo.todo.widget.OPEN"
        const val ACTION_CLICK = "cn.lighttodo.todo.widget.CLICK"
        const val ACTION_SORT = "cn.lighttodo.todo.widget.SORT"
        const val EXTRA_TASK_ID = "task_id"

        /** 行内动作：complete / open。见 [TodoWidgetRenderer.openRowIntent]。 */
        const val EXTRA_ACTION = "widget_action"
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
    private const val REQUEST_LIST_CLICK = 4200
    private const val REQUEST_SORT = 4300
    private const val TAG = "TodoWidget"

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
     * 为 false 时只在文案变了才重建，其余情况只通知列表重读数据 ——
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
        val snapshot = TodoWidgetData.loadToday(context, MAX_ITEMS, mode)
        val messageText = context.getString(
            if (snapshot == null) R.string.widget_read_failed else R.string.widget_empty,
        )
        val dateText = dateText(context, snapshot)
        // 文案指纹：这几样都不变就不用碰 RemoteViews（见上面的注释）。
        val signature = "$dateText\n$messageText\n${mode.key}"

        if (force || TodoWidgetData.signature(context, appWidgetId) != signature) {
            val views = RemoteViews(context.packageName, R.layout.widget_todo)
            views.setTextViewText(R.id.widget_date, dateText)
            views.setTextViewText(R.id.widget_message, messageText)
            // 排序胶囊：上面写当前用的是哪种，点一下换下一种。
            views.setTextViewText(R.id.widget_sort, context.getString(sortLabelRes(mode)))
            views.setOnClickPendingIntent(R.id.widget_sort, sortPendingIntent(context, appWidgetId))

            val openApp = openAppPendingIntent(context)
            // 点标题行、点空列表时的提示文字都直接进 App。
            views.setOnClickPendingIntent(R.id.widget_header, openApp)
            views.setOnClickPendingIntent(R.id.widget_message, openApp)

            views.setRemoteAdapter(R.id.widget_list, listIntent(context, appWidgetId))
            views.setPendingIntentTemplate(
                R.id.widget_list,
                listClickTemplate(context, appWidgetId),
            )
            // 列表没内容时自动显示提示文字（读不到数据也走这里，文案不同）。
            views.setEmptyView(R.id.widget_list, R.id.widget_message)

            manager.updateAppWidget(appWidgetId, views)
            TodoWidgetData.rememberSignature(context, appWidgetId, signature)
        }

        // 外壳之外，列表内容（标题、勾选状态、条数）也可能是新的，让它重读一次。
        manager.notifyAppWidgetViewDataChanged(appWidgetId, R.id.widget_list)
    }

    /**
     * 标题右侧的文案：「11月16日 周日」，有待办时补「· 共 N 条」。
     *
     * 卡片一屏只放得下两三行，光看行数容易被误会成「今天只有两条」；
     * 带上总数，用户就知道下面还有、可以滑。
     */
    private fun dateText(context: Context, snapshot: TodoWidgetData.Snapshot?): String {
        val date = TodoWidgetData.dateLabel()
        val total = snapshot?.total ?: 0
        return if (total > 0) {
            context.getString(R.string.widget_date_with_count, date, total)
        } else {
            date
        }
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

    /**
     * 列表的点击模板。
     *
     * Android 12 起必须是 mutable：系统要把每一行的 fillInIntent（完成 / 打开）
     * 合并进来。写成 immutable 的话点击会完全没反应，这是 12 上最容易踩的坑。
     */
    private fun listClickTemplate(context: Context, appWidgetId: Int): PendingIntent {
        val intent = Intent(context, TodoWidgetActionReceiver::class.java).apply {
            action = TodoWidgetActionReceiver.ACTION_CLICK
            data = Uri.parse("lighttodo://widget/click/$appWidgetId")
        }
        val mutability = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_MUTABLE
        } else {
            0
        }
        return PendingIntent.getBroadcast(
            context,
            REQUEST_LIST_CLICK + appWidgetId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or mutability,
        )
    }

    /**
     * 排序胶囊的点击动作：换下一种排序。
     *
     * 这颗胶囊在标题行里（标题行本身挂了「打开 App」），所以它必须有自己的
     * PendingIntent —— 子 View 有自己的点击意图时，点它不会冒出父容器的动作。
     * 不需要 fillInIntent：它只在列表外面，不是集合视图里的一行。
     */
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

    /**
     * 排序胶囊上的字：时间 / 紧急 / 自定义。
     *
     * 刻意用短名字（「紧急」而不是「紧急程度」）：标题行一共就 22dp 高，
     * 右边还要留位置给「11月16日 周日 · 共 5 条」。
     */
    fun sortLabelRes(mode: TodoWidgetData.SortMode): Int = when (mode) {
        TodoWidgetData.SortMode.DUE_DATE -> R.string.widget_sort_time
        TodoWidgetData.SortMode.PRIORITY -> R.string.widget_sort_priority
        TodoWidgetData.SortMode.CUSTOM -> R.string.widget_sort_custom
    }

    /** 点一行标题（或行空白处）：打开 App 并跳到这条任务所在的日期。 */
    fun openRowIntent(taskId: String): Intent = Intent().apply {
        action = TodoWidgetActionReceiver.ACTION_OPEN
        putExtra(TodoWidgetActionReceiver.EXTRA_ACTION, TodoWidgetActionReceiver.ACTION_OPEN)
        putExtra(TodoWidgetActionReceiver.EXTRA_TASK_ID, taskId)
    }

    /** 点一行左侧的圆圈：直接标记完成。 */
    fun completeRowIntent(taskId: String): Intent = Intent().apply {
        action = TodoWidgetActionReceiver.ACTION_COMPLETE
        putExtra(TodoWidgetActionReceiver.EXTRA_ACTION, TodoWidgetActionReceiver.ACTION_COMPLETE)
        putExtra(TodoWidgetActionReceiver.EXTRA_TASK_ID, taskId)
    }

    /** 打开 App；[taskId] 非空时由 MainActivity 跳到那条任务所在的日期。 */
    fun openApp(context: Context, taskId: String?) {
        runCatching { context.startActivity(appIntent(context, taskId)) }
            .onFailure { Log.d(TAG, "从小组件打开应用失败：${it.message}") }
    }

    /**
     * `FLAG_ACTIVITY_NEW_TASK` 让桌面点击回到已有的任务栈（activity 是
     * singleTop + taskAffinity=""，所以会走 onNewIntent，不会叠出第二个实例）。
     * 从广播接收器启动 Activity 时这个 flag 也是必需的。
     */
    private fun appIntent(context: Context, taskId: String?): Intent =
        Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (!taskId.isNullOrEmpty()) {
                putExtra(MainActivity.EXTRA_WIDGET_TASK_ID, taskId)
            }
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
