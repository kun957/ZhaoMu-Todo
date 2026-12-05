package cn.lighttodo.todo

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews

/**
 * 桌面小组件「今日待办」。
 *
 * 只做三件事：把今天和逾期的待办画成一张卡片、点圆圈勾选完成、点标题进 App。
 * 数据读取在 [TodoWidgetData] 里（直接读本地 SQLite），所以 App 没启动时
 * 也能显示，不依赖 Flutter 进程。
 *
 * 刷新时机：
 * * App 内数据一改（Dart 侧监听 drift 的 tableUpdates，通过 MethodChannel 调 [refreshAll]）；
 * * 用户添加 / 改变小组件尺寸（系统回调）；
 * * 系统每 30 分钟的定时刷新（兜底，主要防「过了零点还显示昨天」）；
 * * 在桌面上勾掉一条之后（立刻重画）。
 */
class TodoWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            TodoWidgetRenderer.update(context, appWidgetManager, appWidgetId)
        }
    }

    /** 用户拖动改变小组件大小时按新高度重算能放几行。 */
    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        TodoWidgetRenderer.update(context, appWidgetManager, appWidgetId)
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

        /** 立即刷新所有已添加的小组件。 */
        fun refreshAll(context: Context) {
            TodoWidgetRenderer.updateAll(context)
        }
    }
}

/** 小组件上的点击动作（目前只有「勾选完成」）。 */
class TodoWidgetActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_COMPLETE) return
        val taskId = intent.getStringExtra(EXTRA_TASK_ID) ?: return
        if (TodoWidgetData.complete(context, taskId)) {
            // 勾完立刻重画：这一行会消失，剩下的往上补。
            TodoWidgetProvider.refreshAll(context)
        }
    }

    companion object {
        const val ACTION_COMPLETE = "cn.lighttodo.todo.widget.COMPLETE"
        const val EXTRA_TASK_ID = "task_id"
    }
}

/** 把数据画成 RemoteViews。 */
object TodoWidgetRenderer {

    /**
     * 估算能放几行时，一行按多少 dp 算。
     *
     * 行布局实际是 30dp；这里故意多算 2dp，给启动器自己加的内边距留余量，
     * 宁可少显示一行，也不要最后一行被裁掉半截。
     */
    private const val ROW_HEIGHT_DP = 32f

    /** 标题行 + 内外边距 + 列表上间距的固定占用（dp），同样跟布局对齐。 */
    private const val CHROME_HEIGHT_DP = 38f

    /** 拿不到小组件尺寸时的兜底高度：4x2 的标准值。 */
    private const val DEFAULT_HEIGHT_DP = 110

    /** 最多显示几行，防止用户在平板上拉得很大时一屏塞满。 */
    private const val MAX_ROWS = 8

    /** requestCode 用，避免和「打开 App」的 0 撞。 */
    private const val REQUEST_OPEN_APP = 4100

    fun updateAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        val component = ComponentName(context, TodoWidgetProvider::class.java)
        val ids = manager.getAppWidgetIds(component)
        if (ids.isEmpty()) return
        for (appWidgetId in ids) {
            update(context, manager, appWidgetId)
        }
    }

    fun update(
        context: Context,
        manager: AppWidgetManager,
        appWidgetId: Int,
    ) {
        val views = RemoteViews(context.packageName, R.layout.widget_todo)
        views.setTextViewText(R.id.widget_date, TodoWidgetData.dateLabel())

        val openApp = openAppIntent(context, null)
        // 点卡片空白处、点标题行都直接进 App；列表为空时也一样。
        views.setOnClickPendingIntent(R.id.widget_root, openApp)
        views.setOnClickPendingIntent(R.id.widget_header, openApp)

        val rows = rowsFor(context, manager, appWidgetId)
        val snapshot = TodoWidgetData.loadToday(context, rows)

        if (snapshot == null) {
            // 读不到（库被锁 / 文件损坏）：不显示成「没有待办」，避免用户误解数据丢了。
            showMessage(views, context.getString(R.string.widget_read_failed), openApp)
            manager.updateAppWidget(appWidgetId, views)
            return
        }

        if (snapshot.total == 0) {
            showMessage(views, context.getString(R.string.widget_empty), openApp)
            manager.updateAppWidget(appWidgetId, views)
            return
        }

        // 放不下时留一行给「还有 N 条」，但空间本来就只有一两行时不留，
        // 否则会出现「标题 + 只有一行提示」，一条待办都看不到。
        val showMore = snapshot.total > rows && rows >= 3
        val visible = if (showMore) rows - 1 else rows
        val shown = snapshot.tasks.take(visible)
        val todayStartSeconds = TodoWidgetData.startOfDay(0) / 1000

        // 先把容器清空再逐行加：个别启动器会复用上一版的子 View，
        // 不清空的话新旧行会叠在一起（实测 Pixel 桌面就出现过「该 3 行却显示 6 行」
        // ——多了的是上一次刷新留下的）。
        views.removeAllViews(R.id.widget_list)

        for (task in shown) {
            views.addView(
                R.id.widget_list,
                taskRow(context, task, todayStartSeconds),
            )
        }

        val remaining = snapshot.total - shown.size
        if (remaining > 0 && showMore) {
            val more = RemoteViews(context.packageName, R.layout.widget_todo_more)
            more.setTextViewText(
                R.id.more_text,
                context.getString(R.string.widget_more, remaining),
            )
            views.addView(R.id.widget_list, more)
        }

        manager.updateAppWidget(appWidgetId, views)
    }

    /**
     * 按小组件当前高度算能放几行。
     *
     * 系统给的是「当前高度」的一对上下界（MIN_HEIGHT / MAX_HEIGHT），实际高度
     * 落在两者之间。这几种取值方式真机上都试过，只有折中最稳：
     * * 只用 MIN_HEIGHT：竖屏下少算将近一半，卡片底部空一大块；
     * * 只用 MAX_HEIGHT：多算，最后一行只露出半截；
     * * 取两者中值：4x2 的卡片刚好放 3 行，拉高之后也多算得准。
     *
     * 横屏时两个值都按竖屏给，直接取小的那个；系统还没给值时按 4x2 的默认值算。
     */
    private fun rowsFor(
        context: Context,
        manager: AppWidgetManager,
        appWidgetId: Int,
    ): Int {
        val options = manager.getAppWidgetOptions(appWidgetId)
        val portrait = context.resources.configuration.orientation ==
            Configuration.ORIENTATION_PORTRAIT
        val low = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0)
        val high = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)
        val heightDp = when {
            portrait && low > 0 && high > low -> (low + high) / 2
            low > 0 -> low
            high > 0 -> high
            else -> DEFAULT_HEIGHT_DP
        }
        val rows = ((heightDp - CHROME_HEIGHT_DP) / ROW_HEIGHT_DP).toInt()
        return rows.coerceIn(1, MAX_ROWS)
    }

    private fun taskRow(
        context: Context,
        task: TodoWidgetData.WidgetTask,
        todayStartSeconds: Long,
    ): RemoteViews {
        val row = RemoteViews(context.packageName, R.layout.widget_todo_row)
        row.setTextViewText(R.id.row_title, task.title)
        row.setImageViewResource(R.id.row_check, ringFor(task.priority))

        if (task.dueAt < todayStartSeconds) {
            // 逾期：标题染成警示色，右侧补「逾期」标签。
            row.setTextColor(R.id.row_title, context.getColor(R.color.widget_overdue))
            row.setViewVisibility(R.id.row_tag, View.VISIBLE)
        } else {
            row.setViewVisibility(R.id.row_tag, View.GONE)
        }

        // 点圆圈 = 完成；点标题 = 打开 App 并跳到这条任务的日期。
        row.setOnClickPendingIntent(
            R.id.row_check,
            completeIntent(context, task.id),
        )
        row.setOnClickPendingIntent(
            R.id.row_title,
            openAppIntent(context, task.id),
        )
        return row
    }

    private fun showMessage(views: RemoteViews, text: String, tap: PendingIntent) {
        views.setTextViewText(R.id.widget_message, text)
        views.setViewVisibility(R.id.widget_message, View.VISIBLE)
        views.setOnClickPendingIntent(R.id.widget_message, tap)
    }

    private fun ringFor(priority: Int): Int = when (priority) {
        2 -> R.drawable.widget_ring_high
        1 -> R.drawable.widget_ring_mid
        else -> R.drawable.widget_ring_low
    }

    /**
     * 打开 App；带 taskId 时 App 会跳到那条任务所在的日期。
     *
     * `FLAG_ACTIVITY_NEW_TASK` 让桌面点击回到已有的任务栈（activity 是
     * singleTop + taskAffinity=""，所以会走 onNewIntent，不会叠出第二个实例）。
     */
    private fun openAppIntent(context: Context, taskId: String?): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (taskId != null) {
                putExtra(MainActivity.EXTRA_WIDGET_TASK_ID, taskId)
            }
        }
        val requestCode = if (taskId == null) {
            REQUEST_OPEN_APP
        } else {
            REQUEST_OPEN_APP + (taskId.hashCode() and 0x0FFFFFFF)
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun completeIntent(context: Context, taskId: String): PendingIntent {
        val intent = Intent(context, TodoWidgetActionReceiver::class.java).apply {
            action = TodoWidgetActionReceiver.ACTION_COMPLETE
            // data 唯一化：同一个 task 反复刷新时 PendingIntent 才能正确复用，
            // 不会因为 extras 相同而被别的行「借用」。
            data = Uri.parse("lighttodo://widget/complete/$taskId")
            putExtra(TodoWidgetActionReceiver.EXTRA_TASK_ID, taskId)
        }
        return PendingIntent.getBroadcast(
            context,
            taskId.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
