package cn.lighttodo.todo

import android.app.Dialog
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.drawable.GradientDrawable
import android.text.TextWatcher
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.roundToInt

/**
 * 桌面小组件外观面板里用的取色盘：卡片底色 / 强调色的自定义入口。
 *
 * 和 App 内「设置 → 桌面小组件」那一页的调色盘是同一套东西（饱和度 / 明度面板
 * + 色相条 + 色值输入 + 常用颜色），只是这里跑在桌面上、不启动 Flutter，所以
 * 用原生 View 画。配色走打开面板那一刻定下的 [look]，和面板本身一致。
 *
 * 这一层刻意自立：不复用 WidgetPopup 的统一着色（那是给表单弹窗用的，会把
 * 自定义绘制的 View 也刷掉色），文字 / 输入框 / 按钮都在这里按 look 上色。
 */
class WidgetColorPickerDialog(
    context: Context,
    private val look: PopupLook,
    initial: Int?,
    presets: List<Int>,
    private val onPicked: (Int) -> Unit,
) : Dialog(context, if (look.dark) R.style.WidgetSheetDark else R.style.WidgetSheetLight) {

    private val hsv = floatArrayOf(0f, 1f, 1f)
    private var editingHex = false

    private lateinit var svView: SvView
    private lateinit var hueView: HueView
    private lateinit var swatch: View
    private lateinit var hexEdit: EditText

    init {
        Color.colorToHSV((initial ?: DEFAULT_BRAND) or 0xFF000000.toInt(), hsv)
        setContentView(buildContent(context, presets))
        setCanceledOnTouchOutside(true)
    }

    override fun show() {
        super.show()
        window?.apply {
            // WidgetSheet 主题把宽度定成 100%，这里覆盖成居中的小弹窗。
            setLayout(dp(330), ViewGroup.LayoutParams.WRAP_CONTENT)
            setBackgroundDrawable(GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                setColor(look.background)
                cornerRadius = dp(20).toFloat()
            })
        }
    }

    private fun buildContent(context: Context, presets: List<Int>): View {
        val root = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(18), dp(20), dp(16))
        }

        // 标题
        root.addView(TextView(context).apply {
            text = context.getString(R.string.widget_color_picker_title)
            textSize = 18f
            setTextColor(look.title)
            typeface = android.graphics.Typeface.DEFAULT_BOLD
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        })

        // 预览：色块 + 可编辑色值（色值只在这里出现一次，不重复显示）
        root.addView(LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = dp(14) }
            swatch = View(context).apply {
                layoutParams = LinearLayout.LayoutParams(dp(34), dp(34))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(currentColor())
                    setStroke(dp(1), strokeColor())
                }
            }
            addView(swatch)
            hexEdit = EditText(context).apply {
                setText(hexOf(currentColor()))
                textSize = 15f
                setTextColor(look.text)
                setHintTextColor(look.muted)
                isSingleLine = true
                maxLines = 1
                filters = arrayOf(android.text.InputFilter.LengthFilter(7))
                fontFeatureSettings = "tnum"
                background = GradientDrawable().apply {
                    cornerRadius = dp(10).toFloat()
                    setColor(surfaceColor())
                    setStroke(dp(1), strokeColor())
                }
                setPadding(dp(12), dp(8), dp(12), dp(8))
                layoutParams = LinearLayout.LayoutParams(
                    0, ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply { marginStart = dp(12) }
                addTextChangedListener(object : TextWatcher {
                    override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) = Unit
                    override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) = Unit
                    override fun afterTextChanged(s: android.text.Editable?) {
                        val raw = s?.toString()?.replace("#", "")?.trim().orEmpty()
                        if (raw.length != 6) return
                        val value = raw.toIntOrNull(16) ?: return
                        editingHex = true
                        Color.colorToHSV(value or 0xFF000000.toInt(), hsv)
                        syncViews(syncHex = false)
                        editingHex = false
                    }
                })
            }
            addView(hexEdit)
        })

        // 饱和度（横）× 明度（纵）面板
        svView = SvView(context, hue, s, v) { sat, value ->
            hsv[1] = sat
            hsv[2] = value
            syncViews()
        }.apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(150),
            ).apply { topMargin = dp(14) }
        }
        root.addView(svView)

        // 色相条
        hueView = HueView(context, hue) { h ->
            hsv[0] = h
            syncViews()
        }.apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(28),
            ).apply { topMargin = dp(12) }
        }
        root.addView(hueView)

        // 常用颜色：和 App 内色盘同一批预设，横向可滑
        root.addView(TextView(context).apply {
            text = context.getString(R.string.widget_color_picker_presets)
            textSize = 12f
            setTextColor(look.muted)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = dp(16) }
        })
        val dots = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
        for (value in presets) {
            dots.addView(FrameLayout(context).apply {
                layoutParams = LinearLayout.LayoutParams(dp(42), dp(42)).apply { marginEnd = dp(4) }
                val dot = View(context).apply {
                    layoutParams = FrameLayout.LayoutParams(dp(30), dp(30), Gravity.CENTER)
                    background = GradientDrawable().apply {
                        shape = GradientDrawable.OVAL
                        setColor(value or 0xFF000000.toInt())
                        setStroke(dp(1), strokeColor())
                    }
                }
                addView(dot)
                setOnClickListener {
                    Color.colorToHSV(value or 0xFF000000.toInt(), hsv)
                    syncViews()
                }
            })
        }
        root.addView(HorizontalScrollView(context).apply {
            isHorizontalScrollBarEnabled = false
            clipToPadding = false
            setPadding(dp(2), dp(6), dp(2), dp(2))
            addView(dots)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        })

        // 取消 / 确定
        root.addView(LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = dp(12) }
            addView(TextView(context).apply {
                text = context.getString(R.string.widget_cancel)
                textSize = 14f
                setTextColor(look.muted)
                setPadding(dp(14), dp(10), dp(14), dp(10))
                setOnClickListener { dismiss() }
            })
            addView(TextView(context).apply {
                text = context.getString(R.string.widget_save)
                textSize = 14f
                typeface = android.graphics.Typeface.DEFAULT_BOLD
                setTextColor(if (WidgetLook.isDark(look.accent)) Color.WHITE else 0xFF15231E.toInt())
                gravity = Gravity.CENTER
                minimumHeight = dp(38)
                setPadding(dp(20), dp(8), dp(20), dp(8))
                background = GradientDrawable().apply {
                    cornerRadius = dp(19).toFloat()
                    setColor(look.accent)
                }
                setOnClickListener {
                    onPicked(currentColor())
                    dismiss()
                }
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply { marginStart = dp(8) }
            })
        })

        return root
    }

    private val hue get() = hsv[0]
    private val s get() = hsv[1]
    private val v get() = hsv[2]

    private fun currentColor(): Int = Color.HSVToColor(hsv)

    private fun syncViews(syncHex: Boolean = true) {
        val color = currentColor()
        svView.hue = hue
        svView.sat = s
        svView.value = v
        svView.invalidate()
        hueView.hue = hue
        hueView.invalidate()
        (swatch.background as? GradientDrawable)?.setColor(color)
        if (syncHex && !editingHex) hexEdit.setText(hexOf(color))
    }

    private fun surfaceColor(): Int = faded(look.muted, if (look.dark) 0x20 else 0x12)

    private fun strokeColor(): Int = faded(look.muted, 0x4D)

    private fun hexOf(color: Int): String = "#%06X".format(color and 0x00FFFFFF)

    private fun faded(color: Int, alpha: Int): Int = (color and 0x00FFFFFF) or (alpha shl 24)

    private fun dp(value: Int): Int = (value * context.resources.displayMetrics.density).roundToInt()

    companion object {
        private const val DEFAULT_BRAND = 0xFF2E8B75.toInt()
    }

    /** 饱和度（横）× 明度（纵）面板：三层叠加 + 圆环指示器。 */
    private class SvView(
        context: Context,
        var hue: Float,
        var sat: Float,
        var value: Float,
        private val onChanged: (Float, Float) -> Unit,
    ) : View(context) {

        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        override fun onDraw(canvas: Canvas) {
            val w = width.toFloat()
            val h = height.toFloat()
            if (w <= 0 || h <= 0) return

            paint.shader = null
            paint.color = Color.HSVToColor(floatArrayOf(hue, 1f, 1f))
            canvas.drawRect(0f, 0f, w, h, paint)

            paint.shader = LinearGradient(
                0f, 0f, w, 0f,
                Color.WHITE, Color.TRANSPARENT, Shader.TileMode.CLAMP,
            )
            canvas.drawRect(0f, 0f, w, h, paint)

            paint.shader = LinearGradient(
                0f, 0f, 0f, h,
                Color.TRANSPARENT, Color.BLACK, Shader.TileMode.CLAMP,
            )
            canvas.drawRect(0f, 0f, w, h, paint)
            paint.shader = null

            val cx = sat * w
            val cy = (1f - value) * h
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = 5f
            paint.color = Color.parseColor("#33000000")
            canvas.drawCircle(cx, cy, 13f, paint)
            paint.strokeWidth = 2.5f
            paint.color = Color.WHITE
            canvas.drawCircle(cx, cy, 13f, paint)
            paint.style = Paint.Style.FILL
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                    sat = (event.x / width).coerceIn(0f, 1f)
                    value = (1f - event.y / height).coerceIn(0f, 1f)
                    onChanged(sat, value)
                    invalidate()
                    return true
                }
                MotionEvent.ACTION_UP -> return true
            }
            return super.onTouchEvent(event)
        }
    }

    /** 色相条：红→黄→绿→青→蓝→品红→红 的渐变 + 白色滑块。 */
    private class HueView(
        context: Context,
        var hue: Float,
        private val onChanged: (Float) -> Unit,
    ) : View(context) {

        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        override fun onDraw(canvas: Canvas) {
            val w = width.toFloat()
            val h = height.toFloat()
            if (w <= 0 || h <= 0) return

            paint.shader = LinearGradient(
                0f, 0f, w, 0f,
                intArrayOf(
                    Color.RED, Color.YELLOW, Color.GREEN, Color.CYAN,
                    Color.BLUE, Color.MAGENTA, Color.RED,
                ),
                null, Shader.TileMode.CLAMP,
            )
            paint.style = Paint.Style.FILL
            canvas.drawRoundRect(0f, 0f, w, h, h / 2, h / 2, paint)
            paint.shader = null

            val x = (hue / 360f) * w
            paint.style = Paint.Style.FILL
            paint.color = Color.WHITE
            canvas.drawRoundRect(x - 9f, 2f, x + 9f, h - 2f, 6f, 6f, paint)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = 1.5f
            paint.color = Color.parseColor("#33000000")
            canvas.drawRoundRect(x - 9f, 2f, x + 9f, h - 2f, 6f, 6f, paint)
            paint.style = Paint.Style.FILL
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                    hue = (event.x / width).coerceIn(0f, 1f) * 360f
                    onChanged(hue)
                    invalidate()
                    return true
                }
                MotionEvent.ACTION_UP -> return true
            }
            return super.onTouchEvent(event)
        }
    }
}
