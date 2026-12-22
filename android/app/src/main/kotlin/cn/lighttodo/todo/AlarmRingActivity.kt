package cn.lighttodo.todo

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 闹钟到点时的全屏界面：锁屏也能亮屏盖在上面，一个大大的「关闭闹钟」按钮。
 *
 * 铃声由闹钟通知（通道 todo_alarm_v2 + FLAG_INSISTENT）播放，这里只负责界面和
 * 关闭动作：点按钮撤掉通知并结束本页；划掉通知同样会停。
 * 界面全部代码搭建，不依赖 XML 布局和主题，锁屏深色背景下可读性稳定。
 */
class AlarmRingActivity : Activity() {

    private var alarmId = 0
    private lateinit var titleView: TextView
    private lateinit var bodyView: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        showOverLockScreen()
        buildUi()
        bindIntent(intent)
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        bindIntent(intent)
    }

    private fun showOverLockScreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()

    private fun buildUi() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#121212"))
            setPadding(dp(28), dp(48), dp(28), dp(48))
        }

        val timeView = TextView(this).apply {
            text = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date())
            setTextColor(Color.parseColor("#CCFFFFFF"))
            textSize = 22f
            gravity = Gravity.CENTER
        }
        root.addView(timeView)

        val alarmIcon = TextView(this).apply {
            text = "\u23F0"
            textSize = 56f
            gravity = Gravity.CENTER
            setPadding(0, dp(24), 0, dp(8))
        }
        root.addView(alarmIcon)

        titleView = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 26f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            maxLines = 3
        }
        root.addView(titleView)

        bodyView = TextView(this).apply {
            setTextColor(Color.parseColor("#B3FFFFFF"))
            textSize = 15f
            gravity = Gravity.CENTER
            setPadding(0, dp(12), 0, dp(8))
        }
        root.addView(bodyView)

        val hint = TextView(this).apply {
            text = "关闭闹钟后本次提醒结束"
            setTextColor(Color.parseColor("#80FFFFFF"))
            textSize = 13f
            gravity = Gravity.CENTER
            setPadding(0, dp(8), 0, dp(28))
        }
        root.addView(hint)

        val close = TextView(this).apply {
            text = "关闭闹钟"
            setTextColor(Color.WHITE)
            textSize = 20f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(28).toFloat()
                setColor(Color.parseColor("#E53935"))
            }
            setPadding(dp(48), dp(16), dp(48), dp(16))
            isClickable = true
            isFocusable = true
            setOnClickListener { dismissAlarm() }
        }
        root.addView(
            close,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        setContentView(root)
    }

    private fun bindIntent(intent: android.content.Intent?) {
        // 正常情况下 extra 带着闹钟 id；个别 ROM 从系统侧拉起时可能丢掉 extra，
        // 拿不到就回退到正在响铃的那条记录（由 TaskAlarm.ring() 刚写入）。
        val extraId = intent?.getIntExtra(TaskAlarm.EXTRA_ID, 0) ?: 0
        val active = TaskAlarm.currentRinging(this)
        val id = if (extraId != 0) extraId else active?.first ?: 0
        if (id == 0) {
            // 不是带着闹钟 id 进来的（理论上不会发生），不占着屏幕
            finish()
            return
        }
        alarmId = id
        val title = intent?.getStringExtra(TaskAlarm.EXTRA_TITLE)
            ?.takeIf { it.isNotBlank() }
            ?: active?.second?.takeIf { it.isNotBlank() }
            ?: "闹钟提醒"
        titleView.text = title
        val body = intent?.getStringExtra(TaskAlarm.EXTRA_BODY)
            ?.takeIf { it.isNotBlank() }
            ?: active?.third.orEmpty()
        bodyView.text = body
        bodyView.visibility = if (body.isBlank()) TextView.GONE else TextView.VISIBLE
    }

    private fun dismissAlarm() {
        TaskAlarm.cancel(this, alarmId)
        finish()
    }

    override fun onBackPressed() {
        // 返回键不关闹钟，避免误触把还在响的提醒藏掉；必须点「关闭闹钟」或划掉通知。
        // 不调 super：留在本页，用户随时能看到并点关闭。
    }
}
