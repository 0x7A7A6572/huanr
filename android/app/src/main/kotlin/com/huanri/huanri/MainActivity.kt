package com.huanri.huanri

import android.app.AppOpsManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private var reviewReceiverRegistered = false
    private var pendingOpenReminder: Intent? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        val startMs = System.currentTimeMillis()
        super.onCreate(savedInstanceState)
        pendingOpenReminder = intent
        // 调试入口：adb 发 action 直接测试某个广告模式
        if (intent?.action == DEBUG_TEST_ACTION) {
            val mode = intent.getStringExtra("mode").orEmpty().ifBlank { "danmaku" }
            val testConfig = intent.getStringExtra("config").orEmpty()
            if (!ReminderMonitorService.testAdMode(mode, testConfig)) {
                ReminderMonitorService.startForTest(this, mode, testConfig)
            }
        }
        // 冷启动补一次派发：configureFlutterEngine 在 super.onCreate() 里执行时，
        // pendingOpenReminder 还没赋值，通知栏点开的卡片请求会被漏掉。
        dispatchOpenReminder()
        android.util.Log.d(
            "HuanriStartup",
            "MainActivity.onCreate ${System.currentTimeMillis() - startMs}ms",
        )
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pendingOpenReminder = intent
        dispatchOpenReminder()
    }

    private var pendingPickAudio: MethodChannel.Result? = null

    /** 打开系统文件选择器选音频，复制到私有 media 目录。 */
    private fun openAudioPicker(result: MethodChannel.Result) {
        pendingPickAudio = result
        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
            type = "audio/*"
            addCategory(Intent.CATEGORY_OPENABLE)
        }
        runCatching {
            startActivityForResult(Intent.createChooser(intent, "选择音频文件"), REQUEST_PICK_AUDIO)
        }.onFailure {
            pendingPickAudio = null
            result.error("picker_unavailable", "无法打开文件选择器", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_PICK_AUDIO) return
        val pending = pendingPickAudio
        pendingPickAudio = null
        if (resultCode != RESULT_OK || data?.data == null) {
            pending?.success(null)
            return
        }
        pending?.success(copyAudioToMedia(data.data!!))
    }

    /** 把选中的音频复制进 filesDir/media，返回文件名。 */
    private fun copyAudioToMedia(uri: android.net.Uri): String? {
        return try {
            val mime = contentResolver.getType(uri).orEmpty()
            val extension = when {
                mime.contains("mpeg") -> "mp3"
                mime.contains("mp4") || mime.contains("m4a") -> "m4a"
                mime.contains("wav") -> "wav"
                mime.contains("ogg") -> "ogg"
                mime.contains("flac") -> "flac"
                mime.contains("aac") -> "aac"
                else -> "mp3"
            }
            val dir = File(filesDir, "media").apply { mkdirs() }
            val target = File(dir, "audio_${System.currentTimeMillis()}.$extension")
            contentResolver.openInputStream(uri).use { input ->
                target.outputStream().use { output ->
                    if (input == null) return null
                    input.copyTo(output)
                }
            }
            target.name
        } catch (error: Exception) {
            null
        }
    }

    /** Only user-driven exact-ID intents enter the Flutter detail mailbox. */
    private fun dispatchOpenReminder() {
        val intent = pendingOpenReminder ?: return
        if (!intent.getBooleanExtra(ReminderMonitorService.EXTRA_OPEN_REMINDER, false)) return
        pendingOpenReminder = null
        DetailRequests.accept(this, intent)
        if (::channel.isInitialized) channel.invokeMethod("detailAvailable", null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        val startMs = System.currentTimeMillis()
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "photoSettings" -> result.success(VocabularyPhotos.settings(this))
                    "savePhotoSettings" -> {
                        VocabularyPhotos.save(this, call.argument<Boolean>("enabled") == true, call.argument<String>("apiKey").orEmpty(), call.argument<Boolean>("clear") == true)
                        result.success(null)
                    }
                    "invalidateVocabularyPhotos" -> {
                        val ids = (call.argument<List<*>>("cardIds") ?: emptyList<Any>())
                            .mapNotNull { (it as? Number)?.toInt() }
                        VocabularyPhotos.invalidate(this, ids)
                        result.success(null)
                    }
                    "pendingDetail" -> result.success(DetailRequests.pending(this))
                    "closeDetail" -> {
                        DetailRequests.close(this, call.argument<String>("requestId").orEmpty())
                        result.success(null)
                    }
                    "acknowledgeDetail" -> {
                        val rule = DetailRequests.acknowledge(this, call.argument<String>("requestId").orEmpty())
                        if (rule != null) ReminderMonitorService.detailConsumed(rule)
                        result.success(null)
                    }
                    "hasUsageAccess" -> result.success(hasUsageAccess())
                    "hasAccessibilityServiceEnabled" -> result.success(hasAccessibilityServiceEnabled())
                    "hasOverlayPermission" -> result.success(Settings.canDrawOverlays(this))
                    "hasNotificationPermission" -> result.success(hasNotificationPermission())
                    "hasNotificationChannelEnabled" -> result.success(hasNotificationChannelEnabled())
                    "requestNotificationPermission" -> result.success(requestNotificationPermission())
                    "isIgnoringBatteryOptimizations" -> result.success(isIgnoringBatteryOptimizations())
                    "isMonitoring" -> result.success(isMonitoringEnabled())
                    "isServiceRunning" -> result.success(ReminderMonitorService.isRunning)
                    "getAppStatePath" -> {
                        // Keep the oldest SharedPreferences source intact and
                        // materialize it on the native side, outside Binder.
                        val file = appStateFile()
                        if (!file.exists()) {
                            val legacy = getSharedPreferences(ReminderMonitorService.PREFERENCES_NAME, Context.MODE_PRIVATE)
                                .getString(APP_STATE_KEY, null)
                            if (legacy != null) {
                                val temporary = File(file.absolutePath + ".migration.tmp")
                                temporary.writeText(legacy)
                                if (!temporary.renameTo(file)) error("旧数据迁移文件写入失败")
                            }
                        }
                        result.success(file.absolutePath)
                    }
                    "getMonitorConfigPath" -> result.success(monitorConfigFile().absolutePath)
                    "startMonitoringFromFile" ->
                        startMonitoringFromFile(call.argument<String>("path"), result)
                    "updateMonitoringConfigFromFile" -> updateMonitoringConfigFromFile(result)
                    "testAdMode" -> {
                        val mode = call.argument<String>("mode").orEmpty()
                        val config = call.argument<String>("config").orEmpty()
                        val handled = ReminderMonitorService.testAdMode(mode, config)
                        if (!handled) {
                            // 服务没在运行：先拉起服务再测，避免「点了没反应」
                            ReminderMonitorService.startForTest(this, mode, config)
                        }
                        result.success(true)
                    }
                    "checkCardDatabase" -> {
                        // Keep SQLite open/query work off the platform/UI thread.
                        Thread {
                            val issue = runCatching {
                                val root = org.json.JSONObject(monitorConfigFile().readText())
                                val descriptor = root.optJSONObject("db")
                                val expected = getDatabasePath("huanri.db").canonicalPath
                                val configured = descriptor?.optString("path").orEmpty()
                                if (configured.isBlank() || File(configured).canonicalPath != expected) {
                                    "监控配置数据库路径不匹配"
                                } else {
                                    CardDatabase(expected, descriptor?.optInt("schemaVersion", -1) ?: -1).use {
                                        it.readinessIssue()
                                    }
                                }
                            }.getOrElse { "学习数据库检查失败：${it.message}" }
                            runOnUiThread { result.success(issue) }
                        }.start()
                    }
                    "pickAudioFile" -> openAudioPicker(result)
                    "setBootAutoStart" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        getSharedPreferences(
                            ReminderMonitorService.PREFERENCES_NAME,
                            MODE_PRIVATE,
                        ).edit().putBoolean(BootReceiver.KEY_BOOT_START, enabled).apply()
                        result.success(true)
                    }
                    "isBootAutoStart" -> result.success(
                        getSharedPreferences(
                            ReminderMonitorService.PREFERENCES_NAME,
                            MODE_PRIVATE,
                        ).getBoolean(BootReceiver.KEY_BOOT_START, false)
                    )
                    "openUsageSettings" -> openUsageSettings(result)
                    "openAccessibilitySettings" -> openAccessibilitySettings(result)
                    "openOverlaySettings" -> openOverlaySettings(result)
                    "openAdNotificationSettings" -> openAdNotificationSettings(result)
                    "openBatterySettings" -> openBatterySettings(result)
                    "openAppDetailsSettings" -> openAppDetailsSettings(result)
                    "getInstalledApps" -> result.success(getInstalledApps())
                    "getAppIcon" -> result.success(getAppIcon(call.argument<String>("packageName")))
                    "getRememberedCardRecords" -> result.success(
                        ReminderMonitorService.readRememberedCardRecords(this)
                    )
                    "stopMonitoring" -> stopMonitoring(result)
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("android_bridge_error", error.message ?: "Android 原生操作失败", null)
            }
        }
        registerReviewReceiver()
        dispatchOpenReminder()
        android.util.Log.d(
            "HuanriStartup",
            "configureFlutterEngine ${System.currentTimeMillis() - startMs}ms",
        )
    }

    private fun hasUsageAccess(): Boolean {
        val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, applicationInfo.uid, packageName)
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, applicationInfo.uid, packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun hasAccessibilityServiceEnabled(): Boolean {
        val service = ComponentName(this, HuanriAccessibilityService::class.java)
        val enabledServices = Settings.Secure.getString(
            contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ).orEmpty()
        val serviceNames = enabledServices.split(':')
        return serviceNames.any {
            it.equals(service.flattenToString(), ignoreCase = true) ||
                it.equals(service.flattenToShortString(), ignoreCase = true)
        }
    }

    private fun isIgnoringBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val powerManager = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
        return powerManager.isIgnoringBatteryOptimizations(packageName)
    }

    private fun isMonitoringEnabled(): Boolean =
        getSharedPreferences(ReminderMonitorService.PREFERENCES_NAME, Context.MODE_PRIVATE)
            .getBoolean(ReminderMonitorService.ENABLED_KEY, false)

    /** 应用状态与监控配置都走私有目录文件：数据量大时避免 Binder(1MB) 事务超限。 */
    private fun appStateFile(): File = File(filesDir, "huanri_app_state.json")

    private fun monitorConfigFile(): File = File(filesDir, "huanri_monitor_config.json")

    private fun hasNotificationPermission(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestNotificationPermission(): Boolean {
        if (hasNotificationPermission()) return true
        requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_PERMISSION_REQUEST)
        return false
    }

    private fun hasNotificationChannelEnabled(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        val manager =
            getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        return runCatching {
            manager.getNotificationChannel(ReminderMonitorService.AD_CHANNEL_ID)
                ?.importance
                ?.let { it != android.app.NotificationManager.IMPORTANCE_NONE }
                ?: false
        }.getOrDefault(false)
    }

    private fun openUsageSettings(result: MethodChannel.Result) {
        startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
        result.success(null)
    }

    private fun openAccessibilitySettings(result: MethodChannel.Result) {
        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
        result.success(null)
    }

    private fun openOverlaySettings(result: MethodChannel.Result) {
        val intent = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))
        startActivity(intent)
        result.success(null)
    }

    private fun openAdNotificationSettings(result: MethodChannel.Result) {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, ReminderMonitorService.AD_CHANNEL_ID)
        } else {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        }
        val settingsIntentStarted = runCatching {
            startActivity(intent)
            true
        }.getOrDefault(false)
        if (!settingsIntentStarted) {
            startActivity(
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName"),
                ),
            )
        }
        result.success(null)
    }

    private fun openBatterySettings(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            result.success(null)
            return
        }
        val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))
        startActivity(intent)
        result.success(null)
    }

    /**
     * 打开本应用详情页：国产 ROM 上「允许受限设置 / 允许应用获取权限 / 解除所有授权限制」
     * 都在详情右上角 ⋮ 里，无法从代码直接点那个开关，只能把用户送对地方。
     */
    private fun openAppDetailsSettings(result: MethodChannel.Result) {
        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        runCatching {
            startActivity(intent)
            result.success(null)
        }.onFailure {
            result.error("settings_unavailable", it.message ?: "无法打开应用详情页", null)
        }
    }

    private fun getInstalledApps(): List<Map<String, String>> {
        val launchIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val activities: List<ResolveInfo> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.queryIntentActivities(launchIntent, PackageManager.ResolveInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            packageManager.queryIntentActivities(launchIntent, 0)
        }
        return activities
            .filter { it.activityInfo.packageName != packageName }
            .distinctBy { it.activityInfo.packageName }
            .map { resolveInfo ->
                mapOf(
                    "packageName" to resolveInfo.activityInfo.packageName,
                    "label" to resolveInfo.loadLabel(packageManager).toString(),
                )
            }
            .sortedBy { it["label"]?.lowercase() }
    }

    private fun getAppIcon(packageName: String?): ByteArray {
        if (packageName.isNullOrBlank()) {
            throw IllegalArgumentException("应用包名不能为空")
        }
        val drawable = packageManager.getApplicationIcon(packageName)
        val size = (48 * resources.displayMetrics.density).toInt().coerceAtLeast(48)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        try {
            drawable.setBounds(0, 0, size, size)
            drawable.draw(Canvas(bitmap))
            val output = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) {
                throw IllegalStateException("无法编码应用图标")
            }
            return output.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    private fun startMonitoringFromFile(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank() || !File(path).exists()) {
            result.error("invalid_config", "提醒规则配置文件不存在", null)
            return
        }
        if ((!hasUsageAccess() && !hasAccessibilityServiceEnabled()) || !Settings.canDrawOverlays(this)) {
            result.error("permissions_required", "请开启使用情况访问或无障碍备用触发，并开启悬浮窗权限", null)
            return
        }
        val preferences = getSharedPreferences(ReminderMonitorService.PREFERENCES_NAME, Context.MODE_PRIVATE)
        // 双通道并重：无障碍负责「打开时」即时触发，使用情况负责时长统计。
        val hasUsage = hasUsageAccess()
        val hasAccessibility = hasAccessibilityServiceEnabled()
        val monitorMode = when {
            hasUsage && hasAccessibility -> ReminderMonitorService.MODE_BOTH
            hasUsage -> ReminderMonitorService.MODE_USAGE
            hasAccessibility -> ReminderMonitorService.MODE_ACCESSIBILITY
            else -> ReminderMonitorService.MODE_USAGE
        }
        preferences
            .edit()
            .putBoolean(ReminderMonitorService.ENABLED_KEY, true)
            .putString(ReminderMonitorService.MODE_KEY, monitorMode)
            .apply()
        val intent = Intent(this, ReminderMonitorService::class.java)
            .setAction(ReminderMonitorService.ACTION_START)
            .putExtra(ReminderMonitorService.EXTRA_CONFIG_PATH, path)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
        result.success(null)
    }

    private fun updateMonitoringConfigFromFile(result: MethodChannel.Result) {
        val preferences = getSharedPreferences(ReminderMonitorService.PREFERENCES_NAME, Context.MODE_PRIVATE)
        if (!preferences.getBoolean(ReminderMonitorService.ENABLED_KEY, false)) {
            result.success(null)
            return
        }
        val file = monitorConfigFile()
        if (!file.exists()) {
            result.success(null)
            return
        }
        val action = if (ReminderMonitorService.isRunning) {
            ReminderMonitorService.ACTION_UPDATE
        } else {
            ReminderMonitorService.ACTION_START
        }
        val intent = Intent(this, ReminderMonitorService::class.java)
            .setAction(action)
            .putExtra(ReminderMonitorService.EXTRA_CONFIG_PATH, file.absolutePath)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
        result.success(null)
    }

    private fun stopMonitoring(result: MethodChannel.Result) {
        getSharedPreferences(ReminderMonitorService.PREFERENCES_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(ReminderMonitorService.ENABLED_KEY, false)
            .apply()
        stopService(Intent(this, ReminderMonitorService::class.java))
        result.success(null)
    }

    private fun registerReviewReceiver() {
        if (reviewReceiverRegistered) return
        val filter = IntentFilter(ReminderMonitorService.ACTION_REVIEWED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(reviewReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(reviewReceiver, filter)
        }
        reviewReceiverRegistered = true
    }

    private val reviewReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (::channel.isInitialized && intent.action == ReminderMonitorService.ACTION_REVIEWED) {
                channel.invokeMethod(
                    "reviewed",
                    mapOf("cardId" to intent.getIntExtra("cardId", -1)),
                )
            }
        }
    }

    override fun onDestroy() {
        if (reviewReceiverRegistered) unregisterReceiver(reviewReceiver)
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL_NAME = "cn.huanri.app/android"
        private const val DEBUG_TEST_ACTION = "com.huanri.debug.TEST_AD"
        private const val APP_STATE_KEY = "appState"
        private const val NOTIFICATION_PERMISSION_REQUEST = 902
        private const val REQUEST_PICK_AUDIO = 9101
    }
}
