package cn.lighttodo.todo

import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 点桌面卡片右上角齿轮弹出的「小组件外观」面板。
 *
 * 形态：**贴底的半屏小面板**，不再是铺满一整屏的对话框 ——
 * 调透明度 / 字号时，屏幕上半截的桌面和桌面上的卡片是露出来的，
 * 每拖一下，桌面卡片当场重画，能直接看见壁纸透出来的效果。
 * 顶部把手可以上下拖动改高度，点一下收起成一条，拖到底就是收起。
 *
 * 视觉和 App 内「设置 → 桌面小组件」那一页保持一致：
 * 壁纸渐变上的迷你预览卡片、圆角分组卡片、图标 + 标题 / 副标题 / 右侧当前值、
 * 强调色滑块的滑块。
 *
 * 和 App 里那一页共用同一份 [WidgetAppearance]（原生偏好里），**每次改动立即落盘
 * 并刷新所有卡片**，没有「保存 / 取消」，也没有需要放弃的草稿。
 *
 * 拖动滑块时按 [PERSIST_INTERVAL_MS] 节流：每 60ms 最多落盘 + 重画一次，
 * 后台同一时刻最多跑一轮（新的改动只保留最新一份），免得拖动时越积越多。
 */
class WidgetSettingsActivity : Activity() {

    private var appearance = WidgetAppearance.DEFAULT
    private var dialog: Dialog? = null
    private var closed = false
    private var pending = false
    private var syncing = false

    /** 面板自身的配色（打开时按卡片配色定下来，调色板 / 滑块都以它上色）。 */
    private var sheetLook: PopupLook? = null
    private var sheetBg = 0
    private var cardSurface = 0
    private var dividerColor = 0
    private var baseHint = ""

    /** 滚动区当前高度：0 = 收起成一条，[maxScrollHeight] = 默认展开。 */
    private var scrollHeight = -1
    private var maxScrollHeight = 0

    private lateinit var root: LinearLayout
    private lateinit var scroll: ScrollView
    private lateinit var grabBar: View
    private lateinit var hint: TextView
    private lateinit var done: TextView
    private lateinit var cardColors: LinearLayout
    private lateinit var accentColors: LinearLayout
    private lateinit var opacity: SeekBar
    private lateinit var font: SeekBar
    private lateinit var opacityValue: TextView
    private lateinit var opacityHint: TextView
    private lateinit var fontValue: TextView
    private lateinit var fontHint: TextView
    private lateinit var cardValue: TextView
    private lateinit var accentValue: TextView
    private lateinit var lookCard: LinearLayout
    private lateinit var showCard: LinearLayout
    private lateinit var popupCard: LinearLayout
    private lateinit var reset: TextView
    private lateinit var preview: FrameLayout
    private lateinit var previewCard: LinearLayout
    private lateinit var previewScope: TextView
    private lateinit var previewSort: TextView
    private lateinit var previewDate: TextView
    private lateinit var previewSettings: ImageView
    private lateinit var previewAdd: ImageView
    private lateinit var previewDot: View
    private lateinit var previewRow: TextView
    private lateinit var previewTag: TextView

    /** 一行「开关 ↔ 外观字段」：显示内容 7 项 + 弹窗跟随 1 项。 */
    private class ToggleRow(
        val box: WidgetSwitch,
        val get: (WidgetAppearance) -> Boolean,
        val set: (WidgetAppearance, Boolean) -> WidgetAppearance,
    )

    private val toggles = mutableListOf<ToggleRow>()

    private val handler = Handler(Looper.getMainLooper())
    private var lastPersistAt = 0L
    private val save = Runnable { persistNow() }

    /** 后台落盘 / 重画的合并队列：只保留最新一份外观，同一时刻只跑一轮。 */
    private val lock = Any()
    private var latest: WidgetAppearance? = null
    private var working = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // 旋转 / 被系统回收后重建时直接关掉：每次改动都已经落盘，重放没有意义。
        if (state != null) {
            finish()
            return
        }
        appearance = WidgetAppearance.of(this)
        val look = PopupLook.of(this, appearance)
        sheetLook = look
        sheetBg = if (look.dark) {
            blend(look.background, 0xFF000000.toInt(), 0.20f)
        } else {
            blend(look.background, 0xFFE5EBE7.toInt(), 0.60f)
        }
        cardSurface = if (look.dark) {
            blend(sheetBg, 0xFFFFFFFF.toInt(), 0.07f)
        } else {
            blend(sheetBg, 0xFFFFFFFF.toInt(), 0.85f)
        }
        dividerColor = faded(look.text, 0x18)
        baseHint = getString(R.string.widget_panel_hint)

        val view = layoutInflater.inflate(R.layout.widget_settings_panel, null)
        val d = Dialog(
            this,
            if (look.dark) R.style.WidgetSheetDark else R.style.WidgetSheetLight,
        )
        dialog = d
        d.setContentView(view)
        // 点面板上方的桌面空白处就收起来（不遮挡、也不拦着看桌面）。
        d.setCanceledOnTouchOutside(true)
        d.setOnDismissListener {
            persistNow()
            if (!closed) {
                closed = true
                finish()
            }
        }
        // 先 show 再改窗口：show() 会把主题里的窗口参数刷一遍。
        d.show()
        WidgetPopup.style(d)
        configureWindow(d)
        bind(view)
        buildRows(view)
        renderChrome()
        layoutSheet()
        render()
    }

    /** 把对话框窗口改成「贴底、全宽、背景透明」的底部面板。 */
    private fun configureWindow(d: Dialog) {
        val window = d.window ?: return
        window.setGravity(Gravity.BOTTOM)
        window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        val lp = window.attributes
        // 只稍微压暗背后的桌面，让面板有层次，又不影响看小组件的透明度变化。
        lp.dimAmount = 0.10f
        lp.flags = lp.flags or WindowManager.LayoutParams.FLAG_DIM_BEHIND
        window.attributes = lp
        // 顶部两个角圆角，底部贴屏幕边：WidgetPopup.style 设的四周圆角会被这里覆盖。
        val r = dp(24).toFloat()
        window.setBackgroundDrawable(
            GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                setColor(sheetBg)
                cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
            },
        )
    }

    // ------------------------------------------------------------ 绑定

    private fun bind(view: View) {
        root = view.findViewById(R.id.panel_root)
        scroll = view.findViewById(R.id.panel_scroll)
        grabBar = view.findViewById(R.id.panel_grab_bar)
        hint = view.findViewById(R.id.panel_hint)
        done = view.findViewById(R.id.panel_done)
        cardColors = view.findViewById(R.id.panel_card_colors)
        accentColors = view.findViewById(R.id.panel_accent_colors)
        opacity = view.findViewById(R.id.panel_opacity)
        font = view.findViewById(R.id.panel_font)
        opacityValue = view.findViewById(R.id.panel_opacity_value)
        opacityHint = view.findViewById(R.id.panel_opacity_hint)
        fontValue = view.findViewById(R.id.panel_font_value)
        fontHint = view.findViewById(R.id.panel_font_hint)
        cardValue = view.findViewById(R.id.panel_card_value)
        accentValue = view.findViewById(R.id.panel_accent_value)
        lookCard = view.findViewById(R.id.panel_look_card)
        showCard = view.findViewById(R.id.panel_show_card)
        popupCard = view.findViewById(R.id.panel_popup_card)
        reset = view.findViewById(R.id.panel_reset)
        preview = view.findViewById(R.id.panel_preview)
        previewCard = view.findViewById(R.id.panel_preview_card)
        previewScope = view.findViewById(R.id.panel_preview_scope)
        previewSort = view.findViewById(R.id.panel_preview_sort)
        previewDate = view.findViewById(R.id.panel_preview_date)
        previewSettings = view.findViewById(R.id.panel_preview_settings)
        previewAdd = view.findViewById(R.id.panel_preview_add)
        previewDot = view.findViewById(R.id.panel_preview_dot)
        previewRow = view.findViewById(R.id.panel_preview_row)
        previewTag = view.findViewById(R.id.panel_preview_tag)

        opacity.max = 100 - WidgetAppearance.MIN_OPACITY
        opacity.splitTrack = false
        opacity.setOnSeekBarChangeListener(object : SimpleSeek() {
            override fun onProgressChanged(bar: SeekBar?, progress: Int, fromUser: Boolean) {
                if (!fromUser || syncing) return
                apply(appearance.copy(opacity = WidgetAppearance.MIN_OPACITY + progress))
            }
        })

        font.max = FONT_STEPS
        font.splitTrack = false
        font.setOnSeekBarChangeListener(object : SimpleSeek() {
            override fun onProgressChanged(bar: SeekBar?, progress: Int, fromUser: Boolean) {
                if (!fromUser || syncing) return
                apply(appearance.copy(fontScale = WidgetAppearance.MIN_FONT + progress * FONT_STEP))
            }
        })

        reset.setOnClickListener { resetToDefault() }
        done.setOnClickListener { dialog?.dismiss() }

        bindGrab(view)
    }

    /**
     * 顶部把手：按住上下拖动改面板高度，轻点一下收起 / 展开。
     *
     * 向下拖到只剩几十 dp 就吸到 0（收起成一条标题栏）；从收起状态往上拖
     * 会连续展开 —— 这样小组件在屏幕下半部时，把面板拉低一点也能看见它。
     */
    private fun bindGrab(view: View) {
        val grab = view.findViewById<View>(R.id.panel_grab)
        val touchSlop = ViewConfiguration.get(this).scaledTouchSlop
        grab.setOnTouchListener(object : View.OnTouchListener {
            private var startY = 0f
            private var startHeight = 0
            private var dragging = false

            override fun onTouch(v: View, event: MotionEvent): Boolean {
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        startY = event.rawY
                        startHeight = if (scrollHeight < 0) maxScrollHeight else scrollHeight
                        dragging = false
                        return true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dy = event.rawY - startY
                        if (!dragging && abs(dy) > touchSlop) dragging = true
                        if (dragging) setScrollHeight((startHeight - dy).roundToInt())
                        return true
                    }
                    MotionEvent.ACTION_UP -> {
                        if (!dragging) {
                            setScrollHeight(if (scrollHeight > 0) 0 else maxScrollHeight)
                        } else if (scrollHeight in 1 until dp(120)) {
                            setScrollHeight(0)
                        }
                        return true
                    }
                    MotionEvent.ACTION_CANCEL -> {
                        if (scrollHeight in 1 until dp(120)) setScrollHeight(0)
                        return true
                    }
                }
                return false
            }
        })
    }

    /** 「显示内容」的 7 行 + 「点开后」的 1 行，都从同一个行布局铺出来。 */
    private fun buildRows(view: View) {
        showCard.removeAllViews()
        popupCard.removeAllViews()

        addToggle(showCard, R.drawable.widget_icon_label, R.string.widget_panel_show_title,
            R.string.widget_panel_show_title_hint, { it.showTitle }) { look, value ->
            look.copy(showTitle = value)
        }
        addToggle(showCard, R.drawable.widget_icon_sort, R.string.widget_panel_show_sort,
            R.string.widget_panel_show_sort_hint, { it.showSort }) { look, value ->
            look.copy(showSort = value)
        }
        addToggle(showCard, R.drawable.widget_icon_count, R.string.widget_panel_show_count,
            R.string.widget_panel_show_count_hint, { it.showCount }) { look, value ->
            look.copy(showCount = value)
        }
        addToggle(showCard, R.drawable.widget_icon_add, R.string.widget_panel_show_add,
            R.string.widget_panel_show_add_hint, { it.showAdd }) { look, value ->
            look.copy(showAdd = value)
        }
        addToggle(showCard, R.drawable.widget_settings, R.string.widget_panel_show_settings,
            R.string.widget_panel_show_settings_hint, { it.showSettings }) { look, value ->
            look.copy(showSettings = value)
        }
        addToggle(showCard, R.drawable.widget_icon_tag, R.string.widget_panel_show_tag,
            R.string.widget_panel_show_tag_hint, { it.showTag }) { look, value ->
            look.copy(showTag = value)
        }
        addToggle(showCard, R.drawable.widget_icon_message, R.string.widget_panel_show_message,
            R.string.widget_panel_show_message_hint, { it.showMessage }) { look, value ->
            look.copy(showMessage = value)
        }

        addToggle(popupCard, R.drawable.widget_icon_popup, R.string.widget_panel_popup_follow,
            R.string.widget_panel_popup_follow_hint, { it.popupFollow }) { look, value ->
            look.copy(popupFollow = value)
        }
    }

    private fun addToggle(
        container: LinearLayout,
        iconRes: Int,
        titleRes: Int,
        subtitleRes: Int,
        get: (WidgetAppearance) -> Boolean,
        set: (WidgetAppearance, Boolean) -> WidgetAppearance,
    ) {
        if (container.childCount > 0) container.addView(rowDivider())
        val row = layoutInflater.inflate(R.layout.widget_settings_row, container, false)
        row.findViewById<ImageView>(R.id.row_icon).setImageResource(iconRes)
        row.findViewById<TextView>(R.id.row_title).setText(titleRes)
        row.findViewById<TextView>(R.id.row_subtitle).setText(subtitleRes)
        val box = row.findViewById<WidgetSwitch>(R.id.row_switch)
        toggles.add(ToggleRow(box, get, set))
        box.onCheckedChange = { value ->
            if (!syncing) apply(set(appearance, value))
        }
        // 整行都能点：只点右边那颗开关太考手指，点标题也能切。
        row.setOnClickListener { box.toggle() }
        container.addView(row)
    }

    private fun rowDivider(): View = View(this).apply {
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            dp(1),
        ).apply {
            marginStart = dp(48)
            marginEnd = dp(14)
        }
        setBackgroundColor(dividerColor)
    }

    // ------------------------------------------------------------ 布局高度

    private fun layoutSheet() {
        val metrics = resources.displayMetrics
        // 默认滚动区占屏幕 40% 左右：连同把手、标题栏，整块面板约半个屏幕，
        // 上半屏的桌面和小组件一直露在外面。
        maxScrollHeight = (metrics.heightPixels * SCROLL_FRACTION).roundToInt()
        preview.setPadding(dp(10), dp(10), dp(10), dp(10))
        setScrollHeight(maxScrollHeight)
    }

    /**
     * 改滚动区高度（0 = 收起）。收起时只留把手 + 标题栏，上方整块桌面都露出来。
     */
    private fun setScrollHeight(value: Int) {
        val h = value.coerceIn(0, maxScrollHeight)
        if (h == scrollHeight) return
        scrollHeight = h
        val collapsed = h <= 0
        val params = scroll.layoutParams
        params.height = h
        scroll.layoutParams = params
        scroll.visibility = if (collapsed) View.GONE else View.VISIBLE
        hint.text = if (collapsed) getString(R.string.widget_panel_collapsed) else baseHint
        scroll.requestLayout()
    }

    // ------------------------------------------------------------ 状态

    /** 一次改动：更新迷你预览 + 同步控件 + 节流落盘。 */
    private fun apply(next: WidgetAppearance) {
        appearance = next.sanitized()
        updateControls()
        renderPreview()
        scheduleSave()
    }

    private fun resetToDefault() {
        appearance = WidgetAppearance.DEFAULT
        updateControls()
        renderSwatches()
        renderPreview()
        scheduleSave()
    }

    private fun render() {
        updateControls()
        renderSwatches()
        renderPreview()
    }

    private fun updateControls() {
        syncing = true
        opacity.progress = (appearance.opacity - WidgetAppearance.MIN_OPACITY)
            .coerceIn(0, opacity.max)
        opacityValue.text = "${appearance.opacity}%"
        opacityHint.setText(
            if (appearance.opacity >= 100) R.string.widget_panel_opacity_full
            else R.string.widget_panel_opacity_hint,
        )
        font.progress = ((appearance.fontScale - WidgetAppearance.MIN_FONT) / FONT_STEP)
            .roundToInt()
            .coerceIn(0, FONT_STEPS)
        fontValue.text = "${(appearance.fontScale * 100).roundToInt()}%"
        fontHint.setText(fontLabelRes(appearance.fontScale))
        cardValue.text = appearance.cardColor?.let { hexColor(it) }
            ?: getString(R.string.widget_panel_card_auto_hint)
        accentValue.text = appearance.accent?.let { hexColor(it) }
            ?: getString(R.string.widget_panel_accent_auto_hint)
        for (toggle in toggles) toggle.box.setChecked(toggle.get(appearance))
        syncing = false
    }

    private fun fontLabelRes(scale: Float): Int = when {
        scale <= 0.92f -> R.string.widget_panel_font_small
        scale < 1.08f -> R.string.widget_panel_font_normal
        scale < 1.2f -> R.string.widget_panel_font_large
        else -> R.string.widget_panel_font_huge
    }

    // ------------------------------------------------------------ 配色

    /**
     * 面板固定部分的上色：分组卡片底色、完成胶囊、图标、开关、滑块、分隔线。
     *
     * 用 [sheetLook]（打开时的配色）而不是当前 appearance 重新解析：
     * 用户在面板里把卡片从白换成深绿时，面板自身仍是浅色（像 App 设置页），
     * 否则色板文字会突然变成深底用的亮色，在白卡片上看不见。
     */
    private fun renderChrome() {
        val look = sheetLook ?: return
        for (card in listOf(lookCard, showCard, popupCard)) {
            card.background = cardBackground()
            card.clipToOutline = true
        }
        done.background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(17).toFloat()
            setColor(look.accent)
        }
        done.setTextColor(
            if (WidgetLook.isDark(look.accent)) 0xFFFFFFFF.toInt() else 0xFF15231E.toInt(),
        )
        grabBar.background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(2).toFloat()
            setColor(faded(look.muted, 0x66))
        }
        tintIcons(root, look)
        for (toggle in toggles) applySwitchStyle(toggle.box, look)
        tintSeek(opacity, look)
        tintSeek(font, look)
    }

    private fun cardBackground(): GradientDrawable = GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        setColor(cardSurface)
        cornerRadius = dp(14).toFloat()
    }

    /** 面板里的行图标统一用次要文字色；预览子树自己按卡片配色上色，跳过。 */
    private fun tintIcons(view: View, look: PopupLook) {
        if (view.id == R.id.panel_preview) return
        if (view is ImageView && view.id != R.id.panel_preview_settings &&
            view.id != R.id.panel_preview_add
        ) {
            view.imageTintList = ColorStateList.valueOf(look.muted)
        }
        if (view is ViewGroup) {
            for (index in 0 until view.childCount) tintIcons(view.getChildAt(index), look)
        }
    }

    private fun applySwitchStyle(box: WidgetSwitch, look: PopupLook) {
        box.accent = look.accent
        box.offColor = faded(look.muted, 0x66)
    }

    private fun tintSeek(bar: SeekBar, look: PopupLook) {
        bar.progressTintList = ColorStateList.valueOf(look.accent)
        bar.thumbTintList = ColorStateList.valueOf(look.accent)
        bar.progressBackgroundTintList = ColorStateList.valueOf(faded(look.muted, 0x44))
    }

    // ------------------------------------------------------------ 色板

    private fun renderSwatches() {
        val look = sheetLook ?: return
        buildColors(cardColors, appearance.cardColor, CARD_PRESETS,
            R.string.widget_panel_card_auto, look,
            onCustom = { openColorPicker(isCard = true) }) { color ->
            apply(appearance.copy(cardColor = color))
            renderSwatches()
        }
        buildColors(accentColors, appearance.accent, ACCENT_PRESETS,
            R.string.widget_panel_accent_auto, look,
            onCustom = { openColorPicker(isCard = false) }) { color ->
            apply(appearance.copy(accent = color))
            renderSwatches()
        }
    }

    /**
     * 打开自定义取色盘：预设色板里没有想要的颜色时从这里挑。
     *
     * 传打开面板那一刻定下的 [sheetLook]，让取色盘和面板同一套深浅 / 强调色。
     * 选完走 [apply]（不是直接改字段），这样预览、控件、节流落盘一次都到位。
     */
    private fun openColorPicker(isCard: Boolean) {
        val look = sheetLook ?: return
        val current = if (isCard) appearance.cardColor else appearance.accent
        val presets = if (isCard) CARD_PRESETS else ACCENT_PRESETS
        WidgetColorPickerDialog(this, look, current, presets) { color ->
            apply(if (isCard) appearance.copy(cardColor = color) else appearance.copy(accent = color))
            renderSwatches()
        }.show()
    }

    private fun buildColors(
        container: LinearLayout,
        current: Int?,
        presets: List<Int>,
        autoLabel: Int,
        look: PopupLook,
        onCustom: () -> Unit,
        onPick: (Int?) -> Unit,
    ) {
        container.removeAllViews()
        container.addView(autoSwatch(autoLabel, current == null, look, onPick))
        for (value in presets) {
            container.addView(colorSwatch(value, current == value, look, onPick))
        }
        // 色板末尾的「自定义」入口：彩虹圆环，和预设色点明显区分开。
        container.addView(customSwatch(current != null && current !in presets, look, onCustom))
    }

    /** 色板末尾的取色盘入口：一圈彩虹，中间一颗小笔尖。 */
    private fun customSwatch(
        selected: Boolean,
        look: PopupLook,
        onClick: () -> Unit,
    ): View {
        val box = FrameLayout(this)
        box.layoutParams = LinearLayout.LayoutParams(dp(42), dp(42)).apply { marginEnd = dp(2) }
        val ring = View(this)
        ring.layoutParams = FrameLayout.LayoutParams(dp(30), dp(30), Gravity.CENTER)
        val rainbow = intArrayOf(
            0xFFFF5252.toInt(), 0xFFFFD740.toInt(), 0xFF69F0AE.toInt(),
            0xFF40C4FF.toInt(), 0xFF7C4DFF.toInt(), 0xFFFF5252.toInt(),
        )
        ring.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            colors = rainbow
            gradientType = GradientDrawable.SWEEP_GRADIENT
            setStroke(dp(if (selected) 2 else 1), if (selected) look.accent else faded(look.muted, 0x4D))
        }
        box.addView(ring)
        box.contentDescription = getString(R.string.widget_panel_custom_color)
        box.setOnClickListener { onClick() }
        return box
    }

    /** 「跟随系统 / 品牌绿」那一档：一颗文字胶囊，和颜色圆点并排。 */
    private fun autoSwatch(
        label: Int,
        selected: Boolean,
        look: PopupLook,
        onPick: (Int?) -> Unit,
    ): View {
        val text = TextView(this)
        text.text = getString(label)
        text.textSize = 12f
        text.gravity = Gravity.CENTER
        text.fontFeatureSettings = "tnum"
        text.setTextColor(if (selected) look.accent else look.muted)
        text.setPadding(dp(12), 0, dp(12), 0)
        text.background = GradientDrawable().apply {
            cornerRadius = dp(16).toFloat()
            setColor(if (selected) faded(look.accent, 0x26) else 0)
            setStroke(dp(1), if (selected) look.accent else faded(look.muted, 0x4D))
        }
        text.layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            dp(32),
        ).apply {
            marginEnd = dp(6)
            gravity = Gravity.CENTER_VERTICAL
        }
        text.setOnClickListener { onPick(null) }
        return text
    }

    /** 一颗颜色圆点：热区 42dp、视觉 30dp；选中时描边换成强调色并带一圈浅光晕。 */
    private fun colorSwatch(
        value: Int,
        selected: Boolean,
        look: PopupLook,
        onPick: (Int?) -> Unit,
    ): View {
        val box = FrameLayout(this)
        box.layoutParams = LinearLayout.LayoutParams(dp(42), dp(42)).apply { marginEnd = dp(2) }
        if (selected) {
            box.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(faded(look.accent, 0x2E))
            }
        }
        box.setOnClickListener { onPick(value) }
        val dot = View(this)
        dot.layoutParams = FrameLayout.LayoutParams(dp(30), dp(30), Gravity.CENTER)
        dot.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(value or 0xFF000000.toInt())
            setStroke(
                dp(if (selected) 2 else 1),
                if (selected) look.accent else faded(look.muted, 0x4D),
            )
        }
        box.addView(dot)
        return box
    }

    // ------------------------------------------------------------ 预览

    /**
     * 按当前外观画那张迷你卡片。
     *
     * 用的是和桌面渲染同一套 [WidgetLook]：卡片底色（含不透明度）、正文 / 次要
     * 文字、强调色都从这里取。外圈铺一层模拟壁纸的渐变 —— 不然「60% 不透明度」
     * 在白底上根本看不出壁纸透出来的效果，用户会以为滑块没反应。
     */
    private fun renderPreview() {
        val look = WidgetLook.of(this, appearance)
        val scale = appearance.fontScale
        preview.background = GradientDrawable(
            GradientDrawable.Orientation.TL_BR,
            if (look.dark) intArrayOf(0xFF2B3A44.toInt(), 0xFF3D3040.toInt())
            else intArrayOf(0xFFBFD4CE.toInt(), 0xFFD9CCC1.toInt()),
        ).apply {
            cornerRadius = dp(18).toFloat()
        }
        previewCard.background = GradientDrawable().apply {
            cornerRadius = dp(14).toFloat()
            setColor(look.card)
        }

        previewScope.setTextColor(look.title)
        previewScope.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f * scale)
        previewScope.visibility = if (appearance.showTitle) View.VISIBLE else View.GONE

        previewSort.setTextColor(look.accent)
        previewSort.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f * scale)
        previewSort.background = GradientDrawable().apply {
            cornerRadius = dp(6).toFloat()
            setColor(look.chip)
        }
        previewSort.visibility = if (appearance.showSort) View.VISIBLE else View.GONE

        previewDate.setTextColor(look.muted)
        previewDate.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f * scale)
        previewDate.visibility = if (appearance.showCount) View.VISIBLE else View.GONE

        previewSettings.imageTintList = ColorStateList.valueOf(look.muted)
        previewSettings.visibility = if (appearance.showSettings) View.VISIBLE else View.GONE
        previewAdd.imageTintList = ColorStateList.valueOf(look.accent)
        previewAdd.visibility = if (appearance.showAdd) View.VISIBLE else View.GONE

        previewDot.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(if (look.dark) 0xFFE8B661.toInt() else 0xFFE0A03A.toInt())
        }
        previewRow.setTextColor(look.text)
        previewRow.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f * scale)
        previewTag.setTextColor(look.accent)
        previewTag.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f * scale)
        previewTag.visibility = if (appearance.showTag) View.VISIBLE else View.GONE
    }

    // ------------------------------------------------------------ 落盘

    /**
     * 节流（不是防抖）：拖动时也要边拖边刷新桌面卡片。
     *
     * 防抖要等手停下来才会刷一次，拖动过程中桌面一动不动，看起来像「滑块没反应」；
     * 这里改成每 [PERSIST_INTERVAL_MS] 最多落盘 + 重画一次，停下后最后一帧也会补上。
     */
    private fun scheduleSave() {
        pending = true
        val wait = (PERSIST_INTERVAL_MS - (SystemClock.uptimeMillis() - lastPersistAt))
            .coerceAtLeast(0L)
        handler.removeCallbacks(save)
        handler.postDelayed(save, wait)
    }

    /** 写偏好 + 重画所有卡片。放后台线程：重建 RemoteViews 要画位图。 */
    private fun persistNow() {
        handler.removeCallbacks(save)
        if (!pending) return
        pending = false
        lastPersistAt = SystemClock.uptimeMillis()
        val context = applicationContext
        val start = synchronized(lock) {
            latest = appearance
            if (working) false else {
                working = true
                true
            }
        }
        if (start) io.execute { drain(context) }
    }

    private fun drain(context: Context) {
        try {
            while (true) {
                val next = synchronized(lock) {
                    val value = latest
                    latest = null
                    value
                } ?: break
                if (WidgetAppearance.store(context, next)) {
                    TodoWidgetProvider.refreshAll(context)
                }
            }
        } finally {
            val again = synchronized(lock) {
                if (latest != null) true else {
                    working = false
                    false
                }
            }
            if (again) io.execute { drain(context) }
        }
    }

    override fun onStop() {
        super.onStop()
        persistNow()
        // 面板离开前台（按了 Home、点开了别的 App、点了上方桌面）就收起来，
        // 不留在后台；改动已经在 onStop 里落盘并刷新了桌面。
        dialog?.dismiss()
    }

    override fun onDestroy() {
        handler.removeCallbacks(save)
        dialog?.setOnDismissListener(null)
        dialog?.dismiss()
        dialog = null
        super.onDestroy()
    }

    // ------------------------------------------------------------ 内部

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).roundToInt()

    private fun faded(color: Int, alpha: Int): Int = (color and 0x00FFFFFF) or (alpha shl 24)

    private fun blend(base: Int, overlay: Int, amount: Float): Int {
        fun channel(shift: Int): Int {
            val from = (base ushr shift) and 0xFF
            val to = (overlay ushr shift) and 0xFF
            return (from + (to - from) * amount).roundToInt().coerceIn(0, 255)
        }
        return (0xFF shl 24) or
            (channel(16) shl 16) or
            (channel(8) shl 8) or
            channel(0)
    }

    private fun hexColor(value: Int): String = "#%06X".format(value and 0x00FFFFFF)

    private abstract class SimpleSeek : SeekBar.OnSeekBarChangeListener {
        override fun onStartTrackingTouch(bar: SeekBar?) = Unit
        override fun onStopTrackingTouch(bar: SeekBar?) = Unit
    }

    companion object {
        /** 字号滑块的步长：85% – 130%，每档 5%。 */
        private const val FONT_STEP = 0.05f
        private const val FONT_STEPS = 9

        /** 面板滚动区的最大高度，按屏幕高度的比例算。 */
        private const val SCROLL_FRACTION = 0.40f

        /** 拖动滑块时落盘 + 刷新桌面卡片的最小间隔（毫秒）。 */
        private const val PERSIST_INTERVAL_MS = 60L

        /** 和 Dart 侧 `_cardPresets` / `_accentPresets` 保持一致。 */
        private val CARD_PRESETS = listOf(
            0xFFFFFFFF.toInt(), 0xFFF5F2EC.toInt(), 0xFFEDF3F0.toInt(), 0xFFF6EEE8.toInt(),
            0xFFEAF0F7.toInt(), 0xFFF3EDF6.toInt(), 0xFF1C2422.toInt(), 0xFF20242A.toInt(),
            0xFF2A211C.toInt(), 0xFF1E2A33.toInt(), 0xFF2B2430.toInt(), 0xFF101010.toInt(),
            0xFF2E8B75.toInt(), 0xFF3A6FB0.toInt(), 0xFF6B5BA8.toInt(), 0xFFB0563A.toInt(),
            0xFF8A8F98.toInt(), 0xFFE0A03A.toInt(),
        )

        private val ACCENT_PRESETS = listOf(
            0xFF2E8B75.toInt(), 0xFF5CC7A8.toInt(), 0xFF3A6FB0.toInt(), 0xFF4F86F7.toInt(),
            0xFF6B5BA8.toInt(), 0xFFB0563A.toInt(), 0xFFD9534F.toInt(), 0xFFE0A03A.toInt(),
            0xFF7A9A3A.toInt(), 0xFF8A8F98.toInt(), 0xFFE8E8E8.toInt(), 0xFF111111.toInt(),
        )

        private val io = Executors.newSingleThreadExecutor()
    }
}
