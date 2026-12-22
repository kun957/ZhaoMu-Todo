package cn.lighttodo.todo

import android.annotation.TargetApi
import android.app.Activity
import android.app.NotificationManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

/**
 * 宿主 Activity。
 *
 * 除了 Flutter 默认行为，这里只做一件事：读写公共「文档/朝暮Todo」目录。
 * 应用私有目录 /data/data/<包名>/ 在卸载时会被系统删掉，公共文档目录不会，
 * 所以自动备份固定往那里写一份，重装后能找回来。
 *
 * 两条写入通道，优先用第一条：
 *
 * 1. **SAF 目录授权（推荐，用户授权过才可用）**：用户通过系统选择器把
 *    「文档」目录授权给本 App，之后用 `DocumentsContract` 直接读写整个
 *    「朝暮Todo」文件夹。好处是**能删掉旧文件** —— 不会像 MediaStore 那样
 *    每次重装都堆出一个 `qingdan-autosave (1).json`。
 * 2. **MediaStore.Files（未授权时的兜底）**：不需要任何权限，但受系统限制，
 *    卸载重装后归属包名会被清空，新安装既读不回、也删不掉旧文件。
 *
 * 对应 Dart 侧：lib/data/public_backup_exporter.dart
 */
class MainActivity : FlutterActivity() {

    /** 等待系统选择器回传结果的回调；为空表示没有进行中的选择。 */
    private var pendingPick: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDocuments" ->
                        saveToDocuments(
                            call.argument<Map<*, *>>("files"),
                            call.argument<String>("subdir"),
                            result,
                        )

                    "readFromDocuments" ->
                        result.success(
                            readFromDocuments(
                                call.argument<String>("name"),
                                call.argument<String>("subdir"),
                            ),
                        )

                    // 笔记图片旁挂在「朝暮Todo[/子目录]/attachments」下：
                    // 手动备份拷整个目录、卸载重装后恢复图片都靠这组方法。
                    // 子目录按「空间」区分，两个人的图片各放各的。
                    "listAttachments" ->
                        result.success(listAttachments(call.argument<String>("subdir")))

                    "writeAttachments" ->
                        writeAttachments(
                            call.argument<Map<*, *>>("files"),
                            call.argument<String>("subdir"),
                            result,
                        )

                    "deleteAttachments" ->
                        deleteAttachments(
                            call.argument<List<*>>("names"),
                            call.argument<String>("subdir"),
                            result,
                        )

                    "readAttachment" ->
                        result.success(
                            readAttachment(
                                call.argument<String>("name"),
                                call.argument<String>("subdir"),
                            ),
                        )

                    // 收款码「长按 → 保存到相册」，落到 Pictures/朝暮Todo。
                    "saveImageToPictures" ->
                        saveImageToPictures(
                            call.argument<ByteArray>("bytes"),
                            call.argument<String>("name"),
                            result,
                        )

                    // 目录授权：让用户把「文档」（或其中的「朝暮Todo」）交给 App 管。
                    "pickBackupFolder" -> pickBackupFolder(result)

                    "hasFolderAccess" -> result.success(savedTreeUri() != null)

                    "releaseFolderAccess" -> {
                        clearTreeUri()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }

        // 桌面小组件。
        //
        // 数据本身不从这里过：小组件在 App 没启动时也要能画，所以它直接读
        // 本地 SQLite（见 TodoWidgetData）。这个通道只做这几件事：
        // 告诉它「当前空间用哪个库」「列表按哪种方式排」、触发刷新、请求把
        // 小组件钉到桌面，以及把用户在桌面上点的任务 / 选的排序带进 App。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WIDGET_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // 切换空间 = 换了一个库文件，小组件必须跟着换。
                    "setDatabase" -> {
                        TodoWidgetData.setDbName(
                            this,
                            call.argument<String>("name").orEmpty(),
                        )
                        result.success(true)
                    }

                    "refreshWidgets" -> {
                        TodoWidgetProvider.refreshAll(this)
                        result.success(true)
                    }

                    "canPinWidget" -> result.success(canPinWidget())

                    "requestPinWidget" -> result.success(requestPinWidget())

                    // 只有完成的任务要补重复实例，其余桌面改动只通知 drift 重读。
                    "takeWidgetChanges" -> result.success(
                        TodoWidgetData.takeChanges(this, call.argument<String>("name").orEmpty()),
                    )

                    // 排序方式全局一份：App 里改了推过来，桌面按这个顺序排。
                    // 变了才重画，没变就当无事发生（Dart 侧每次启动都会推一次）。
                    "setSortMode" -> {
                        val changed = TodoWidgetData.setSortMode(
                            this,
                            call.argument<String>("mode").orEmpty(),
                        )
                        if (changed) TodoWidgetProvider.refreshAll(this)
                        result.success(changed)
                    }

                    // 按标签分组开关和分组显示顺序：和 App 列表保持一致。
                    "setGroupMode" -> {
                        val changed = TodoWidgetData.setGroupMode(
                            this,
                            call.argument<String>("mode").orEmpty(),
                        )
                        if (changed) TodoWidgetProvider.refreshAll(this)
                        result.success(changed)
                    }

                    "setTagOrder" -> {
                        val order = call.argument<List<*>>("order")
                            ?.mapNotNull { it as? String }
                            .orEmpty()
                        val changed = TodoWidgetData.setTagOrder(this, order)
                        if (changed) TodoWidgetProvider.refreshAll(this)
                        result.success(changed)
                    }

                    // 在桌面上点了排序按钮：把选好的那种带回去，App 回到前台时
                    // 在自己的列表上也切过去。取一次就清掉。
                    "takeSortMode" ->
                        result.success(TodoWidgetData.takePendingSortMode(this))

                    // 冷启动时 intent 里带的任务 id。取一次就清掉。
                    "takeLaunchTaskId" -> {
                        val id = pendingWidgetTaskId
                        pendingWidgetTaskId = null
                        result.success(id)
                    }

                    // 卡片上点了齿轮：让 Dart 把外观设置页推到最前面。取一次就清。
                    "takeLaunchSettings" -> {
                        val wanted = pendingWidgetSettings
                        pendingWidgetSettings = false
                        result.success(wanted)
                    }

                    // 外观设置：读出来给 Flutter 的设置页显示，写回去之后桌面上
                    // 所有卡片立刻重画（颜色、字号、显示内容都变了）。
                    "getWidgetAppearance" ->
                        result.success(WidgetAppearance.of(this).toMap())

                    "setWidgetAppearance" -> {
                        val changed = WidgetAppearance.store(
                            this,
                            WidgetAppearance.fromMap(call.arguments as? Map<*, *>),
                        )
                        if (changed) TodoWidgetProvider.refreshAll(this)
                        result.success(changed)
                    }

                    else -> result.notImplemented()
                }
            }

        // 冷启动（App 没在跑）时，intent 里可能已经带着「要看哪条任务」。
        readWidgetTask(intent)
        // 也可能是点了卡片上的齿轮：进 App 后直接打开外观设置页。
        readWidgetSettings(intent)

        // App 级操作：打开链接、拉起微信扫码、安装更新包。
        //
        // 为什么不引 url_launcher：需求就这一条，多背一个原生依赖不划算；
        // 而且个别定制 ROM 没有默认浏览器时插件会抛异常，这里直接调 Intent
        // 能干净地兜回 false，让 Dart 侧提示用户手动复制链接。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> result.success(openUrl(call.argument<String>("url")))
                    "openWechatScan" -> result.success(openWechatScanner())
                    "installApk" -> result.success(installApk(call.argument<String>("path")))
                    "canInstallPackages" -> result.success(canInstallPackages())
                    "openInstallPermissionSettings" ->
                        result.success(openInstallPermissionSettings())
                    // 更新下载的后台通知：下载在 Dart 跑，服务只挂进度条通知。
                    "updateNotifyStart" -> {
                        UpdateDownloadService.start(this, call.argument<String>("version"))
                        result.success(null)
                    }
                    "updateNotifyProgress" -> {
                        UpdateDownloadService.progress(
                            this,
                            call.argument<Number>("received")?.toLong() ?: 0L,
                            call.argument<Number>("total")?.toLong() ?: 0L,
                        )
                        result.success(null)
                    }
                    "updateNotifyComplete" -> {
                        UpdateDownloadService.complete(
                            this,
                            call.argument<String>("path"),
                            call.argument<String>("version"),
                        )
                        result.success(null)
                    }
                    "updateNotifyFail" -> {
                        UpdateDownloadService.fail(
                            this,
                            call.argument<String>("message"),
                            call.argument<String>("version"),
                        )
                        result.success(null)
                    }
                    "updateNotifyStop" -> {
                        UpdateDownloadService.stop(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // 闹钟式提醒（待办 + 番茄专注）：原生 AlarmManager + 全屏闹钟界面（见 TaskAlarm）。
        // Dart 侧在 lib/core/notification_service.dart，只有 Android 的「闹钟」
        // 方式和番茄专注到点走这里，普通通知栏提醒仍走 flutter_local_notifications。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ALARM_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scheduleAlarm" -> {
                        val id = call.argument<Int>("id") ?: 0
                        val whenMs = call.argument<Number>("when")?.toLong() ?: 0L
                        val title = call.argument<String>("title").orEmpty()
                        val body = call.argument<String>("body").orEmpty()
                        result.success(TaskAlarm.schedule(this, id, whenMs, title, body))
                    }
                    "cancelAlarm" -> {
                        val id = call.argument<Int>("id") ?: 0
                        TaskAlarm.cancel(this, id)
                        result.success(null)
                    }
                    // 番茄专注的到点提醒走同一套系统闹钟（独立 id，锁屏全屏弹出）
                    "scheduleFocusAlarm" -> {
                        val whenMs = call.argument<Number>("when")?.toLong() ?: 0L
                        val title = call.argument<String>("title").orEmpty()
                        val body = call.argument<String>("body").orEmpty()
                        result.success(TaskAlarm.scheduleFocus(this, whenMs, title, body))
                    }
                    "cancelFocusAlarm" -> {
                        TaskAlarm.cancelFocus(this)
                        result.success(null)
                    }
                    "canUseFullScreenIntent" -> result.success(canUseFullScreenIntent())
                    "openFullScreenIntentSettings" ->
                        result.success(openFullScreenIntentSettings())
                    "getFocusRingInDnd" -> result.success(TaskAlarm.focusRingInDnd(this))
                    "setFocusRingInDnd" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        TaskAlarm.setFocusRingInDnd(this, enabled)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Android 14+ 全屏通知默认拒绝，这里查当前是否放行（低版本恒为 true）。 */
    private fun canUseFullScreenIntent(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            getSystemService(NotificationManager::class.java)?.canUseFullScreenIntent() ?: true
        } else {
            true
        }

    /**
     * 跳到「允许全屏通知」开关页（Android 14+）。国产 ROM 上这个页面如果没人接，
     * 退到应用详情页，用户仍能从权限/通知入口找到开关。
     */
    private fun openFullScreenIntentSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return false
        val candidates = listOf(
            Intent(
                Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                Uri.parse("package:$packageName"),
            ),
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName"),
            ),
        )
        for (candidate in candidates) {
            try {
                startActivity(candidate.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (e: Exception) {
                // 这个 ROM 没这个页面，试下一个
            }
        }
        return false
    }

    /**
     * 桌面小组件点某条待办进来时带的任务 id，等 Flutter 侧起来后主动来取。
     *
     * 为什么不用「原生主动推给 Dart」：冷启动时 Dart 的 methodChannel 处理器
     * 还没注册，推过去会直接丢掉。改成 Dart 启动后主动 take，时序上不会丢。
     */
    private var pendingWidgetTaskId: String? = null

    /**
     * 卡片上点了齿轮：Dart 起来后要把外观设置页推到最前面。
     *
     * 和任务 id 一样是「取一次就清」——从设置页返回桌面、再随便切回 App，
     * 不该又弹一次设置页。
     */
    private var pendingWidgetSettings = false

    /** app 已在后台时点小组件：activity 是 singleTop，走这里而不是重建。 */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        readWidgetTask(intent)
        readWidgetSettings(intent)
        setIntent(intent)
    }

    /** 从 intent 里取出小组件带来的任务 id，取完就清掉标记。 */
    private fun readWidgetTask(intent: Intent?) {        val source = intent ?: return
        val taskId = source.getStringExtra(EXTRA_WIDGET_TASK_ID)?.trim().orEmpty()
        if (taskId.isEmpty()) return
        pendingWidgetTaskId = taskId
        // 清掉 extra：同一份 intent 被复用（比如从后台恢复）时不该重复跳转。
        source.removeExtra(EXTRA_WIDGET_TASK_ID)
    }

    /** 卡片上的齿轮点进来时会带 `EXTRA_WIDGET_SETTINGS`，同样取完就清。 */
    private fun readWidgetSettings(intent: Intent?) {
        val source = intent ?: return
        if (!source.getBooleanExtra(EXTRA_WIDGET_SETTINGS, false)) return
        pendingWidgetSettings = true
        source.removeExtra(EXTRA_WIDGET_SETTINGS)
    }

    /**
     * 用系统浏览器打开一个链接（更新下载页）。
     *
     * 只接受 http/https：Dart 侧已经校验过一次，这里再挡一道，避免通道被
     * 别的调用方塞进 `file://` 之类的东西唤起奇怪的应用。
     *
     * 返回 false 表示没打开（没有浏览器 / 系统拦了），Dart 会提示用户手动复制。
     */
    private fun openUrl(raw: String?): Boolean {
        val text = raw?.trim().orEmpty()
        if (!text.startsWith("https://") && !text.startsWith("http://")) return false
        return try {
            startActivity(
                Intent(Intent.ACTION_VIEW, Uri.parse(text)).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
            )
            true
        } catch (e: Exception) {
            false
        }
    }

    /**
     * 把已下载好的 APK 交给系统安装器。
     *
     * Android 8.0 起应用不能自己装包：任何安装都必须过系统那个「是否安装」
     * 弹框，由用户确认一次。这是系统安全设计，root / 系统签名之外绕不过去。
     * 能做的是把「去浏览器下载 → 在文件管理器里找安装包」这两步省掉：
     * 用 FileProvider 把私有目录里的文件授权给安装器，用户只需点「安装」。
     *
     * 返回：
     * - `installed`：已拉起安装器（用户随后会看到系统弹框）
     * - `need_permission`：还没允许「安装未知应用」，Dart 侧要引导去开
     * - `no_file`：文件不存在或大小为 0（下载没写完）
     * - `no_installer`：设备上没有能处理 APK 的安装器（极少数定制 ROM）
     */
    private fun installApk(raw: String?): String {
        val file = File(raw?.trim().orEmpty())
        if (!file.isFile || file.length() <= 0L) return "no_file"
        if (!canInstallPackages()) return "need_permission"
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            startActivity(
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    // 少了这个标志，安装器读不到 content:// 指向的文件，
                    // 表现是弹框里显示「解析安装包出现问题」
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
            )
            "installed"
        } catch (e: Exception) {
            "no_installer"
        }
    }

    /** 现在是否允许安装来自本应用的未知来源安装包。 */
    private fun canInstallPackages(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            packageManager.canRequestPackageInstalls()
        } else {
            // 8.0 之前是全局「未知来源」开关，没有按应用区分的查询接口，
            // 直接交给安装器，系统会自己拦。
            true
        }

    /**
     * 跳到「允许安装未知应用」的开关页，并直接定位到本应用。
     *
     * 国产 ROM 上这个页面的实现五花八门，带 package 参数的 Intent 有时没有
     * 应用接手。逐级退到「未知来源总开关」和「安全设置」，至少让用户能自己
     * 找到，而不是点了没反应。
     */
    private fun openInstallPermissionSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val candidates = listOf(
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            ),
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES),
            Intent(Settings.ACTION_SECURITY_SETTINGS),
        )
        for (candidate in candidates) {
            try {
                startActivity(candidate.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (e: Exception) {
                // 这个 ROM 没这个页面，试下一个
            }
        }
        return false
    }

    /**
     * 拉起微信的「扫一扫」。
     *
     * 微信没有向第三方开放「识别这张图里的二维码」，所以做不到长按即付款；
     * 能做的是把中间的「找微信 → 找扫一扫」省掉，用户只需在扫码页右上角
     * 点「相册」选刚存下的那张图。
     *
     * 两级兜底：先试 `weixin://dl/scan`（多数版本直接落到扫码页）；不行就
     * 只把微信拉到前台，至少不用用户自己在桌面里翻图标。
     *
     * 返回 false 表示没装微信（或系统拦了），Dart 侧会换成纯文字提示。
     */
    private fun openWechatScanner(): Boolean {
        val candidates = listOf(
            Intent(Intent.ACTION_VIEW, Uri.parse("weixin://dl/scan")),
            packageManager.getLaunchIntentForPackage(WECHAT_PACKAGE),
        )
        for (candidate in candidates) {
            val intent = candidate ?: continue
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (intent.resolveActivity(packageManager) == null) continue
            if (runCatching { startActivity(intent) }.isSuccess) return true
        }
        return false
    }

    /** 当前启动器是否支持「一键把小组件钉到桌面」（Android 8.0+）。 */    private fun canPinWidget(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return AppWidgetManager.getInstance(this).isRequestPinAppWidgetSupported
    }

    /**
     * 请求把「今日待办」小组件钉到桌面。
     *
     * 返回 true 只代表请求已交给系统并弹出了确认框，用户点确认后才会真正添加。
     */
    private fun requestPinWidget(): Boolean {
        if (!canPinWidget()) return false
        val provider = ComponentName(this, TodoWidgetProvider::class.java)
        return runCatching {
            AppWidgetManager.getInstance(this)
                .requestPinAppWidget(provider, null, null)
        }.getOrDefault(false)
    }

    // ---------------------------------------------------------------- 写入

    /** Dart 传进来的空间子目录：只允许一层安全名字，避免写到「朝暮Todo」之外。 */
    private fun normalizedSubdir(raw: String?): String =
        raw?.trim()?.replace(Regex("[/\\\\]"), "_") ?: ""

    /** 「文档/朝暮Todo」或它在某个空间下的子目录（MediaStore 用的相对路径）。 */
    private fun documentsRelativeDir(subdir: String): String =
        if (subdir.isEmpty()) {
            "${Environment.DIRECTORY_DOCUMENTS}/$FOLDER"
        } else {
            "${Environment.DIRECTORY_DOCUMENTS}/$FOLDER/$subdir"
        }

    /** 返回给 Dart 的位置描述：「朝暮Todo」，或「朝暮Todo/张三」。 */
    private fun backupLocationLabel(subdir: String): String =
        if (subdir.isEmpty()) FOLDER else "$FOLDER/$subdir"

    private fun saveToDocuments(
        raw: Map<*, *>?,
        rawSubdir: String?,
        result: MethodChannel.Result,
    ) {
        if (raw == null || raw.isEmpty()) {
            result.error("empty", "没有需要写入的备份文件", null)
            return
        }

        // StandardMessageCodec 解码出来的是 HashMap<Object?, Object?>，
        // 直接按 Map<String, String> 取会 ClassCastException，这里逐个转一次。
        val files = LinkedHashMap<String, String>()
        for ((key, value) in raw) {
            val name = key?.toString()?.trim().orEmpty()
            if (name.isEmpty()) continue
            files[name] = value?.toString() ?: ""
        }
        if (files.isEmpty()) {
            result.error("empty", "没有需要写入的备份文件", null)
            return
        }

        val subdir = normalizedSubdir(rawSubdir)
        try {
            // 有目录授权就走 tree：能覆盖同名文件、顺带清掉旧变体。
            val viaTree = writeViaTree(files, subdir)
            if (viaTree != null) {
                result.success(viaTree)
                return
            }
            result.success(writeToPublicDocuments(files, subdir))
        } catch (e: Exception) {
            result.error("write_failed", e.message ?: "写入公共目录失败", null)
        }
    }

    private fun writeToPublicDocuments(
        files: Map<String, String>,
        subdir: String,
    ): Map<String, Any> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            writeViaMediaStore(files, subdir)
        } else {
            writeToLegacyDocuments(files, subdir)
        }

    /**
     * Android 10+：用 `MediaStore.Files` 集合把非媒体文件写到任意公共目录
     * （这里是「文档/朝暮Todo」），不需要任何存储权限。
     *
     * 注意**不能用** `MediaStore.Downloads`：那个集合强制顶层目录必须是
     * `Download/`，写 `Documents/...` 会被系统直接拒绝（insert 返回 null），
     * 表现为自动备份永远失败、卸载后数据全丢。这个坑在真机上很难发现，
     * 因为失败信息只落在设置页的副标题里。`MediaStore.Files` 没有这个限制。
     *
     * IS_PENDING 保证别的 App/扫描器看不到写了一半的文件。
     */
    @TargetApi(Build.VERSION_CODES.Q)
    private fun writeViaMediaStore(
        files: Map<String, String>,
        subdir: String,
    ): Map<String, Any> {
        val relativeDir = documentsRelativeDir(subdir)
        val resolver = contentResolver
        val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val written = mutableListOf<String>()

        for ((name, content) in files) {
            val bytes = content.toByteArray(Charsets.UTF_8)
            val existing = findExistingUri(resolver, collection, relativeDir, name)

            if (existing != null) {
                if (overwriteExisting(resolver, existing, bytes)) {
                    written.add(name)
                    continue
                }
                // 覆盖失败（个别 ROM 不允许 truncate）：删掉旧条目再写新的，
                // 否则同名文件会被 MediaStore 自动改成「(1)」「(2)」，越堆越多。
                runCatching { resolver.delete(existing, null, null) }
            }
            insertNewFile(resolver, collection, relativeDir, name, bytes)
            written.add(name)
        }

        return mapOf("location" to relativeDir, "files" to written)
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun insertNewFile(
        resolver: ContentResolver,
        collection: Uri,
        relativeDir: String,
        name: String,
        bytes: ByteArray,
    ) {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeTypeOf(name))
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativeDir)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
            // 显式登记归属包名。Android 11+ 的 MediaStore 只把「自己拥有」的
            // 非媒体文件返回给查询方，owner 为空就等于谁都查不到 —— 卸载重装后
            // 同包名的新安装也读不回来。
            put(MediaStore.MediaColumns.OWNER_PACKAGE_NAME, packageName)
        }

        val uri = try {
            resolver.insert(collection, values)
        } catch (e: Exception) {
            null
        } ?: throw IOException("系统拒绝在「$relativeDir」创建 $name")

        try {
            resolver.openOutputStream(uri)?.use { output ->
                output.write(bytes)
                output.flush()
            } ?: throw IOException("无法写入 $name")

            val done = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, done, null, null)
        } catch (e: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun overwriteExisting(
        resolver: ContentResolver,
        uri: Uri,
        bytes: ByteArray,
    ): Boolean = try {
        // "wt" = write + truncate，避免新内容比旧内容短时尾巴残留
        resolver.openOutputStream(uri, "wt")?.use { output ->
            output.write(bytes)
            output.flush()
        } != null
    } catch (e: Exception) {
        false
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun findExistingUri(
        resolver: ContentResolver,
        collection: Uri,
        relativeDir: String,
        name: String,
    ): Uri? {
        // 优先精确匹配「目录 + 文件名」；个别 ROM 的 RELATIVE_PATH 写法不一致，
        // 再退一步只按文件名找（这名字是本 App 专用的，不会误伤别的文件）。
        // 两者都按 _ID 倒序：万一历史版本堆出过多份，也要拿最新那一份。
        val newestFirst = "${MediaStore.MediaColumns._ID} DESC"
        val exact = queryOne(
            resolver,
            collection,
            "${MediaStore.MediaColumns.DISPLAY_NAME}=? AND ${MediaStore.MediaColumns.RELATIVE_PATH}=?",
            arrayOf(name, "$relativeDir/"),
            newestFirst,
        )
        if (exact != null) return exact
        return queryOne(
            resolver,
            collection,
            "${MediaStore.MediaColumns.DISPLAY_NAME}=?",
            arrayOf(name),
            newestFirst,
        )
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun queryOne(
        resolver: ContentResolver,
        collection: Uri,
        selection: String,
        args: Array<String>,
        sortOrder: String,
    ): Uri? = try {
        val cursor = resolver.query(
            collection,
            arrayOf(MediaStore.MediaColumns._ID),
            selection,
            args,
            sortOrder,
        ) ?: return null
        cursor.use {
            if (!it.moveToFirst()) return null
            ContentUris.withAppendedId(
                collection,
                it.getLong(0),
            )
        }
    } catch (e: Exception) {
        null
    }

    /**
     * Android 9 及以下：没有 MediaStore 的 pending 语义，直接写外部存储。
     * 需要 WRITE_EXTERNAL_STORAGE（Manifest 里限定了 maxSdkVersion=28）。
     */
    @Suppress("DEPRECATION")
    private fun writeToLegacyDocuments(
        files: Map<String, String>,
        subdir: String,
    ): Map<String, Any> {
        val root = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS)
        val dir = legacySpaceDir(root, subdir)
        if (!dir.exists() && !dir.mkdirs()) {
            throw IOException("无法创建目录 ${dir.absolutePath}")
        }

        val written = mutableListOf<String>()
        for ((name, content) in files) {
            File(dir, name).writeText(content, Charsets.UTF_8)
            written.add(name)
        }

        return mapOf(
            "location" to dir.absolutePath,
            "files" to written,
        )
    }

    // -------------------------------------------------------- 收款码存相册

    /**
     * 把一张图片存进系统相册的「Pictures/朝暮Todo」。
     *
     * 为什么走原生而不是加一个相册插件：需求只有「存一张图」，而 Android 10+
     * 用 `MediaStore.Images` 存相册**不需要任何权限**（和上面 `MediaStore.Files`
     * 写文档目录是同一套机制），插件反而要多背一份依赖和一堆权限文案。
     *
     * 同名文件直接覆盖：长按存一次就该是一张，相册里不该堆出
     * 「朝暮Todo收款码(1)」「(2)」一串，用户还得猜哪张是最新的。
     */
    private fun saveImageToPictures(
        bytes: ByteArray?,
        rawName: String?,
        result: MethodChannel.Result,
    ) {
        if (bytes == null || bytes.isEmpty()) {
            result.error("empty", "没有要保存的图片", null)
            return
        }
        val name = sanitizeImageName(rawName)
        try {
            val location = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                saveImageViaMediaStore(bytes, name)
            } else {
                saveImageLegacy(bytes, name)
            }
            result.success(mapOf("location" to location, "name" to name))
        } catch (e: Exception) {
            result.error("save_failed", e.message ?: "保存到相册失败", null)
        }
    }

    /** 只留一层安全的文件名：调用方塞进来的 `/`、`\` 一律压平。 */
    private fun sanitizeImageName(raw: String?): String {
        val trimmed = raw?.trim().orEmpty().ifEmpty { "朝暮Todo收款码.png" }
        return trimmed.replace(Regex("[/\\\\]"), "_")
    }

    private fun picturesRelativeDir(): String =
        "${Environment.DIRECTORY_PICTURES}/$FOLDER"

    private fun mimeTypeForImage(name: String): String =
        if (name.endsWith(".jpg", ignoreCase = true) ||
            name.endsWith(".jpeg", ignoreCase = true)
        ) {
            "image/jpeg"
        } else {
            "image/png"
        }

    /**
     * Android 10+：用 `MediaStore.Images` 写相册，不需要权限。
     *
     * `IS_PENDING` 保证微信/相册不会读到写了一半的图；置 0 之后系统才把它
     * 当成一张可用的照片，这时用户的「扫一扫 → 相册」里才看得到。
     */
    @TargetApi(Build.VERSION_CODES.Q)
    private fun saveImageViaMediaStore(bytes: ByteArray, name: String): String {
        val relativeDir = picturesRelativeDir()
        val resolver = contentResolver
        val collection =
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)

        val existing = findExistingUri(resolver, collection, relativeDir, name)
        if (existing != null) {
            if (overwriteExisting(resolver, existing, bytes)) {
                return "相册/$FOLDER"
            }
            // 个别 ROM 不允许 truncate：删掉旧条目再写，否则系统会改名成「(1)」。
            runCatching { resolver.delete(existing, null, null) }
        }

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeTypeForImage(name))
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativeDir)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = try {
            resolver.insert(collection, values)
        } catch (e: Exception) {
            null
        } ?: throw IOException("系统拒绝在「$relativeDir」创建 $name")

        try {
            resolver.openOutputStream(uri)?.use { output ->
                output.write(bytes)
                output.flush()
            } ?: throw IOException("无法写入 $name")

            val done = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, done, null, null)
        } catch (e: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
        return "相册/$FOLDER"
    }

    /**
     * Android 9 及以下：直接写外部存储的 Pictures 目录，再让媒体扫描器登记一下，
     * 否则相册/微信「从相册选取」里翻不到这张新图。
     * 需要 WRITE_EXTERNAL_STORAGE（Manifest 里限定了 maxSdkVersion=28）。
     */
    @Suppress("DEPRECATION")
    private fun saveImageLegacy(bytes: ByteArray, name: String): String {
        val root = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_PICTURES,
        )
        val dir = File(root, FOLDER)
        if (!dir.exists() && !dir.mkdirs()) {
            throw IOException("无法创建目录 ${dir.absolutePath}")
        }
        val file = File(dir, name)
        file.writeBytes(bytes)
        MediaScannerConnection.scanFile(
            this,
            arrayOf(file.absolutePath),
            arrayOf(mimeTypeForImage(name)),
            null,
        )
        return "相册/$FOLDER"
    }

    // ------------------------------------------------------------ 目录授权

    /**
     * 打开目录选择器，让用户把「文档」（或其中的「朝暮Todo」）授权给 App。
     *
     * 有了这份持久授权，App 就能直接删除目录里的旧备份 —— 这正是
     * MediaStore 做不到、导致 `qingdan-autosave (1).json` 越堆越多的原因。
     */
    private fun pickBackupFolder(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "选择窗口已经打开", null)
            return
        }
        pendingPick = result

        val initial = DocumentsContract.buildDocumentUri(
            EXTERNAL_STORAGE_PROVIDER,
            "primary:${Environment.DIRECTORY_DOCUMENTS}",
        )
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            // 用字面量而不是 Intent.EXTRA_INITIAL_URI：后者是 API 26 才有的
            // 常量，直接引用会让 minSdk 更低的构建失败；低版本系统忽略这个 extra。
            putExtra(EXTRA_INITIAL_URI, initial)
        }
        try {
            startActivityForResult(intent, REQUEST_PICK_FOLDER)
        } catch (e: Exception) {
            pendingPick = null
            result.error("pick_failed", e.message ?: "打不开目录选择器", null)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_PICK_FOLDER) {
            val pending = pendingPick
            pendingPick = null
            if (pending == null) return

            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                pending.success(false)
                return
            }
            try {
                // 持久化：重启 App 后依然有效（卸载才会失效）。
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
                prefs().edit().putString(KEY_TREE_URI, uri.toString()).apply()
                pending.success(true)
            } catch (e: Exception) {
                pending.error("permission_failed", e.message ?: "没拿到目录权限", null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun prefs() = getSharedPreferences(PREFS_NAME, MODE_PRIVATE)

    /**
     * 取出仍然有效的已授权目录。
     *
     * 必须同时检查 [ContentResolver.getPersistedUriPermissions]，因为用户可以在
     * 系统设置里撤销授权；只信 SharedPreferences 会在撤销后一路抛 SecurityException。
     */
    private fun savedTreeUri(): Uri? {
        val raw = prefs().getString(KEY_TREE_URI, null) ?: return null
        val uri = runCatching { Uri.parse(raw) }.getOrNull() ?: return null
        val stillGranted = contentResolver.persistedUriPermissions.any {
            it.uri == uri && it.isWritePermission
        }
        return if (stillGranted) uri else null
    }

    private fun clearTreeUri() {
        val raw = prefs().getString(KEY_TREE_URI, null)
        if (raw != null) {
            runCatching {
                contentResolver.releasePersistableUriPermission(
                    Uri.parse(raw),
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            }
        }
        prefs().edit().remove(KEY_TREE_URI).apply()
    }

    // --------------------------------------------------------- tree 读写

    private class TreeEntry(
        val name: String,
        val uri: Uri,
        val isDir: Boolean,
        val size: Long = 0,
    )

    /**
     * 定位到「朝暮Todo」下属于某个空间的目录。
     *
     * [subdir] 非空时再往里走一层（没有就建）；空串表示老版本的位置，
     * 也就是「朝暮Todo」根目录本身。
     */
    private fun backupDirUri(subdir: String): Uri? {
        val base = baseBackupDirUri() ?: return null
        if (subdir.isEmpty()) return base
        return childDirUri(base, subdir)
    }

    /**
     * 定位到备份目录：如果用户授权的是「文档」，就在里面找/建「朝暮Todo」；
     * 如果用户直接授权的就是「朝暮Todo」，就用它本身。
     */
    private fun baseBackupDirUri(): Uri? {
        val tree = savedTreeUri() ?: return null
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        val rootDoc = DocumentsContract.buildDocumentUriUsingTree(tree, rootId)

        if (queryDisplayName(rootDoc) == FOLDER) return rootDoc

        val children = listChildren(rootDoc)
        children.firstOrNull { it.isDir && it.name == FOLDER }?.let { return it.uri }

        return runCatching {
            DocumentsContract.createDocument(
                contentResolver,
                rootDoc,
                DocumentsContract.Document.MIME_TYPE_DIR,
                FOLDER,
            )
        }.getOrNull()
    }

    /** 在已授权目录里找（必要时建）一个子目录；建不出来就返回 null，让调用方回退。 */
    private fun childDirUri(parent: Uri, name: String): Uri? {
        listChildren(parent).firstOrNull { it.isDir && it.name == name }?.let {
            return it.uri
        }
        return runCatching {
            DocumentsContract.createDocument(
                contentResolver,
                parent,
                DocumentsContract.Document.MIME_TYPE_DIR,
                name,
            )
        }.getOrNull()
    }

    private fun listChildren(dirUri: Uri): List<TreeEntry> {
        val dirDocId = runCatching { DocumentsContract.getDocumentId(dirUri) }.getOrNull()
            ?: return emptyList()
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(dirUri, dirDocId)
        val entries = mutableListOf<TreeEntry>()
        try {
            contentResolver.query(
                childrenUri,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE,
                    DocumentsContract.Document.COLUMN_SIZE,
                ),
                null,
                null,
                null,
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val docId = cursor.getString(0) ?: continue
                    entries.add(
                        TreeEntry(
                            name = cursor.getString(1).orEmpty(),
                            uri = DocumentsContract.buildDocumentUriUsingTree(dirUri, docId),
                            isDir = cursor.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR,
                            size = cursor.getLong(3),
                        ),
                    )
                }
            }
        } catch (e: Exception) {
            android.util.Log.d("PublicStorage", "listChildren failed: ${e.message}")
        }
        return entries
    }

    private fun queryDisplayName(docUri: Uri): String? = try {
        contentResolver.query(
            docUri,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }
    } catch (e: Exception) {
        null
    }

    /**
     * 通过已授权目录写入。没有授权时返回 null，调用方回退到 MediaStore。
     *
     * 关键点：写之前先把同名文件及被系统改名过的 `xxx (1).json`、`xxx (2).json`
     * 一起收出来 —— 有目录授权就能真的删掉它们，目录里永远只留一份。
     */
    private fun writeViaTree(
        files: Map<String, String>,
        subdir: String,
    ): Map<String, Any>? {
        val dir = backupDirUri(subdir) ?: return null
        val written = mutableListOf<String>()

        for ((name, content) in files) {
            val bytes = content.toByteArray(Charsets.UTF_8)
            val sameFamily = listChildren(dir).filter {
                !it.isDir && (it.name == name || isRenamedVariant(it.name, name))
            }
            val target = sameFamily.firstOrNull { it.name == name }

            if (target != null) {
                val output = contentResolver.openOutputStream(target.uri, "wt")
                    ?: throw IOException("无法写入 $name")
                output.use {
                    it.write(bytes)
                    it.flush()
                }
                sameFamily.filter { it.uri != target.uri }.forEach {
                    runCatching { DocumentsContract.deleteDocument(contentResolver, it.uri) }
                }
            } else {
                val created = DocumentsContract.createDocument(
                    contentResolver,
                    dir,
                    mimeTypeOf(name),
                    name,
                ) ?: throw IOException("无法在目录里创建 $name")
                contentResolver.openOutputStream(created, "wt")?.use {
                    it.write(bytes)
                    it.flush()
                }
                sameFamily.forEach {
                    runCatching { DocumentsContract.deleteDocument(contentResolver, it.uri) }
                }
            }
            written.add(name)
        }

        return mapOf("location" to backupLocationLabel(subdir), "files" to written)
    }

    /** `qingdan-autosave.json` → 匹配系统自动改名出来的 `qingdan-autosave (2).json`。 */
    private fun isRenamedVariant(candidate: String, original: String): Boolean {
        val dot = original.lastIndexOf('.')
        val base = if (dot > 0) original.substring(0, dot) else original
        val ext = if (dot > 0) original.substring(dot) else ""
        return candidate.matches(
            Regex("^${Regex.escape(base)} \\(\\d+\\)${Regex.escape(ext)}$"),
        )
    }

    // ---------------------------------------------------------------- 读取

    private fun readFromDocuments(name: String?, rawSubdir: String?): String? {
        if (name.isNullOrBlank()) return null
        val subdir = normalizedSubdir(rawSubdir)
        // 优先走已授权目录：重装后即使 MediaStore 读不回来，这里也读得到。
        readViaTree(name, subdir)?.let { return it }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            readViaMediaStore(documentsRelativeDir(subdir), name)
        } else {
            readFromLegacyDocuments(name, subdir)
        }
    }

    private fun readViaTree(name: String, subdir: String): String? {
        val dir = backupDirUri(subdir) ?: return null
        val entry = listChildren(dir).firstOrNull { !it.isDir && it.name == name } ?: return null
        return try {
            contentResolver.openInputStream(entry.uri)
                ?.bufferedReader(Charsets.UTF_8)
                ?.use { it.readText() }
        } catch (e: Exception) {
            android.util.Log.d("PublicStorage", "readViaTree failed: ${e.message}")
            null
        }
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun readViaMediaStore(relativeDir: String, name: String): String? {
        // 必须和写入用同一个集合（MediaStore.Files），否则查不到自己写的文件。
        val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = findExistingUri(contentResolver, collection, relativeDir, name) ?: return null
        return try {
            contentResolver.openInputStream(uri)
                ?.bufferedReader(Charsets.UTF_8)
                ?.use { it.readText() }
        } catch (e: Exception) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun readFromLegacyDocuments(name: String, subdir: String): String? {
        val root = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS)
        val file = File(legacySpaceDir(root, subdir), name)
        if (!file.exists()) return null
        return try {
            file.readText(Charsets.UTF_8)
        } catch (e: Exception) {
            null
        }
    }

    /** 「文档/朝暮Todo」或它在某个空间下的子目录（老式文件 API 用）。 */
    @Suppress("DEPRECATION")
    private fun legacySpaceDir(root: File, subdir: String): File =
        if (subdir.isEmpty()) File(root, FOLDER) else File(File(root, FOLDER), subdir)

    // ------------------------------------------------------------ 笔记图片
    //
    // 图片不塞进 JSON（一张压缩后的照片 200~400KB，几十张就能把备份撑到
    // 几十 MB，而自动备份每次改动都写一遍）。它们旁挂在同一个「朝暮Todo」
    // 目录下的 `attachments/` 里：手动备份拷整个目录、恢复时按文件名读回。
    // 三条通道和文字备份保持一致的优先级：tree → MediaStore → legacy。

    /** 图片子目录在 MediaStore 里的相对路径（按空间分子目录）。 */
    private fun attachmentsRelativeDir(subdir: String): String =
        "${documentsRelativeDir(subdir)}/$ATTACHMENT_DIR"

    /**
     * 取（必要时创建）已授权目录下的 `attachments/`。
     *
     * 没有目录授权时返回 null，调用方回退到 MediaStore。
     */
    private fun attachmentTreeDir(subdir: String, create: Boolean): Uri? {
        val base = backupDirUri(subdir) ?: return null
        listChildren(base).firstOrNull { it.isDir && it.name == ATTACHMENT_DIR }
            ?.let { return it.uri }
        if (!create) return null
        return runCatching {
            DocumentsContract.createDocument(
                contentResolver,
                base,
                DocumentsContract.Document.MIME_TYPE_DIR,
                ATTACHMENT_DIR,
            )
        }.getOrNull()
    }

    private fun listAttachments(rawSubdir: String?): List<Map<String, Any>> = try {
        val subdir = normalizedSubdir(rawSubdir)
        val treeDir = attachmentTreeDir(subdir, create = false)
        when {
            treeDir != null -> listAttachmentTree(treeDir)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> listAttachmentMediaStore(subdir)
            else -> listAttachmentLegacy(subdir)
        }
    } catch (e: Exception) {
        emptyList()
    }

    private fun listAttachmentTree(dir: Uri): List<Map<String, Any>> =
        listChildren(dir)
            .filter { !it.isDir && it.name.endsWith(".jpg", ignoreCase = true) }
            .map { mapOf<String, Any>("name" to it.name, "size" to it.size) }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun listAttachmentMediaStore(subdir: String): List<Map<String, Any>> {
        val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val out = mutableListOf<Map<String, Any>>()
        try {
            contentResolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE),
                "${MediaStore.MediaColumns.RELATIVE_PATH}=?",
                arrayOf("${attachmentsRelativeDir(subdir)}/"),
                null,
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val name = cursor.getString(0) ?: continue
                    if (!name.endsWith(".jpg", ignoreCase = true)) continue
                    out.add(mapOf<String, Any>("name" to name, "size" to cursor.getLong(1)))
                }
            }
        } catch (e: Exception) {
            android.util.Log.d("PublicStorage", "listAttachmentMediaStore failed: ${e.message}")
        }
        return out
    }

    @Suppress("DEPRECATION")
    private fun listAttachmentLegacy(subdir: String): List<Map<String, Any>> {
        val dir = legacyAttachmentDir(subdir)
        val files = dir.listFiles() ?: return emptyList()
        return files
            .filter { it.isFile && it.name.endsWith(".jpg", ignoreCase = true) }
            .map { mapOf<String, Any>("name" to it.name, "size" to it.length()) }
    }

    private fun writeAttachments(
        raw: Map<*, *>?,
        rawSubdir: String?,
        result: MethodChannel.Result,
    ) {
        if (raw == null || raw.isEmpty()) {
            result.success(0)
            return
        }
        val files = LinkedHashMap<String, ByteArray>()
        for ((key, value) in raw) {
            val name = key?.toString()?.trim().orEmpty()
            if (name.isEmpty()) continue
            files[name] = (value as? ByteArray) ?: continue
        }
        if (files.isEmpty()) {
            result.success(0)
            return
        }
        val subdir = normalizedSubdir(rawSubdir)
        try {
            val treeDir = attachmentTreeDir(subdir, create = true)
            val written = when {
                treeDir != null -> writeAttachmentsViaTree(treeDir, files)
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ->
                    writeAttachmentsViaMediaStore(files, subdir)
                else -> writeAttachmentsLegacy(files, subdir)
            }
            result.success(written)
        } catch (e: Exception) {
            result.error("attachment_write_failed", e.message ?: "写入笔记图片失败", null)
        }
    }

    private fun writeAttachmentsViaTree(dir: Uri, files: Map<String, ByteArray>): Int {
        var written = 0
        for ((name, bytes) in files) {
            val existing = listChildren(dir).firstOrNull { !it.isDir && it.name == name }
            if (existing != null) {
                contentResolver.openOutputStream(existing.uri, "wt")?.use {
                    it.write(bytes)
                    it.flush()
                } ?: throw IOException("无法写入 $name")
            } else {
                val created = DocumentsContract.createDocument(
                    contentResolver,
                    dir,
                    mimeTypeOf(name),
                    name,
                ) ?: throw IOException("无法在目录里创建 $name")
                contentResolver.openOutputStream(created, "wt")?.use {
                    it.write(bytes)
                    it.flush()
                } ?: throw IOException("无法写入 $name")
            }
            written++
        }
        return written
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun writeAttachmentsViaMediaStore(
        files: Map<String, ByteArray>,
        subdir: String,
    ): Int {
        val relativeDir = attachmentsRelativeDir(subdir)
        val resolver = contentResolver
        val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        var written = 0
        for ((name, bytes) in files) {
            val existing = findExistingUri(resolver, collection, relativeDir, name)
            if (existing != null) {
                if (overwriteExisting(resolver, existing, bytes)) {
                    written++
                    continue
                }
                runCatching { resolver.delete(existing, null, null) }
            }
            insertNewFile(resolver, collection, relativeDir, name, bytes)
            written++
        }
        return written
    }

    @Suppress("DEPRECATION")
    private fun writeAttachmentsLegacy(
        files: Map<String, ByteArray>,
        subdir: String,
    ): Int {
        val dir = legacyAttachmentDir(subdir)
        if (!dir.exists() && !dir.mkdirs()) {
            throw IOException("无法创建目录 ${dir.absolutePath}")
        }
        for ((name, bytes) in files) {
            File(dir, name).writeBytes(bytes)
        }
        return files.size
    }

    private fun deleteAttachments(
        rawNames: List<*>?,
        rawSubdir: String?,
        result: MethodChannel.Result,
    ) {
        val names = (rawNames ?: emptyList<Any?>())
            .mapNotNull { it?.toString()?.trim()?.takeIf { name -> name.isNotEmpty() } }
        if (names.isEmpty()) {
            result.success(0)
            return
        }
        val subdir = normalizedSubdir(rawSubdir)
        try {
            val treeDir = attachmentTreeDir(subdir, create = false)
            val deleted = when {
                treeDir != null -> deleteAttachmentViaTree(treeDir, names)
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ->
                    deleteAttachmentViaMediaStore(names, subdir)
                else -> deleteAttachmentLegacy(names, subdir)
            }
            result.success(deleted)
        } catch (e: Exception) {
            result.error("attachment_delete_failed", e.message ?: "清理笔记图片失败", null)
        }
    }

    private fun deleteAttachmentViaTree(dir: Uri, names: List<String>): Int {
        var deleted = 0
        val wanted = names.toSet()
        for (entry in listChildren(dir)) {
            if (entry.isDir || !wanted.contains(entry.name)) continue
            val ok = runCatching {
                DocumentsContract.deleteDocument(contentResolver, entry.uri)
            }.getOrDefault(false)
            if (ok) deleted++
        }
        return deleted
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun deleteAttachmentViaMediaStore(names: List<String>, subdir: String): Int {
        val relativeDir = attachmentsRelativeDir(subdir)
        val resolver = contentResolver
        val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        var deleted = 0
        for (name in names) {
            val uri = findExistingUri(resolver, collection, relativeDir, name) ?: continue
            val rows = runCatching { resolver.delete(uri, null, null) }.getOrDefault(0)
            if (rows > 0) deleted++
        }
        return deleted
    }

    @Suppress("DEPRECATION")
    private fun deleteAttachmentLegacy(names: List<String>, subdir: String): Int {
        val dir = legacyAttachmentDir(subdir)
        var deleted = 0
        for (name in names) {
            if (File(dir, name).delete()) deleted++
        }
        return deleted
    }

    private fun readAttachment(name: String?, rawSubdir: String?): ByteArray? {
        if (name.isNullOrBlank()) return null
        val subdir = normalizedSubdir(rawSubdir)
        return try {
            val treeDir = attachmentTreeDir(subdir, create = false)
            when {
                treeDir != null -> readAttachmentViaTree(treeDir, name)
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ->
                    readAttachmentViaMediaStore(name, subdir)
                else -> readAttachmentLegacy(name, subdir)
            }
        } catch (e: Exception) {
            null
        }
    }

    private fun readAttachmentViaTree(dir: Uri, name: String): ByteArray? {
        val entry = listChildren(dir).firstOrNull { !it.isDir && it.name == name }
            ?: return null
        return contentResolver.openInputStream(entry.uri)?.use { it.readBytes() }
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun readAttachmentViaMediaStore(name: String, subdir: String): ByteArray? {
        val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = findExistingUri(
            contentResolver,
            collection,
            attachmentsRelativeDir(subdir),
            name,
        ) ?: return null
        return contentResolver.openInputStream(uri)?.use { it.readBytes() }
    }

    @Suppress("DEPRECATION")
    private fun readAttachmentLegacy(name: String, subdir: String): ByteArray? {
        val file = File(legacyAttachmentDir(subdir), name)
        if (!file.exists()) return null
        return file.readBytes()
    }

    @Suppress("DEPRECATION")
    private fun legacyAttachmentDir(subdir: String): File = File(
        legacySpaceDir(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS),
            subdir,
        ),
        ATTACHMENT_DIR,
    )

    private fun mimeTypeOf(name: String): String = when {
        name.endsWith(".json", ignoreCase = true) -> "application/json"
        name.endsWith(".md", ignoreCase = true) -> "text/markdown"
        name.endsWith(".jpg", ignoreCase = true) -> "image/jpeg"
        else -> "application/octet-stream"
    }

    companion object {
        private const val CHANNEL = "cn.lighttodo.todo/public_storage"

        /** 桌面小组件的通道：刷新、钉到桌面、取回小组件带来的任务 id。 */
        private const val WIDGET_CHANNEL = "cn.lighttodo.todo/widget"

        /**
         * App 级操作通道：打开链接、拉起微信扫码、安装更新包。
         *
         * Dart 侧在 lib/core/version_check.dart（`openDownloadPage`）
         * 和 lib/core/apk_updater.dart（下载、安装、权限引导）。
         */
        private const val APP_CHANNEL = "cn.lighttodo.todo/app"

        /** 闹钟式待办提醒的原生通道：调度、取消、全屏通知权限。 */
        private const val ALARM_CHANNEL = "cn.lighttodo.todo/alarm"

        /**
         * 小组件点某条待办时，通过 Intent extra 带过来的任务 id。
         *
         * 必须是公开常量：TodoWidgetRenderer 拼 Intent 时要用同一个 key。
         */
        const val EXTRA_WIDGET_TASK_ID = "cn.lighttodo.todo.widget.TASK_ID"

        /**
         * 小组件上的齿轮被点中时带过来的标记，见 [readWidgetSettings]。
         *
         * 同样是公开常量：TodoWidgetRenderer 拼 Intent 时要用同一个 key。
         */
        const val EXTRA_WIDGET_SETTINGS = "cn.lighttodo.todo.widget.SETTINGS"

        private const val FOLDER = "朝暮Todo"

        /** 微信包名：长按收款码后要把它的扫一扫拉起来。 */
        private const val WECHAT_PACKAGE = "com.tencent.mm"

        /** 笔记图片在「朝暮Todo」下的子目录名。 */
        private const val ATTACHMENT_DIR = "attachments"
        private const val REQUEST_PICK_FOLDER = 4001

        private const val PREFS_NAME = "public_storage"
        private const val KEY_TREE_URI = "backup_tree_uri"

        /** 系统「内部存储」DocumentsProvider 的授权名，用于拼初始目录 URI。 */
        private const val EXTERNAL_STORAGE_PROVIDER = "com.android.externalstorage.documents"

        /** `Intent.EXTRA_INITIAL_URI` 的字符串值（该常量 API 26 才引入）。 */
        private const val EXTRA_INITIAL_URI = "android.provider.extra.INITIAL_URI"
    }
}
