package cn.lighttodo.todo

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.Drawable

/**
 * 小组件里那些「颜色由用户决定」的图形。
 *
 * 为什么不在布局里写死 drawable：`RemoteViews` 只允许标准 View，自定义 View
 * 会因为它要在**桌面进程**里 inflate、而我们的类根本不在那个进程里而失败；
 * 而 `setBackgroundColor` 换掉的是整个背景 drawable，圆角会一起丢掉。
 * 唯一既能任意上色、又保住圆角的路子，就是**把圆角矩形画成位图**，
 * 再交给标准 `ImageView` 显示（`setImageViewBitmap`）。
 *
 * 尺寸按需求缩小一半：`ImageView` 用 fitXY 拉伸回原尺寸，圆角半径同比缩放，
 * 观感一致；位图内存却只有四分之一（桌面上放三张卡片也不会顶到
 * RemoteViews 的 Bitmap 内存上限）。
 */
object WidgetArt {

    /** 位图密度：画布 1px 对应 2dp。 */
    private const val SCALE = 0.5f

    /**
     * 卡片底色：一整块圆角矩形。
     *
     * 半径 20dp 和 `widget_bg.xml` 一致；Android 12+ 系统也会自己裁一层圆角，
     * 两层叠在一起看不出来，旧版本则靠这张图保住圆角。
     */
    fun card(
        context: Context,
        widthDp: Int,
        heightDp: Int,
        color: Int,
        cornerDp: Float = 20f,
    ): Bitmap = roundRect(context, widthDp, heightDp, color, cornerDp)

    /** 排序胶囊 / 小色块的圆角底。 */
    fun chip(context: Context, widthDp: Int, heightDp: Int, color: Int, cornerDp: Float = 7f): Bitmap =
        roundRect(context, widthDp, heightDp, color, cornerDp)

    fun roundRect(
        context: Context,
        widthDp: Int,
        heightDp: Int,
        color: Int,
        cornerDp: Float,
    ): Bitmap {
        val density = context.resources.displayMetrics.density * SCALE
        val width = (widthDp * density).toInt().coerceIn(2, 1024)
        val height = (heightDp * density).toInt().coerceIn(2, 1024)
        val radius = cornerDp * density
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            style = Paint.Style.FILL
        }
        // 用 max(0.5px) 保底：尺寸缩到极小时圆角也不至于画成直角。
        val r = radius.coerceAtMost(minOf(width, height) / 2f)
        canvas.drawRoundRect(RectF(0f, 0f, width.toFloat(), height.toFloat()), r, r, paint)
        return bitmap
    }

    /**
     * 把单色图标（＋号）染成强调色。
     *
     * `ImageView.setColorFilter` 没有 `@RemotableViewMethod` 注解，`setInt` 调不到；
     * 所以这里直接画一张已着色的位图。图标本身是白色描边，用 SRC_IN 把颜色
     * 乘进去，形状（透明度）保持不变。
     */
    fun tinted(context: Context, drawable: Drawable?, color: Int, sizeDp: Int): Bitmap? {
        if (drawable == null) return null
        // 图标本身很小（26dp 级），按真实密度画，别为了省内存把边缘糊掉。
        val density = context.resources.displayMetrics.density
        val size = (sizeDp * density).toInt().coerceIn(2, 256)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        // mutate：别把 tint 写回资源共享的那份 Drawable，否则列表里的圆圈也会被染色。
        val icon = drawable.mutate()
        icon.setBounds(0, 0, size, size)
        icon.setTint(color)
        icon.draw(canvas)
        return bitmap
    }
}
