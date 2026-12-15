package cn.lighttodo.todo

import android.app.Activity
import android.app.AlertDialog
import android.app.Dialog
import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.drawable.GradientDrawable
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.CompoundButton
import android.widget.EditText
import android.widget.TextView
import org.json.JSONObject

/**
 * 桌面小组件的**外观**设置（卡片颜色、透明度、字号、显示哪几块、弹窗配色）。
 *
 * 和「这张卡片显示哪个清单」不一样：范围（[TodoWidgetData.Scope]）是**每张卡片
 * 各选各的**，外观是**全局一份** —— 桌面上放三张卡片时，它们的底色、字号、
 * 显示内容都一致，改一次全部跟着变。这样设置页里只有一组开关，不用先选
 * 「要调哪张卡片」，也避免用户以为某个开关失灵（其实改的是另一张）。
 *
 * 存在和小组件数据同一个 SharedPreferences（`todo_widget`）里，因为
 * **App 没启动时小组件也要按这套外观画**：开机、系统定时刷新、桌面一直放着，
 * 这些时机 Dart 进程不存在，外观不能只存在 Flutter 那边。
 *
 * 存成一个 JSON 字符串而不是十几个独立 key：以后加字段时旧数据照样能读
 * （缺的字段取默认值），不用为每个新开关写一次迁移。
 */
data class WidgetAppearance(
    /** 卡片底色；null = 跟随系统深浅（浅色白卡 / 深色墨绿卡）。 */
    val cardColor: Int? = null,
    /** 底色不透明度，百分比 35–100。只影响背景，不影响文字。 */
    val opacity: Int = 100,
    /** 强调色（清单胶囊文字、排序胶囊、＋号）；null = 品牌绿（随深浅提亮）。 */
    val accent: Int? = null,
    /** 字号倍率 0.85–1.30，行高跟着一起放大。 */
    val fontScale: Float = 1f,
    /** 左上角清单名（也是切换清单的入口）。 */
    val showTitle: Boolean = true,
    /** 排序胶囊（点一下换一种排序）。 */
    val showSort: Boolean = true,
    /** 日期 / 条数那一行。 */
    val showCount: Boolean = true,
    /** 右上角「＋」新建按钮。 */
    val showAdd: Boolean = true,
    /** 上角「齿轮」设置按钮：点一下打开 App 里「桌面小组件」那一页。 */
    val showSettings: Boolean = true,
    /** 每行末尾的「逾期 / 今天 / 日期」标签。 */
    val showTag: Boolean = true,
    /** 列表为空时的那句提示（也是点一下新建的入口）。 */
    val showMessage: Boolean = true,
    /** 点开小组件后的弹窗是否跟随卡片配色。 */
    val popupFollow: Boolean = true,
    /** 弹窗背景；[popupFollow] 为 false 时才用。 */
    val popupBg: Int? = null,
    /** 弹窗强调色（按钮、单选、输入框光标）；[popupFollow] 为 false 时才用。 */
    val popupAccent: Int? = null,
) {

    /** 收进可用区间：滑块的浮点误差不该画出「几乎看不见」的卡片。 */
    fun sanitized(): WidgetAppearance = copy(
        opacity = opacity.coerceIn(MIN_OPACITY, 100),
        fontScale = fontScale.coerceIn(MIN_FONT, MAX_FONT),
    )

    /**
     * 拼成刷新指纹的一部分。
     *
     * 外观一变，桌面上那张卡片的每个文字颜色、字号、圆角位图都要重画，
     * 所以它必须参与 [TodoWidgetRenderer.update] 的签名比较，否则「改了
     * 不透明度却没反应」——除非再随便改一条待办。
     */
    fun signature(): String = listOf(
        cardColor, opacity, accent, fontScale, showTitle, showSort, showCount,
        showAdd, showSettings, showTag, showMessage, popupFollow, popupBg,
        popupAccent,
    ).joinToString(",")

    fun toMap(): Map<String, Any?> = mapOf(
        "cardColor" to cardColor,
        "opacity" to opacity,
        "accent" to accent,
        "fontScale" to fontScale.toDouble(),
        "showTitle" to showTitle,
        "showSort" to showSort,
        "showCount" to showCount,
        "showAdd" to showAdd,
        "showSettings" to showSettings,
        "showTag" to showTag,
        "showMessage" to showMessage,
        "popupFollow" to popupFollow,
        "popupBg" to popupBg,
        "popupAccent" to popupAccent,
    )

    companion object {
        /** 低于这个值，桌面壁纸会透到字上，读不清了。 */
        const val MIN_OPACITY = 35

        const val MIN_FONT = 0.85f
        const val MAX_FONT = 1.30f

        val DEFAULT = WidgetAppearance()

        private const val KEY = "appearance"

        fun of(context: Context): WidgetAppearance {
            val raw = TodoWidgetData.prefs(context).getString(KEY, null) ?: return DEFAULT
            return runCatching { parse(JSONObject(raw)) }.getOrDefault(DEFAULT)
        }

        fun parse(json: JSONObject): WidgetAppearance = DEFAULT.copy(
            cardColor = json.optColor("cardColor"),
            opacity = json.optInt("opacity", DEFAULT.opacity),
            accent = json.optColor("accent"),
            fontScale = json.optDouble("fontScale", 1.0).toFloat(),
            showTitle = json.optBoolean("showTitle", true),
            showSort = json.optBoolean("showSort", true),
            showCount = json.optBoolean("showCount", true),
            showAdd = json.optBoolean("showAdd", true),
            showSettings = json.optBoolean("showSettings", true),
            showTag = json.optBoolean("showTag", true),
            showMessage = json.optBoolean("showMessage", true),
            popupFollow = json.optBoolean("popupFollow", true),
            popupBg = json.optColor("popupBg"),
            popupAccent = json.optColor("popupAccent"),
        ).sanitized()

        /** 写进偏好；返回是否真的和之前不一样（调用方据此决定要不要重画）。 */
        fun store(context: Context, appearance: WidgetAppearance): Boolean {
            val clean = appearance.sanitized()
            val changed = clean != of(context)
            val json = JSONObject().apply {
                putNullable("cardColor", clean.cardColor)
                put("opacity", clean.opacity)
                putNullable("accent", clean.accent)
                put("fontScale", clean.fontScale.toDouble())
                put("showTitle", clean.showTitle)
                put("showSort", clean.showSort)
                put("showCount", clean.showCount)
                put("showAdd", clean.showAdd)
                put("showSettings", clean.showSettings)
                put("showTag", clean.showTag)
                put("showMessage", clean.showMessage)
                put("popupFollow", clean.popupFollow)
                putNullable("popupBg", clean.popupBg)
                putNullable("popupAccent", clean.popupAccent)
            }
            TodoWidgetData.prefs(context).edit().putString(KEY, json.toString()).apply()
            return changed
        }

        /** Dart 侧传上来的 Map（通道参数）；认不出来的字段一律取默认值。 */
        fun fromMap(raw: Map<*, *>?): WidgetAppearance {
            if (raw == null) return DEFAULT
            fun bool(key: String, fallback: Boolean): Boolean = raw[key] as? Boolean ?: fallback
            fun color(key: String): Int? = (raw[key] as? Number)?.toInt()
            fun number(key: String): Double? = (raw[key] as? Number)?.toDouble()
            return DEFAULT.copy(
                cardColor = color("cardColor"),
                opacity = number("opacity")?.toInt() ?: DEFAULT.opacity,
                accent = color("accent"),
                fontScale = number("fontScale")?.toFloat() ?: DEFAULT.fontScale,
                showTitle = bool("showTitle", true),
                showSort = bool("showSort", true),
                showCount = bool("showCount", true),
                showAdd = bool("showAdd", true),
                showSettings = bool("showSettings", true),
                showTag = bool("showTag", true),
                showMessage = bool("showMessage", true),
                popupFollow = bool("popupFollow", true),
                popupBg = color("popupBg"),
                popupAccent = color("popupAccent"),
            ).sanitized()
        }

        private fun JSONObject.putNullable(key: String, value: Int?) {
            put(key, if (value == null) JSONObject.NULL else value)
        }

        private fun JSONObject.optColor(key: String): Int? =
            if (has(key) && !isNull(key)) getInt(key) else null
    }
}

/**
 * 一次渲染用到的具体颜色。
 *
 * 配置里「跟随系统」的东西（卡片色、强调色）在每次刷新时才解析成真实颜色：
 * 用户切了深色模式、换了壁纸，桌面下一次定时刷新就会跟上，不用重新选一遍。
 *
 * 自定义了卡片色时，文字颜色不再跟随系统深浅，而是**按卡片自身的亮度**挑：
 * 给一个浅粉底配上深色模式的浅字，等于什么都看不见。
 */
class WidgetLook(
    /** 已按不透明度压过 alpha 的卡片底色。 */
    val card: Int,
    /** 不含 alpha 的卡片底色：弹窗要铺成不透明，亮度判断也用它。 */
    val cardOpaque: Int,
    val title: Int,
    val text: Int,
    val muted: Int,
    val accent: Int,
    /** 排序胶囊底色（强调色再淡一点）。 */
    val chip: Int,
    val overdue: Int,
    val dark: Boolean,
) {
    companion object {
        private const val LIGHT_BG = 0xFFFFFFFF.toInt()
        private const val DARK_BG = 0xFF1C2422.toInt()

        private const val LIGHT_TITLE = 0xFF1B2B26.toInt()
        private const val DARK_TITLE = 0xFFEDF3F0.toInt()
        private const val LIGHT_TEXT = 0xFF263A34.toInt()
        private const val DARK_TEXT = 0xFFDCE6E2.toInt()
        private const val LIGHT_MUTED = 0xFF8A9A94.toInt()
        private const val DARK_MUTED = 0xFF93A49E.toInt()
        private const val LIGHT_ACCENT = 0xFF2E8B75.toInt()
        private const val DARK_ACCENT = 0xFF5CC7A8.toInt()
        private const val LIGHT_OVERDUE = 0xFFD9534F.toInt()
        private const val DARK_OVERDUE = 0xFFF08A85.toInt()

        fun of(context: Context, appearance: WidgetAppearance): WidgetLook {
            val night = (context.resources.configuration.uiMode and
                Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
            val base = appearance.cardColor ?: if (night) DARK_BG else LIGHT_BG
            val opaque = base or 0xFF000000.toInt()
            val dark = isDark(opaque)
            val accent = appearance.accent ?: if (dark) DARK_ACCENT else LIGHT_ACCENT
            // 胶囊底色：浅色卡上用 12% 的强调色，深色卡上要更亮一档才看得见轮廓。
            val chipAlpha = if (dark) 0x33 else 0x1F
            val alpha = appearance.opacity.coerceIn(WidgetAppearance.MIN_OPACITY, 100) * 255 / 100
            return WidgetLook(
                card = (opaque and 0x00FFFFFF) or (alpha shl 24),
                cardOpaque = opaque,
                title = if (dark) DARK_TITLE else LIGHT_TITLE,
                text = if (dark) DARK_TEXT else LIGHT_TEXT,
                muted = if (dark) DARK_MUTED else LIGHT_MUTED,
                accent = accent or 0xFF000000.toInt(),
                chip = (accent and 0x00FFFFFF) or (chipAlpha shl 24),
                overdue = if (dark) DARK_OVERDUE else LIGHT_OVERDUE,
                dark = dark,
            )
        }

        /**
         * 底色算不算「深」。
         *
         * 门槛 0.45（WCAG 相对亮度的中点附近）比 0.5 略低：中灰（#808080 附近）
         * 归到「深底浅字」那一边更好读，浅灰底则稳定走深字。
         * 自己算而不用 `Color.luminance`：那个 API 24 才有，不必为它加版本判断。
         */
        fun isDark(color: Int): Boolean {
            fun channel(value: Int): Float {
                val c = (value and 0xFF) / 255f
                return if (c <= 0.03928f) c / 12.92f
                else Math.pow(((c + 0.055) / 1.055).toDouble(), 2.4).toFloat()
            }
            val luminance = 0.2126f * channel(color shr 16) +
                0.7152f * channel(color shr 8) +
                0.0722f * channel(color)
            return luminance < 0.45f
        }
    }
}

/** 从桌面点开的小弹窗（改期、选清单、记笔记）的配色。 */
class PopupLook(
    val background: Int,
    val title: Int,
    val text: Int,
    val muted: Int,
    val accent: Int,
    val dark: Boolean,
) {
    companion object {
        fun of(context: Context, appearance: WidgetAppearance): PopupLook {
            val look = WidgetLook.of(context, appearance)
            // 弹窗不能半透明：底下是桌面壁纸和别的图标，字会跟背景搅在一起。
            val background = if (appearance.popupFollow) {
                look.cardOpaque
            } else {
                (appearance.popupBg ?: look.cardOpaque) or 0xFF000000.toInt()
            }
            val dark = WidgetLook.isDark(background)
            val accent = when {
                appearance.popupFollow -> look.accent
                appearance.popupAccent != null -> appearance.popupAccent or 0xFF000000.toInt()
                appearance.accent != null -> appearance.accent or 0xFF000000.toInt()
                else -> if (dark) 0xFF5CC7A8.toInt() else 0xFF2E8B75.toInt()
            }
            val title = if (dark) 0xFFEDF3F0.toInt() else 0xFF1B2B26.toInt()
            val text = when {
                dark -> 0xFFDCE6E2.toInt()
                else -> 0xFF263A34.toInt()
            }
            val muted = if (dark) 0x99DCE6E2.toInt() else 0x998A9A94.toInt()
            return PopupLook(background, title, text, muted, accent, dark)
        }
    }
}

/**
 * 桌面弹窗（改期、选清单、编辑待办）的配色实现。
 *
 * 弹窗是普通 `AlertDialog`，跑在 App 进程里，所以不像卡片那样只能用位图：
 * 换窗口背景 drawable、遍历控件上色都行。这里统一做三件事：
 * 1. 按外观选浅色 / 深色主题基座（决定系统控件的默认笔画）；
 * 2. 窗口背景换成用户选的底色 + 圆角；
 * 3. 递归把文字、按钮、单选、输入框的着色改成弹窗那一套。
 *
 * 第 3 步放在 `post` 里：`decorView` 的子 View（尤其是列表项）要等这轮布局
 * 结束才存在，`show()` 刚返回时遍历会漏掉它们。
 */
object WidgetPopup {

    /**
     * 标记「这块自己上色，别参与统一着色」。
     *
     * 设置面板顶部的迷你卡片和两排色板都由 [WidgetSettingsActivity] 按卡片 /
     * 弹窗配色逐项刷新：被 [tint] 统一刷成弹窗文字色的话，预览永远是灰的、
     * 色板也看不出哪一格是当前颜色。
     */
    const val TAG_SELF_PAINTED = "self-painted"

    /** 文字用强调色（「保存」「完成」）；[TAG_MUTED] 用次要色。 */
    const val TAG_ACCENT = "accent"
    const val TAG_MUTED = "muted"
    const val TAG_TITLE = "title"

    /** 分段选项外面那层圆角容器：底色要跟着弹窗的强调色换。 */
    const val TAG_SEGMENT = "segment"

    fun builder(activity: Activity): AlertDialog.Builder {
        val look = PopupLook.of(activity, WidgetAppearance.of(activity))
        return AlertDialog.Builder(
            activity,
            if (look.dark) R.style.WidgetDialogDark else R.style.WidgetDialogLight,
        )
    }

    /** 弹窗和小组件的设置面板共用同一套配色（面板本身也是 [Dialog]）。 */
    fun style(dialog: Dialog) {        val context = dialog.context
        val look = PopupLook.of(context, WidgetAppearance.of(context))
        dialog.window?.setBackgroundDrawable(
            GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                setColor(look.background)
                cornerRadius = 20f * context.resources.displayMetrics.density
            },
        )
        val decor = dialog.window?.decorView ?: return
        // 立刻一次（标题、按钮已经有了），稍后再一次（列表项、输入框这时才挂上）。
        decor.post { tint(decor, look) }
        decor.postDelayed({ tint(decor, look) }, 120)
    }

    /**
     * 去掉 AlertDialog 给自定义内容包的内边距。
     *
     * 自定义 view 会被塞进「customPanel → ScrollView → contentPanel」三层里，
     * 左右各带一圈系统留白（Material 主题下约 24dp）。这里从 decor 往下把
     * 系统容器的 padding 清掉，**碰到 [content]（我们自己的布局）就停** ——
     * 布局内的 22dp 留白、按钮热区都得原样保留，否则一行文字按钮会点不着。
     */
    fun flush(dialog: AlertDialog, content: View) {
        val root = dialog.window?.decorView ?: return
        fun walk(view: View) {
            if (view === content) return
            if (view is ViewGroup) {
                view.setPadding(0, 0, 0, 0)
                for (index in 0 until view.childCount) walk(view.getChildAt(index))
            }
        }
        walk(root)
    }

    private fun tint(view: View, look: PopupLook) {
        // 迷你预览整棵子树自己上色，别参与统一着色。
        if (view.tag == TAG_SELF_PAINTED) return
        when (view) {
            is EditText -> {
                view.setTextColor(look.text)
                view.setHintTextColor(look.muted)
                // 只有系统自带的下划线背景才需要 tint；自定义背景（@null 或 shape）
                // 设了 backgroundTint 会把整块填成强调色。
                if (view.background == null) {
                    view.backgroundTintList = ColorStateList.valueOf(look.accent)
                }
            }
            // RadioButton / CheckBox：文字跟着走，选中格的底色和文字都用强调色。
            is CompoundButton -> {
                view.setTextColor(choiceText(look))
                view.buttonTintList = ColorStateList.valueOf(look.accent)
                if (view.background != null) view.backgroundTintList = choiceBackground(look)
            }
            is Button -> view.setTextColor(look.accent)
            is TextView -> view.setTextColor(
                when (view.tag) {
                    TAG_ACCENT -> look.accent
                    TAG_MUTED -> look.muted
                    TAG_TITLE -> look.title
                    else -> look.text
                },
            )
            is ViewGroup -> {
                // 分段选项外面那层：浅强调色圆角，深色弹窗上要更亮一档才看得出边界。
                if (view.tag == TAG_SEGMENT) {
                    view.background = GradientDrawable().apply {
                        cornerRadius = 12f * view.resources.displayMetrics.density
                        setColor(faded(look.accent, if (look.dark) 0x24 else 0x16))
                    }
                }
                for (index in 0 until view.childCount) {
                    tint(view.getChildAt(index), look)
                }
            }
        }
    }

    /** 把颜色换成指定 alpha 的半透明版本。 */
    private fun faded(color: Int, alpha: Int): Int = (color and 0x00FFFFFF) or (alpha shl 24)

    /** 选中 = 强调色，未选中 = 正文/次要正文色；和 values/color/widget_choice_text 同构。 */
    private fun choiceText(look: PopupLook): ColorStateList = ColorStateList(
        arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()),
        intArrayOf(look.accent, look.text),
    )

    /** 选中格铺一层浅强调色，其余透明。 */
    private fun choiceBackground(look: PopupLook): ColorStateList = ColorStateList(
        arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()),
        intArrayOf((look.accent and 0x00FFFFFF) or (0x38 shl 24), 0),
    )
}
