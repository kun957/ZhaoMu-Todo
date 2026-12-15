package cn.lighttodo.todo

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.util.AttributeSet
import android.view.View
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.animation.DecelerateInterpolator
import kotlin.math.roundToInt

/**
 * 外观面板行尾的开关（胶囊轨道 + 白色圆点）。
 *
 * 不用系统 `Switch`：在自定义的 Dialog 主题下它拿不到默认的 thumb / track
 * drawable，量出来是 0×0（整颗开关直接不见）；而且轨道颜色在不同系统版本上
 * 表现不一致。这里自己画：尺寸固定 46×28dp，颜色由 [accent] / [offColor] 决定，
 * 点击时圆点带一小段滑动动画。
 */
class WidgetSwitch @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : View(context, attrs) {

    var accent: Int = 0xFF2E8B75.toInt()
        set(value) {
            field = value
            invalidate()
        }
    var offColor: Int = 0x66000000
        set(value) {
            field = value
            invalidate()
        }
    var onCheckedChange: ((Boolean) -> Unit)? = null

    var checked = false
        private set

    private var progress = 0f
    private var animator: ValueAnimator? = null

    private val track = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val thumb = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        color = 0xFFFFFFFF.toInt()
    }
    private val rect = RectF()

    init {
        isClickable = true
        isFocusable = true
        // 让点击热区至少 48dp 高，手指好按。
        minimumHeight = dp(48f).roundToInt()
        minimumWidth = dp(48f).roundToInt()
    }

    /** 同步状态但不触发回调，也不播动画（从外观值回填控件时用）。 */
    fun setChecked(value: Boolean) {
        if (checked == value) return
        checked = value
        animateTo(if (value) 1f else 0f)
    }

    fun toggle() {
        if (!isEnabled) return
        val next = !checked
        checked = next
        animateTo(if (next) 1f else 0f)
        onCheckedChange?.invoke(next)
    }

    private fun animateTo(target: Float) {
        animator?.cancel()
        if (!isLaidOut) {
            progress = target
            invalidate()
            return
        }
        animator = ValueAnimator.ofFloat(progress, target).apply {
            duration = 130
            interpolator = DecelerateInterpolator()
            addUpdateListener {
                progress = it.animatedValue as Float
                invalidate()
            }
            start()
        }
    }

    override fun performClick(): Boolean {
        super.performClick()
        toggle()
        return true
    }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.className = "android.widget.Switch"
        info.isCheckable = true
        info.isChecked = checked
    }

    override fun onInitializeAccessibilityEvent(event: AccessibilityEvent) {
        super.onInitializeAccessibilityEvent(event)
        event.className = "android.widget.Switch"
        event.isChecked = checked
    }

    override fun onDetachedFromWindow() {
        animator?.cancel()
        animator = null
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        val trackW = dp(46f)
        val trackH = dp(26f)
        val left = (w - trackW) / 2f
        val top = (h - trackH) / 2f
        rect.set(left, top, left + trackW, top + trackH)

        val radius = trackH / 2f
        track.color = blendColor(offColor, accent, progress)
        canvas.drawRoundRect(rect, radius, radius, track)

        val inset = dp(3f)
        val thumbR = dp(10f)
        val startX = left + inset + thumbR
        val endX = left + trackW - inset - thumbR
        val cx = startX + (endX - startX) * progress
        canvas.drawCircle(cx, h / 2f, thumbR, thumb)
    }

    private fun blendColor(from: Int, to: Int, t: Float): Int {
        fun channel(shift: Int): Int {
            val a = (from ushr shift) and 0xFF
            val b = (to ushr shift) and 0xFF
            return (a + (b - a) * t).roundToInt().coerceIn(0, 255)
        }
        val alpha = channel(24)
        return (alpha shl 24) or (channel(16) shl 16) or (channel(8) shl 8) or channel(0)
    }

    private fun dp(value: Float): Float = value * resources.displayMetrics.density
}
