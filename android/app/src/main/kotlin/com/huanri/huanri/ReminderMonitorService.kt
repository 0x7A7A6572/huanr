package com.huanri.huanri

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.CountDownTimer
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.text.TextPaint
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.view.animation.LinearInterpolator
import android.webkit.WebView
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Random

/**
 * 艾宾浩斯遗忘曲线（简化版）间隔表：第 n 次「已记住」后，下次再出现的间隔。
 * 索引 0 对应第 1 次（20 分钟），依次递增；第 10 次及以上统一取最后一项（60 天）。
 * 如需调整复习节奏，只改这张表即可。
 */
private val EBBINGHAUS_INTERVAL_MS: LongArray = longArrayOf(
    20 * 60_000L,           // 1 次：20 分钟
    60 * 60_000L,           // 2 次：1 小时
    9 * 60 * 60_000L,       // 3 次：9 小时
    24 * 60 * 60_000L,      // 4 次：1 天
    2 * 24 * 60 * 60_000L,  // 5 次：2 天
    4 * 24 * 60 * 60_000L,  // 6 次：4 天
    7 * 24 * 60 * 60_000L,  // 7 次：7 天
    15 * 24 * 60 * 60_000L, // 8 次：15 天
    30 * 24 * 60 * 60_000L, // 9 次：30 天
    60 * 24 * 60 * 60_000L, // 10 次及以上：60 天
)

/** 艾宾浩斯间隔随机抖动幅度：±10%~15%，避免一批卡片同时到期。 */
private const val EBBINGHAUS_JITTER_MIN = 0.10
private const val EBBINGHAUS_JITTER_MAX = 0.15

/** 第 [reviewCount] 次「已记住」后的基础间隔（毫秒，未加抖动）。 */
private fun ebbinghausBaseIntervalMs(reviewCount: Int): Long {
    val index = (reviewCount - 1).coerceIn(0, EBBINGHAUS_INTERVAL_MS.lastIndex)
    return EBBINGHAUS_INTERVAL_MS[index]
}

/** 第 [reviewCount] 次「已记住」后的实际间隔（毫秒，基础间隔 ±10%~15% 随机抖动）。 */
private fun ebbinghausIntervalMs(reviewCount: Int, random: Random = Random()): Long {
    val base = ebbinghausBaseIntervalMs(reviewCount)
    val magnitude = EBBINGHAUS_JITTER_MIN +
        random.nextDouble() * (EBBINGHAUS_JITTER_MAX - EBBINGHAUS_JITTER_MIN)
    val factor = if (random.nextBoolean()) 1.0 + magnitude else 1.0 - magnitude
    return (base * factor).toLong()
}

/** 单张卡片的「已记住」复习记录；旧格式只存时间戳，读取时会迁移为 reviewCount=1。 */
private data class CardReviewRecord(
    val reviewCount: Int,
    val lastRememberedAt: Long,
    val intervalMs: Long,
    val nextVisibleAt: Long,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("reviewCount", reviewCount)
        .put("lastRememberedAt", lastRememberedAt)
        .put("intervalMs", intervalMs)
        .put("nextVisibleAt", nextVisibleAt)
}

class ReminderMonitorService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var usageStatsManager: UsageStatsManager
    private lateinit var windowManager: WindowManager
    private var configJson = ""
    private var cardDatabase: CardDatabase? = null
    private var manualCardPreview = false
    private var previewCards: List<JSONObject> = emptyList()
    private var previewRequest = 0
    private fun cardDb(): CardDatabase {
        return cardDatabase ?: run {
            val descriptor = runCatching { JSONObject(configJson).optJSONObject("db") }.getOrNull()
            val expected = getDatabasePath("huanri.db").canonicalPath
            val configured = descriptor?.optString("path")?.takeIf { it.isNotBlank() } ?: expected
            val path = java.io.File(configured).canonicalPath
            // Both clients must agree on the file and schema. Never open an
            // arbitrary external file or let Android upgrade Flutter's schema.
            val version = if (path == expected) descriptor?.optInt("schemaVersion", -1) ?: -1 else -1
            CardDatabase(expected, version).also { cardDatabase = it }
        }
    }
    /** 规则同样按配置字符串引用缓存：monitorUsage 每次轮询都会调 readRules。 */
    private var cachedRulesRef: String? = null
    private var cachedRules: List<JSONObject>? = null
    private var lastEventTimestamp = 0L
    private var foregroundPackage = ""
    private var foregroundSince = 0L
    private var foregroundUsageAtSessionStart = 0L
    private var usageDateKey = ""
    private var monitorMode = MODE_USAGE
    private val accessibilityUsageMs = mutableMapOf<String, Long>()
    private val firedDurationRules = mutableSetOf<String>()
    private val firedReviveRules = mutableSetOf<String>()
    private val lastContinuousFiredAt = mutableMapOf<String, Long>()
    private var lockRewardLabel: TextView? = null
    private var reviewEventSession = java.util.UUID.randomUUID().toString()
    private val lastOpenReminderAt = mutableMapOf<String, Long>()
    private val lastAdNotificationAt = mutableMapOf<String, Long>()
    private val adNotificationCount = mutableMapOf<String, Int>()
    private var notificationDateKey = ""
    private val adSessionStart = mutableMapOf<String, Long>()
    private val adSessionDelayMs = mutableMapOf<String, Long>()
    private var adSessionPackage = ""
    private var redPacketView: View? = null
    private var redPacketPackage = ""
    private var redPacketRuleId: String? = null
    private var redPacketDragAnimator: ValueAnimator? = null
    private var floatingCardId = -1
    private var floatingDetailRequested = false
    private var floatingRightEdge = false
    private var redPacketCircleView: View? = null
    private var redPacketParams: WindowManager.LayoutParams? = null
    private var redPacketBubbleWidth = 0
    private var redPacketBubbleHeight = 0
    private var redPacketCloseButton: View? = null
    private var redPacketTuckTask: Runnable? = null
    // 弹幕广告状态
    private var danmakuView: View? = null
    private var danmakuAnimator: ValueAnimator? = null
    private var danmakuSessionPackage = ""
    private val danmakuCount = mutableMapOf<String, Int>()
    private val lastDanmakuAt = mutableMapOf<String, Long>()
    private val danmakuSessionStart = mutableMapOf<String, Long>()
    private val danmakuSessionDelay = mutableMapOf<String, Long>()
    private val danmakuRemoveTask = Runnable { removeDanmaku() }
    private var adNotificationId = 20_000
    private val lastRedPacketAt = mutableMapOf<String, Long>()
    private val redPacketCount = mutableMapOf<String, Int>()
    private val redPacketSessionStart = mutableMapOf<String, Long>()
    private val redPacketSessionDelay = mutableMapOf<String, Long>()
    private var redPacketBitmap: android.graphics.Bitmap? = null
    private val removeRedPacketTask = Runnable { removeRedPacket() }
    private var scrimView: View? = null
    private var reminderView: View? = null
    /** buildReminderCard 返回的根视图：开屏时是包了背景图的 FrameLayout，点击身份核对必须用这个。 */
    private var reminderRootView: View? = null
    /** 全局广告槽位：同一时刻只允许一个浮层广告持有屏幕，避免多规则同时到期叠窗。 */
    private val adSlotArbiter = AdSlotArbiter()
    /** 已投放的广告通知 id；任意浮层广告占用槽位时统一收起，保证同一时刻只有一个广告。 */
    private val activeAdNotificationIds = mutableSetOf<Int>()
    private var reminderWebView: WebView? = null
    private var reminderActionArea: LinearLayout? = null
    private var reminderCard: JSONObject? = null
    private var reminderShowingBack = false
    private var reminderAccent = 0xFF3D7778.toInt()
    private var cardTemplateHtml: String? = null
    private var reminderRule: JSONObject? = null
    private var closeTimer: CountDownTimer? = null
    private var activeClosePolicy = ClosePolicy(CLOSE_MANUAL, 15)
    /** 插屏知识卡（afterMinutes）弹出/收起用 scale+alpha 动画，标记当前层为插屏。 */
    private var reminderPopAnimated = false
    /** 插屏关闭动画进行中，避免重复触发。 */
    private var reminderClosing = false
    /** 插屏小弹窗的面板 View（收起的缩放/淡出作用在它上面，遮罩单独淡出）。 */
    private var reminderPopupPanel: View? = null

    /** 配置超过该大小时 readText() 会直接 OOM（3 万卡约 0.5GB），启动阶段跳过读取。 */
    private val MAX_CONFIG_FILE_BYTES = 64L * 1024 * 1024

    /** 一个已解析的分片文件内容，stamp 用「大小:修改时间」判定是否已被 Flutter 侧重写。 */

    /** 某个广告展示层的关闭策略：手动 / 倒计时后自动 / 倒计时后可手动。 */
    private data class ClosePolicy(val method: String, val seconds: Int)

    /**
     * 「已记住」后卡片再次出现的冷却规则（可替换）。
     * 默认实现为艾宾浩斯遗忘曲线简化版；选卡与展示逻辑只依赖本接口。
     */
    private interface CardCooldownRule {
        /** 返回卡片在 rememberedAt 被第 reviewCount 次「已记住」后，最早可再次被选中的时间戳（毫秒）。 */
        fun nextVisibleAt(card: JSONObject, rememberedAt: Long, reviewCount: Int): Long
    }

    /**
     * 固定冷却规则（可选实现）：记住后固定 [cooldownMs] 内不再选中该卡。
     * 默认已切换为 [EbbinghausCooldownRule]，如需旧行为可把 [cardCooldownRule] 换回本实现。
     */
    private class FixedCardCooldownRule(private val cooldownMs: Long) : CardCooldownRule {
        override fun nextVisibleAt(card: JSONObject, rememberedAt: Long, reviewCount: Int): Long =
            rememberedAt + cooldownMs
    }

    /**
     * 艾宾浩斯遗忘曲线（简化版）冷却规则：按累计记住次数从 [EBBINGHAUS_INTERVAL_MS]
     * 取下次出现间隔，并加 ±10%~15% 随机抖动，避免一批卡片同时到期。
     */
    private class EbbinghausCooldownRule : CardCooldownRule {
        override fun nextVisibleAt(card: JSONObject, rememberedAt: Long, reviewCount: Int): Long =
            rememberedAt + ebbinghausIntervalMs(reviewCount)
    }

    /** 可替换的卡片冷却规则：默认使用艾宾浩斯遗忘曲线。 */
    private val cardCooldownRule: CardCooldownRule = EbbinghausCooldownRule()

    /** 一条弹幕的绘制数据，由单个 Canvas 视图统一绘制。 */
    private data class DanmakuItem(
        val text: String,
        val cardId: Int,
        val sessionId: String = java.util.UUID.randomUUID().toString(),
        var exposed: Boolean = false,
        val lane: Int,
        /** 相对整段动画开始的延迟（毫秒），与动画进度同一条时间轴。 */
        val startDelayMs: Long,
        val durationMs: Long,
        val textWidth: Float,
        val textHeight: Float,
    )

    private val monitorTask = object : Runnable {
        override fun run() {
            monitorUsage()
            handler.postDelayed(this, POLL_INTERVAL_MS)
        }
    }

    override fun onCreate() {
        super.onCreate()
        usageStatsManager = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        windowManager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        activeInstance = this
        isRunning = true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val startMs = System.currentTimeMillis()
        createNotificationChannel()
        startAsForegroundService()
        val previousConfig = configJson
        val requestedConfigPath = intent?.getStringExtra(EXTRA_CONFIG_PATH)
        if (!requestedConfigPath.isNullOrBlank()) {
            // 配置走私有文件，避免超过 Binder 事务上限
            val file = java.io.File(requestedConfigPath)
            if (file.exists()) {
                if (file.length() > MAX_CONFIG_FILE_BYTES) {
                    android.util.Log.w(
                        "HuanriStartup",
                        "config file too large ${file.length()}B, skip read to avoid OOM",
                    )
                } else {
                    val readMs = System.currentTimeMillis()
                    configJson = runCatching { file.readText() }.getOrDefault("")
                    android.util.Log.d(
                        "HuanriStartup",
                        "config read ${System.currentTimeMillis() - readMs}ms bytes=${configJson.length}",
                    )
                }
            }
        } else if (configJson.isBlank()) {
            // 系统重启服务只读约定的轻量配置文件。
            val defaultConfigFile = java.io.File(filesDir, DEFAULT_CONFIG_FILE_NAME)
            if (defaultConfigFile.exists()) {
                if (defaultConfigFile.length() > MAX_CONFIG_FILE_BYTES) {
                    android.util.Log.w(
                        "HuanriStartup",
                        "default config too large ${defaultConfigFile.length()}B, skip read to avoid OOM",
                    )
                } else {
                    configJson = runCatching { defaultConfigFile.readText() }.getOrDefault("")
                }
            }
        }
        // 配置更新后重新校验数据库路径与版本。
        cardDatabase?.close()
        cardDatabase = null
        val preferences = getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
        monitorMode = preferences.getString(MODE_KEY, MODE_USAGE) ?: MODE_USAGE
        if (configJson.isBlank()) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (monitorMode == MODE_ACCESSIBILITY) {
            restoreAccessibilityUsageState(System.currentTimeMillis())
        }
        handler.removeCallbacks(monitorTask)
        lastEventTimestamp = System.currentTimeMillis()
        handler.post(monitorTask)
        if (intent?.action == ACTION_UPDATE && previousConfig.isNotBlank()) {
            handler.post { handleUpdatedRules(previousConfig) }
        }
        // 服务刚启动就直接跑一次测试广告
        val testMode = intent?.getStringExtra(EXTRA_TEST_MODE)
        if (!testMode.isNullOrBlank()) {
            val testConfig = intent.getStringExtra(EXTRA_TEST_CONFIG).orEmpty()
            handler.postDelayed({ runTestAdMode(testMode, testConfig) }, 600L)
        }
        android.util.Log.d(
            "HuanriStartup",
            "service onStartCommand ${System.currentTimeMillis() - startMs}ms configBytes=${configJson.length}",
        )
        return START_STICKY
    }

    private fun handleUpdatedRules(previousConfig: String) {
        val previousRules = JSONObject(previousConfig).optJSONArray("rules") ?: JSONArray()
        val previousById = mutableMapOf<Int, JSONObject>()
        for (index in 0 until previousRules.length()) {
            val rule = previousRules.optJSONObject(index) ?: continue
            previousById[rule.optInt("id")] = rule
        }
        val now = System.currentTimeMillis()
        var hasNewDurationRule = false
        for (rule in readRules()) {
            val ruleId = rule.optInt("id")
            if (previousById[ruleId]?.toString() == rule.toString()) continue
            firedDurationRules.remove(ruleId.toString())
            if (!rulePackages(rule).contains(foregroundPackage)) continue
            // 注意：配置更新（重装、保存资料、复习计数等都会触发）时不主动弹卡，
            // 只把新的时长规则纳入计时；"打开 App 时"提醒等用户下次真正进入时按冷却触发。
            if (ruleHasTrigger(rule, "afterMinutes")) {
                hasNewDurationRule = true
            }
        }
        if (hasNewDurationRule && foregroundPackage.isNotBlank()) {
            handleDurationRules(foregroundPackage, now)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        handler.removeCallbacks(monitorTask)
        adSlotArbiter.releaseAll()
        adSlotArbiter.resetCooldown()
        clearAdNotifications()
        closeReminder()
        removeRedPacket()
        removeDanmaku()
        cardDatabase?.close()
        cardDatabase = null
        if (activeInstance === this) activeInstance = null
        isRunning = false
        super.onDestroy()
    }

    private fun startAsForegroundService() {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        // 静默档：不显示状态栏图标、不横幅、无声，仅在通知抽屉折叠区出现
        val channel = NotificationChannel(
            NOTIFICATION_CHANNEL_ID,
            "后台运行（静默）",
            NotificationManager.IMPORTANCE_MIN,
        ).apply {
            description = "广告学习法后台监控时显示，静默不打扰"
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
            enableLights(false)
            lockscreenVisibility = Notification.VISIBILITY_SECRET
        }
        manager.createNotificationChannel(channel)
        // 清理旧渠道（其重要性可能被调高且无法修改）
        runCatching { manager.deleteNotificationChannel(LEGACY_CHANNEL_ID) }
    }

    private fun buildNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, NOTIFICATION_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(android.R.drawable.ic_menu_info_details)
            .setContentTitle("广告学习法正在运行")
            .setContentText("按你的规则准备轻量学习提醒")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .apply {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                    @Suppress("DEPRECATION")
                    setPriority(Notification.PRIORITY_MIN)
                }
            }
            .build()
    }

    private fun monitorUsage() {
        if (!Settings.canDrawOverlays(this)) return
        val now = System.currentTimeMillis()
        resetDailyUsageIfNeeded(now)
        resetDailyNotificationCountIfNeeded(now)
        if (monitorMode == MODE_ACCESSIBILITY) {
            if (foregroundPackage.isNotBlank()) {
                handleDurationRules(foregroundPackage, now)
                handleReviveRules(foregroundPackage, now)
                handleFloatingRules(foregroundPackage, now)
                handleDanmakuRules(foregroundPackage, now)
                // 通知放最后：上面的浮层广告已经占用槽位时本轮不再投放通知。
                handleNotificationRules(foregroundPackage, now)
            }
            return
        }
        val events = usageStatsManager.queryEvents(lastEventTimestamp, now)
        val event = UsageEvents.Event()
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val packageName = event.packageName ?: continue
            if (isScreenOffEvent(event.eventType)) {
                foregroundPackage = ""
                foregroundSince = 0L
                foregroundUsageAtSessionStart = 0L
            } else if (isResumedEvent(event.eventType)) {
                if (packageName != foregroundPackage) {
                    foregroundPackage = packageName
                    foregroundSince = event.timeStamp
                    foregroundUsageAtSessionStart = totalUsageToday(packageName, event.timeStamp)
                    handleOpenRules(packageName)
                }
            }
            lastEventTimestamp = maxOf(lastEventTimestamp, event.timeStamp + 1L)
        }
        lastEventTimestamp = maxOf(lastEventTimestamp, now)
        if (foregroundPackage.isNotBlank()) {
            handleDurationRules(foregroundPackage, now)
            handleReviveRules(foregroundPackage, now)
            handleFloatingRules(foregroundPackage, now)
            handleDanmakuRules(foregroundPackage, now)
            // 通知放最后：上面的浮层广告已经占用槽位时本轮不再投放通知。
            handleNotificationRules(foregroundPackage, now)
        }
    }

    @Suppress("DEPRECATION")
    private fun isResumedEvent(type: Int): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            type == UsageEvents.Event.ACTIVITY_RESUMED
        } else {
            type == UsageEvents.Event.MOVE_TO_FOREGROUND
        }
    }

    private fun isScreenOffEvent(type: Int): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && type == UsageEvents.Event.SCREEN_NON_INTERACTIVE

    private fun handleOpenRules(packageName: String) {
        val rule = readRules().firstOrNull {
            rulePackages(it).contains(packageName) && ruleHasTrigger(it, "onOpen")
        } ?: return
        triggerOpenRule(rule)
    }

    private fun triggerOpenRule(rule: JSONObject, bypassCooldown: Boolean = false) {
        val packages = rulePackages(rule)
        val now = System.currentTimeMillis()
        // 冷却时间由「打开 App 时」模式自己的配置决定，0 表示每次进入都触发
        val cooldownMs = modeConfig(rule, "onOpen", "cooldownSeconds", "openCooldownSeconds", 60)
            .coerceAtLeast(0) * 1000L
        val cooled = cooldownMs == 0L || packages.any { pkg ->
            now - (lastOpenReminderAt[pkg] ?: 0L) >= cooldownMs
        }
        if (!bypassCooldown && !cooled) return
        if (showReminder(rule)) {
            packages.forEach { lastOpenReminderAt[it] = now }
        }
    }

    /**
     * 插屏广告（使用时长 afterMinutes）。
     * 「直接显示资料」关闭（showContent=false）：只展示虚拟营销图（新人红包图，点击进统一详情页 showAdCard）。
     * 「直接显示资料」开启（showContent=true）：直接复用知识卡弹窗（buildReminderCard，与开屏共用同一套渲染），
     * 关闭方式 / 正文模糊处理等配置照常生效。
     */
    private fun showMidroll(rule: JSONObject): Boolean {
        if (reminderView != null) return false
        if (isQuietHours(System.currentTimeMillis())) return false
        if (!Settings.canDrawOverlays(this)) return false
        val showContent = modeConfigBool(rule, "afterMinutes", "showContent", false)
        val blurBody = modeConfigBool(rule, "afterMinutes", "blurBody", false)
        return if (showContent) showMidrollKnowledge(rule, blurBody) else showMidrollPromo(rule, blurBody)
    }

    /**
     * 插屏「直接显示资料」开启：小尺寸居中弹窗（带遮罩，宽约屏宽 86%、高最多 70% 屏高、超出可滚动），
     * 内容仍复用共享的知识卡渲染组件（createCardWebView / reminder_card.html，正文模糊处理逻辑不变），
     * 不再用开屏那套全屏知识卡；关闭方式沿用 afterMinutes 的 closePolicy。
     */
    private fun showMidrollKnowledge(rule: JSONObject, blurBody: Boolean): Boolean {
        if (reminderView != null) return false
        if (!Settings.canDrawOverlays(this)) return false
        if (!acquireAdSlot(AdSlotArbiter.Kind.CARD)) return false
        val card = chooseCard(rule) ?: run {
            adSlotArbiter.release(AdSlotArbiter.Kind.CARD)
            return false
        }
        val policy = closePolicyFor(rule, "afterMinutes")
        activeClosePolicy = policy
        val metrics = resources.displayMetrics
        val accent = 0xFF3D7778.toInt()
        val popupWidth = (metrics.widthPixels * 0.86f).toInt()
        // Two natural-height action rows plus safe corner margins; no overlay.
        val panelReserve = dp(44 + 24 + 2 + 4 + 12 + 8 + 8 + 14)
        val maxWebHeight = ((metrics.heightPixels * 0.70f).toInt() - panelReserve)
            .coerceAtLeast(dp(120))
        val overlay = FrameLayout(this).apply { setBackgroundColor(0x99000000.toInt()) }
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = roundedBackground(0xFFFFFFFF.toInt(), dp(24).toFloat())
            clipChildren = false
            setPadding(0, dp(6), 0, dp(6))
        }
        // A separate top row keeps close outside the title/text rectangle.
        // Margins clear the rounded corner without padding the action itself.
        val closeRow = LinearLayout(this).apply {
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
        }
        // 关闭方式的倒计时状态显示在「×」左侧，不占用正文面板。
        val countdownLabel = TextView(this).apply {
            textSize = 11f
            setTextColor(accent)
            visibility = View.GONE
        }
        closeRow.addView(countdownLabel, LinearLayout.LayoutParams(-2, -2).apply {
            marginEnd = dp(6)
        })
        val closeButton = TextView(this).apply {
            text = "×"
            textSize = 28f
            gravity = Gravity.CENTER
            setTextColor(accent)
            contentDescription = "关闭"
            includeFontPadding = false
            background = null
        }
        closeRow.addView(closeButton, LinearLayout.LayoutParams(dp(44), dp(44)))
        panel.addView(closeRow, LinearLayout.LayoutParams(-1, -2).apply {
            marginStart = dp(24)
            marginEnd = dp(24)
            topMargin = dp(8)
        })
        closeButton.setOnClickListener { closeReminder() }
        // 共享知识卡 WebView：答案区模糊/点击揭示、正文模糊处理都走既有逻辑
        var measured = false
        // 内容按 WebView 实际渲染高度包紧（最小 120dp），超过 70% 屏高时固定高度改为内部滚动
        val heightClient = object : android.webkit.WebViewClient() {
            override fun onPageFinished(view: WebView, url: String) {
                // #wrap 有 min-height:100% 会撑到当前 WebView 高度，不能用来量内容高度；
                // 改量 #content 的 scrollHeight，再加上 #wrap 的上下 padding(22px*2)。
                view.evaluateJavascript(
                    "(function(){var c=document.getElementById('content');" +
                        "if(!c) return 0;" +
                        "return c.scrollHeight + 44;})()"
                ) { value ->
                    if (measured) return@evaluateJavascript
                    val cssHeight = value?.trim()?.trim('"')?.toFloatOrNull()
                        ?: return@evaluateJavascript
                    if (cssHeight <= 0f) return@evaluateJavascript
                    measured = true
                    val density = resources.displayMetrics.density
                    val contentHeightPx = (cssHeight * density).toInt() + 1
                    val target = contentHeightPx.coerceIn(dp(120), maxWebHeight)
                    view.layoutParams = view.layoutParams.apply { height = target }
                    view.requestLayout()
                }
            }
        }
        val cardWeb = createCardWebView(
            card, showAll = false, blurBody = blurBody,
            webViewClient = heightClient,
            // 插屏直显与开屏/全屏同款标题匹配：标题用 .ad-title 清晰展示，
            // 只有标题之外的正文参与模糊，点击才展示。
            adStyle = "interstitial",
            exposureType = "midroll_knowledge",
        )
        reminderWebView = cardWeb
        panel.addView(cardWeb, LinearLayout.LayoutParams(-1, dp(120)))
        val separator = View(this).apply {
            setBackgroundColor(accent)
            layoutParams = LinearLayout.LayoutParams(-1, dp(2)).apply {
                topMargin = dp(4)
                marginStart = dp(18)
                marginEnd = dp(18)
            }
        }
        panel.addView(separator)
        if (policy.method != CLOSE_MANUAL) {
            separator.post {
                separator.pivotX = separator.width.toFloat()
                ObjectAnimator.ofFloat(separator, View.SCALE_X, 1f, 0f).apply {
                    duration = policy.seconds * 1000L
                    start()
                }
            }
        }
        val actionArea = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            setPadding(dp(18), dp(8), dp(18), dp(14))
        }
        val primaryButton = lightweightAction("✓ 已记住", accent)
        actionArea.addView(primaryButton, LinearLayout.LayoutParams(-2, -2))
        primaryButton.setOnClickListener { completeReview(rememberCard = true) }
        panel.addView(actionArea, LinearLayout.LayoutParams(-1, -2))
        reminderActionArea = actionArea
        reminderAccent = accent
        // 插屏「资料直显」的「已记住」与「×」都按关闭方式锁定/解锁，并显示倒计时状态。
        when (policy.method) {
            CLOSE_MANUAL -> Unit
            CLOSE_AUTO -> {
                closeButton.isEnabled = false
                closeButton.alpha = 0.55f
                primaryButton.isEnabled = false
                primaryButton.alpha = 0.55f
                countdownLabel.visibility = View.VISIBLE
                countdownLabel.text = "${policy.seconds} 秒后自动关闭"
                startCloseCountdown(
                    policy.seconds,
                    onTick = { remaining -> countdownLabel.text = "$remaining 秒后自动关闭" },
                    onFinish = { closeReminder() },
                )
            }
            CLOSE_COUNTDOWN -> {
                closeButton.isEnabled = false
                closeButton.alpha = 0.55f
                primaryButton.isEnabled = false
                primaryButton.alpha = 0.55f
                countdownLabel.visibility = View.VISIBLE
                countdownLabel.text = "${policy.seconds} 秒后可关闭"
                startCloseCountdown(
                    policy.seconds,
                    onTick = { remaining -> countdownLabel.text = "$remaining 秒后可关闭" },
                    onFinish = {
                        closeButton.isEnabled = true
                        closeButton.alpha = 1f
                        primaryButton.isEnabled = true
                        primaryButton.alpha = 1f
                        countdownLabel.visibility = View.GONE
                    },
                )
            }
        }
        overlay.addView(panel, FrameLayout.LayoutParams(popupWidth, -2).apply {
            gravity = Gravity.CENTER
        })
        windowManager.addView(overlay, overlayParams(touchable = true))
        reminderView = overlay
        reminderCard = card
        reviewEventSession = java.util.UUID.randomUUID().toString()
        reminderRule = rule
        reminderPopAnimated = true
        reminderPopupPanel = panel
        overlay.alpha = 0f
        overlay.post {
            overlay.animate().alpha(1f).setDuration(160).start()
            panel.scaleX = 0.85f
            panel.scaleY = 0.85f
            panel.animate()
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(200)
                .setInterpolator(android.view.animation.OvershootInterpolator(1.2f))
                .start()
        }
        return true
    }

    /** 插屏营销图不算知识曝光；用户点击后选一次卡进入应用内详情。 */
    private fun showMidrollPromo(rule: JSONObject, blurBody: Boolean): Boolean {
        if (!acquireAdSlot(AdSlotArbiter.Kind.CARD)) return false
        val ruleId = rule.optInt("id")
        val metrics = resources.displayMetrics
        val density = resources.displayMetrics.density
        val overlay = FrameLayout(this).apply { setBackgroundColor(0x99000000.toInt()) }
        val posterWidth = (minOf(metrics.widthPixels, metrics.heightPixels) *
            (if (metrics.widthPixels > metrics.heightPixels) 0.60f else 0.86f)).toInt()
        val poster = ImageView(this).apply {
            setImageResource(R.drawable.midroll_red_packet)
            scaleType = ImageView.ScaleType.FIT_CENTER
            adjustViewBounds = true
            setOnClickListener {
                // Marketing contains no knowledge preview: choose exactly once on tap.
                val selected = chooseCard(rule)
                closeReminder()
                if (selected != null) requestKnowledgeDetail(selected.optInt("id", -1))
                else Toast.makeText(this@ReminderMonitorService, "暂无可展示资料，请打开资料库查看。", Toast.LENGTH_LONG).show()
            }
        }
        overlay.addView(poster, FrameLayout.LayoutParams(posterWidth, -2).apply {
            gravity = Gravity.CENTER
        })
        val closePolicy = closePolicyFor(rule, "afterMinutes")
        val closeButton = TextView(this).apply {
            text = when (closePolicy.method) {
                CLOSE_MANUAL -> "关闭"
                CLOSE_AUTO -> "${closePolicy.seconds} 秒后自动关闭"
                else -> "${closePolicy.seconds} 秒后可关闭"
            }
            textSize = 14f
            gravity = Gravity.CENTER
            setTextColor(0xCCFFFFFF.toInt())
            setPadding(dp(28), dp(10), dp(28), dp(10))
            background = roundedBackground(0x33FFFFFF, dp(20).toFloat())
            isEnabled = closePolicy.method == CLOSE_MANUAL
            setOnClickListener { closeReminder() }
        }
        if (closePolicy.method != CLOSE_MANUAL) {
            startCloseCountdown(
                closePolicy.seconds,
                onTick = { remaining ->
                    closeButton.text = if (closePolicy.method == CLOSE_AUTO) {
                        "$remaining 秒后自动关闭"
                    } else {
                        "$remaining 秒后可关闭"
                    }
                },
                onFinish = {
                    if (closePolicy.method == CLOSE_AUTO) {
                        closeReminder()
                    } else {
                        closeButton.text = "关闭"
                        closeButton.isEnabled = true
                        closeButton.background =
                            roundedBackground(0x66FFFFFF.toInt(), dp(20).toFloat())
                    }
                },
            )
        }
        val landscape = metrics.widthPixels > metrics.heightPixels
        overlay.addView(closeButton, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            FrameLayout.LayoutParams.WRAP_CONTENT,
        ).apply {
            if (landscape) {
                gravity = Gravity.END or Gravity.CENTER_VERTICAL
                rightMargin = dp(20)
            } else {
                gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                bottomMargin = dp(56)
            }
        })
        windowManager.addView(overlay, overlayParams(touchable = true))
        reminderView = overlay
        reminderCard = null
        reminderRule = rule
        // 由小放大弹出
        overlay.alpha = 0f
        overlay.post {
            overlay.animate().alpha(1f).setDuration(160).start()
            poster.scaleX = 0.85f
            poster.scaleY = 0.85f
            poster.animate()
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(200)
                .setInterpolator(android.view.animation.OvershootInterpolator(1.2f))
                .start()
        }
        return true
    }

    /** 使用时长统计方式：cumulative=今日累计；continuous=本次连续。 */
    private fun usageStyle(rule: JSONObject, mode: String): String {
        val modeJson = ruleModes(rule).firstOrNull { it.optString("type") == mode }
            ?: return "cumulative"
        val config = modeJson.optJSONObject("config") ?: return "cumulative"
        return config.optString("usageStyle", "cumulative")
    }

    /** 计算规则命中的「使用时长」：累计看今天总时长，连续只看本次会话。 */
    private fun usageMsFor(
        rule: JSONObject,
        mode: String,
        packageName: String,
        now: Long,
    ): Long {
        val sessionStart = maxOf(foregroundSince, dayStartMillis(now))
        val sessionMs = (now - sessionStart).coerceAtLeast(0L)
        if (usageStyle(rule, mode) == "continuous") return sessionMs
        return if (monitorMode == MODE_ACCESSIBILITY) {
            (accessibilityUsageMs[packageName] ?: 0L) + sessionMs
        } else {
            foregroundUsageAtSessionStart + sessionMs
        }
    }

    private fun handleDurationRules(packageName: String, now: Long) {
        val rules = readRules().filter {
            rulePackages(it).contains(packageName) &&
                ruleHasTrigger(it, "afterMinutes")
        }
        for (rule in rules) {
            val ruleId = rule.optInt("id").toString()
            val requiredMs = modeConfig(rule, "afterMinutes", "minutes", "minutes", 30)
                .coerceAtLeast(1) * 60_000L
            val usageMs = usageMsFor(rule, "afterMinutes", packageName, now)
            if (usageMs < requiredMs) continue
            if (usageStyle(rule, "afterMinutes") == "continuous") {
                // 连续模式：每次会话到点可再触发，按冷却控制
                val cooldownMs = modeConfig(
                    rule, "afterMinutes", "cooldownSeconds", "openCooldownSeconds", 1800,
                ).coerceAtLeast(60) * 1000L
                val key = "afterMinutes:$ruleId"
                val last = lastContinuousFiredAt[key] ?: 0L
                if (now - last < cooldownMs) continue
                if (showMidroll(rule)) {
                    lastContinuousFiredAt[key] = now
                    return
                }
            } else {
                // 累计模式：每天只触发一次
                if (ruleId in firedDurationRules) continue
                if (monitorMode == MODE_ACCESSIBILITY) saveAccessibilityUsageState()
                if (showMidroll(rule)) {
                    firedDurationRules.add(ruleId)
                    return
                }
            }
        }
    }

    private fun totalUsageToday(packageName: String, timestamp: Long): Long {
        return usageStatsManager.queryUsageStats(
            UsageStatsManager.INTERVAL_DAILY,
            dayStartMillis(timestamp),
            timestamp,
        ).firstOrNull { it.packageName == packageName }?.totalTimeInForeground ?: 0L
    }

    // ---------------- 通知栏广告 ----------------

    private fun handleNotificationRules(packageName: String, now: Long) {
        if (packageName.isBlank()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        // 免打扰由全局设置控制（isQuietHours），这里不再单独判断
        if (packageName != adSessionPackage) {
            adSessionPackage = packageName
            adSessionStart.clear()
            adSessionDelayMs.clear()
        }
        val rules = readRules().filter {
            rulePackages(it).contains(packageName) && ruleHasTrigger(it, "notification")
        }
        for (rule in rules) {
            val ruleId = rule.optInt("id").toString()
            val dailyLimit = modeConfig(rule, "notification", "dailyLimit", "dailyLimit", 8)
            val sent = adNotificationCount[ruleId] ?: 0
            // dailyLimit <= 0 表示不限条数
            if (dailyLimit > 0 && sent >= dailyLimit) continue
            // 进入 App 后先随机等一段时间再发第一条（不再"一打开就弹"）
            val sessionStart = adSessionStart.getOrPut(ruleId) { now }
            val delayMs = adSessionDelayMs.getOrPut(ruleId) {
                val minSeconds = modeConfig(rule, "notification", "delayMinSeconds", "delayMinSeconds", 60)
                    .coerceAtLeast(10)
                val maxSeconds = modeConfig(rule, "notification", "delayMaxSeconds", "delayMaxSeconds", 300)
                    .coerceAtLeast(minSeconds)
                (minSeconds + Random().nextInt(maxSeconds - minSeconds + 1)) * 1000L
            }
            val firstDueAt = sessionStart + delayMs
            // 之后按间隔继续（间隔随机抖动 ±30%，像真实推送）
            val intervalMinutes = modeConfig(rule, "notification", "intervalMinutes", "openCooldownSeconds", 20)
                .coerceAtLeast(5)
            val intervalMs = (intervalMinutes * 60_000L *
                (0.7 + Random().nextDouble() * 0.6)).toLong()
            val last = lastAdNotificationAt[ruleId] ?: 0L
            val dueAt = if (last == 0L) firstDueAt else maxOf(firstDueAt, last + intervalMs)
            if (now < dueAt) continue
            if (postAdNotification(rule)) {
                lastAdNotificationAt[ruleId] = now
                adNotificationCount[ruleId] = sent + 1
                // 一次轮询最多发一条资料通知：其它到期规则留到下一次轮询，
                // 避免多个通知规则同时到期时一次性堆出一排广告。
                return
            }
        }
    }

    /**
     * 投放通知广告。bypassGates 只给「立即测试」用：与真实触发共用同一渲染路径，
     * 但绕过全局互斥与最小间隔，保证测试入口一定能看到通知。
     */
    private fun postAdNotification(rule: JSONObject, bypassGates: Boolean = false): Boolean {
        // 通知不与屏幕上的浮层叠投。以实际浮层视图为准，而不是 arbiter 的持有状态：
        // 槽位残留/未释放时不能把无浮层状态下的正常通知也拦掉。
        if (!bypassGates && hasVisibleAdOverlay()) return false
        // 全局 60 秒最小间隔只约束「上一个广告关闭后」的时间，不影响无广告状态下的正常投放。
        if (!bypassGates && adSlotArbiter.isWithinCooldown()) return false
        if (isQuietHours(System.currentTimeMillis())) return false
        // 通知展示既有资料正文。
        val contentCard = chooseCard(rule)
        // 规则里还有卡片但都在「已记住」冷却期：这次不推送，避免点开没有可展示的卡
        if (contentCard == null && cardDb().count() > 0) return false
        return try {
            ensureAdChannel()
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val cardId = contentCard?.optInt("id") ?: -1
            if (cardId < 0) return false
            // 每条通知分配独立 id 与独立 requestCode：FLAG_UPDATE_CURRENT 只更新自己那条
            // PendingIntent 的 extras，旧通知仍按自己的 cardId 打开对应详情。
            adNotificationId += 1
            val notifyId = adNotificationId
            val intent = DetailRequests.intent(this, cardId)
            val pending = PendingIntent.getActivity(
                this,
                AD_REQUEST_CODE_BASE + notifyId,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val cardContent = contentCard?.optString("content").orEmpty()
            // 纯文本展示：标题取第一行，剩余正文同时写进 subText 与 contentText
            // （折叠态 / 展开态 / BigText 都能看到），答案区也保留，不再只剩标题一行。
            // 不再出现「点击查看答案/点击查看详情」这类提示，正文为空时只保留标题。
            val plainLines = plainTextLines(cardContent, includeAnswers = true)
            val title: String
            val body: String
            if (plainLines.isEmpty()) {
                title = AD_NOTIFICATION_TITLES.random()
                body = ""
            } else {
                val firstLine = plainLines.first()
                title = firstLine.take(32).trim()
                val rest = ArrayList<String>()
                if (firstLine.length > 32) rest.add(firstLine.substring(32).trim())
                rest.addAll(plainLines.drop(1))
                body = rest.filter { it.isNotBlank() }.joinToString(" ")
            }
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, AD_CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            builder
                .setSmallIcon(android.R.drawable.ic_menu_info_details)
                .setContentTitle(title)
                .setAutoCancel(true)
                .setContentIntent(pending)
            if (body.isNotEmpty()) {
                // 小米 / HyperOS 折叠态显示的是 title + subText：剩余内容优先放到 subText，
                // 同时保留 contentText 与 BigTextStyle，展开后也是同一段完整内容。
                builder.setSubText(body)
                builder.setContentText(body)
                builder.setStyle(Notification.BigTextStyle().bigText(body))
            }
            val notification = builder.build()
            android.util.Log.d(
                "Huanri",
                "notify title=${title.length} sub=${body.length} body=$body",
            )
            manager.notify(notifyId, notification)
            activeAdNotificationIds.add(notifyId)
            // 通知投放不是「广告关闭」，不启动全局最小间隔；否则第一条通知发出后
            // 会把后续通知全部挡住 60 秒，无浮层状态下看起来像通知完全不出现。
            true
        } catch (error: Exception) {
            false
        }
    }

    /** 屏幕上是否真的有浮层广告：通知门禁以实际视图为准，避免槽位残留误拦。 */
    private fun hasVisibleAdOverlay(): Boolean =
        reminderView != null || redPacketView != null || danmakuView != null

    /** 浮层广告占用屏幕时收起此前投放的通知广告，避免通知与浮层叠在一起。 */
    private fun clearAdNotifications() {
        if (activeAdNotificationIds.isEmpty()) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        for (id in activeAdNotificationIds) {
            runCatching { manager.cancel(id) }
        }
        activeAdNotificationIds.clear()
    }

    private fun ensureAdChannel() {        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(AD_CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            AD_CHANNEL_ID,
            "广告推送",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "通知栏广告：点开是学习资料"
            setShowBadge(true)
        }
        manager.createNotificationChannel(channel)
    }

    /** 读取某触发模式的布尔配置项。 */
    private fun modeConfigBool(
        rule: JSONObject,
        trigger: String,
        key: String,
        fallback: Boolean,
    ): Boolean {
        val mode = ruleModes(rule).firstOrNull { it.optString("type") == trigger }
            ?: return fallback
        val config = mode.optJSONObject("config") ?: return fallback
        return if (config.has(key)) config.optBoolean(key, fallback) else fallback
    }

    /** 答案区开围栏：`::: answer`。 */
    private val answerOpenRegex = Regex("^\\s*:::\\s*answer\\b", RegexOption.IGNORE_CASE)

    /** 答案区围栏行（开围栏 `::: answer` 与合围栏 `:::` 都算）。 */
    private val answerFenceRegex = Regex("^:::\\s*(answer)?\\s*$", RegexOption.IGNORE_CASE)

    /** 正文是否包含答案区。 */
    private fun hasAnswerBlocks(source: String): Boolean =
        source.lineSequence().any { answerOpenRegex.containsMatchIn(it) }

    /** 去掉正文里的答案区（通知/弹幕/气泡等纯文本预览用，避免剧透）。 */
    private fun stripAnswerBlocks(source: String): String {
        val out = StringBuilder()
        var inAnswer = false
        for (line in source.replace("\r\n", "\n").split('\n')) {
            val trimmed = line.trim()
            if (!inAnswer && answerOpenRegex.containsMatchIn(trimmed)) {
                inAnswer = true
                continue
            }
            if (inAnswer && trimmed == ":::") {
                inAnswer = false
                continue
            }
            if (!inAnswer) out.append(line).append('\n')
        }
        return out.toString().trim()
    }

    /**
     * 把 Markdown 正文转成纯文本行：标题/列表/代码块围栏/引用/图片等标记去掉，
     * 保留完整文字；[includeAnswers] 为 true 时答案区（`::: answer ... :::`）也按普通正文保留，
     * 不会出现「只剩标题一行」的情况（弹幕/通知/气泡等纯文本展示共用）。
     */
    private fun plainTextLines(source: String, includeAnswers: Boolean = false): List<String> {
        val stripped = if (includeAnswers) {
            source.replace("\r\n", "\n")
                .replace('\r', '\n')
                .replace("\u2028", "\n")
                .replace("\u2029", "\n")
        } else {
            stripAnswerBlocks(source)
        }
        if (stripped.isBlank()) return emptyList()
        val result = ArrayList<String>()
        var inCode = false
        val normalized = stripped
            .replace("\r\n", "\n")
            .replace('\r', '\n')
            .replace('\u2028', '\n')
            .replace('\u2029', '\n')
        for (rawLine in normalized.split('\n')) {
            val trimmed = rawLine.trim()
            // 答案区围栏行本身不是正文：开/合围栏都跳过，围栏里的内容照常当正文
            if (answerFenceRegex.matches(trimmed)) continue
            if (trimmed.startsWith("```") || trimmed.startsWith("~~~")) {
                inCode = !inCode
                continue
            }
            if (!inCode && Regex("^([-*_]\\s*){3,}$").matches(trimmed)) continue
            if (!inCode && trimmed.isNotEmpty() && trimmed.all { it in "|-: " }) continue
            var line = trimmed
            if (!inCode) {
                line = line
                    .replace(Regex("^#{1,6}\\s*"), "")
                    .replace(Regex("^>\\s?"), "")
                    .replace(Regex("^[-*+]\\s+\\[[ xX]]\\s+"), "")
                    .replace(Regex("^[-*+]\\s+"), "")
                    .replace(Regex("^\\d+[.)]\\s+"), "")
            }
            line = line
                .replace(Regex("@\\[(video|audio)]\\([^)]*\\)"), " ")
                .replace(Regex("!\\[[^\\]]*]\\([^)]*\\)"), " ")
                .replace(Regex("\\[([^\\]]*)]\\([^)]*\\)"), "$1")
            if (!inCode) {
                line = line.replace(Regex("[`*_~]+"), "").replace("|", " ")
            }
            line = line
                .replace(Regex("[\\s\\u00A0\\u2028\\u2029]+"), " ")
                .trim()
            if (line.isNotEmpty()) result.add(line)
        }
        return result
    }

    /**
     * 把 Markdown 正文压成一行完整纯文本（不截断、不带提示语）。
     * [includeAnswers] 为 true 时答案区也保留为普通正文（弹幕要显示整条内容，不再只剩标题）。
     */
    private fun plainText(source: String, includeAnswers: Boolean = false): String =
        plainTextLines(source, includeAnswers).joinToString(" ")

    /** 取前若干字作为悬浮气泡文案；内容为空返回空串，不硬塞提示语。 */
    private fun plainPreview(source: String, maxLength: Int): String {
        val text = plainText(source)
        return if (text.length > maxLength) text.take(maxLength) + "…" else text
    }

    private fun resetDailyNotificationCountIfNeeded(timestamp: Long) {
        val calendar = Calendar.getInstance().apply { timeInMillis = timestamp }
        val dateKey = "${calendar.get(Calendar.YEAR)}-${calendar.get(Calendar.DAY_OF_YEAR)}"
        if (dateKey == notificationDateKey) return
        notificationDateKey = dateKey
        adNotificationCount.clear()
        redPacketCount.clear()
    }

    // ---------------- 悬浮广告（红包） ----------------

    private fun handleFloatingRules(packageName: String, now: Long) {
        if (packageName.isBlank()) return
        if (!Settings.canDrawOverlays(this)) return
        // 多 App 方案：红包只属于弹出时所在的那个 App；切走到别的 App 就收起，
        // 回到原 App 且未点击时重新出现（不重新计时）。
        if (redPacketView != null && redPacketPackage != packageName) removeRedPacket()
        if (redPacketView != null) return
        if (packageName != adSessionPackage) {
            adSessionPackage = packageName
            redPacketSessionStart.clear()
            redPacketSessionDelay.clear()
        }
        val rules = readRules().filter {
            rulePackages(it).contains(packageName) && ruleHasTrigger(it, "floating")
        }
        for (rule in rules) {
            val ruleId = rule.optInt("id").toString()
            val dailyLimit = modeConfig(rule, "floating", "dailyLimit", "dailyLimit", 8)
            val sent = redPacketCount[ruleId] ?: 0
            // dailyLimit <= 0 表示不限条数
            if (dailyLimit > 0 && sent >= dailyLimit) continue
            val sessionStart = redPacketSessionStart.getOrPut(ruleId) { now }
            val delayMs = redPacketSessionDelay.getOrPut(ruleId) {
                val minSeconds = modeConfig(rule, "floating", "delayMinSeconds", "delayMinSeconds", 60)
                    .coerceAtLeast(10)
                val maxSeconds = modeConfig(rule, "floating", "delayMaxSeconds", "delayMaxSeconds", 300)
                    .coerceAtLeast(minSeconds)
                (minSeconds + Random().nextInt(maxSeconds - minSeconds + 1)) * 1000L
            }
            val firstDueAt = sessionStart + delayMs
            val intervalMinutes = modeConfig(rule, "floating", "intervalMinutes", "openCooldownSeconds", 20)
                .coerceAtLeast(5)
            val intervalMs = (intervalMinutes * 60_000L *
                (0.7 + Random().nextDouble() * 0.6)).toLong()
            val last = lastRedPacketAt[ruleId] ?: 0L
            val dueAt = if (last == 0L) firstDueAt else maxOf(firstDueAt, last + intervalMs)
            if (now < dueAt) continue
            // 「直接显示资料」：气泡文案换成真实卡片内容
            val showContent = modeConfigBool(rule, "floating", "showContent", false)
            val card = chooseCard(rule) ?: continue
            val bubbleText = if (showContent) plainPreview(card.optString("content"), 16).takeIf { it.isNotBlank() } else null
            val bubbleStyle = resolveBubbleStyle(rule)
            showRedPacket(ruleId, bubbleText, bubbleStyle, card.optInt("id", -1))
            return
        }
    }

    /**
     * 悬浮气泡「收起态」的样式（老板 2026-12-17 拍板方案 B，贴近拼多多原文案）：
     * 只决定气泡外观；点击以已绑定真实ID打开应用内详情。
     * 配置在 floating 模式的 config.bubbleStyle：green / pill / orangeRound / redPacket。
     */
    private fun resolveBubbleStyle(rule: JSONObject?): String {
        val configured = if (rule != null) {
            modeConfigString(rule, "floating", "bubbleStyle", "bubbleStyle", "green")
        } else {
            "green"
        }
        val style = when (configured) {
            "pill" -> "pill"
            "orangeRound" -> "orangeRound"
            "redPacket" -> "redPacket"
            "random" -> listOf("green", "pill", "orangeRound").random()
            else -> "green"
        }
        return style
    }

    /**
     * 在目标 App 内飘出悬浮知识气泡：
     * 气泡一开始贴侧边，点击进入Flutter详情，不再创建第二套浮层详情。
     */
    private fun showRedPacket(
        ruleId: String,
        bubbleOverride: String? = null,
        bubbleStyle: String = "green",
        cardId: Int,
    ): Boolean {
        fun dp(value: Int) = floatingDp(value)
        redPacketCloseButton = null
        // 旧气泡还在时先清掉，保证测试/重新出现都能看到
        if (redPacketView != null) removeRedPacket()
        if (!Settings.canDrawOverlays(this)) {
            Toast.makeText(this, "悬浮失败：没有悬浮窗权限", Toast.LENGTH_SHORT).show()
            return false
        }
        if (!acquireAdSlot(AdSlotArbiter.Kind.FLOATING)) return false
        val bitmap = loadRedPacketBitmap() ?: run {
            adSlotArbiter.release(AdSlotArbiter.Kind.FLOATING)
            Toast.makeText(this, "悬浮失败：缺少图片资源", Toast.LENGTH_SHORT).show()
            return false
        }
        return try {
            val metrics = resources.displayMetrics
            // 收起态按 bubbleStyle 三选一（老板拍板方案 B，贴近参考图文案，数字为示例显示、不做真钱账）
            val circle: View
            var circleWidth: Int
            var circleHeight: Int
            when (bubbleStyle) {
                "pill" -> {
                    circle = buildPillBubble(metrics.widthPixels - dp(24))
                    circleWidth = measureBubbleWidth(circle, metrics.widthPixels - dp(24))
                    circleHeight = dp(34)
                }
                "redPacket" -> {
                    circle = buildIndependentRedPacketBubble(bitmap)
                    circleWidth = dp(84)
                    circleHeight = dp(84)
                }
                "orangeRound" -> {
                    circle = buildOrangeRoundBubble()
                    circleWidth = dp(80)
                    circleHeight = dp(80)
                }
                else -> {
                    circle = buildGreenBubble(bitmap, bubbleOverride)
                    circleWidth = dp(84)
                    circleHeight = dp(84)
                }
            }
            // 现有逻辑里 `circleSize` 是「吸附/收起/缩边」用的主宽度；胶囊是横向的，
            // 宽度和高度分开记（redPacketBubbleWidth / Height），吸边定位按宽度算。
            redPacketBubbleWidth = circleWidth
            redPacketBubbleHeight = circleHeight
            val container = FrameLayout(this).apply {
                addView(circle, FrameLayout.LayoutParams(circleWidth, circleHeight))
            }
            val params = WindowManager.LayoutParams(
                circleWidth,
                circleHeight,
                overlayWindowType(),
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                    WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                // Add at the final edge position; never flash at x=20 first.
                x = floatingEdgeX(false, circleWidth)
                y = floatingY((metrics.heightPixels * 0.18f).toInt(), circleHeight)
            }
            windowManager.addView(container, params)
            redPacketView = container
            if (bubbleStyle == "green" && !bubbleOverride.isNullOrBlank()) {
                val exposureSession = java.util.UUID.randomUUID().toString()
                var exposed = false
                container.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
                    override fun onPreDraw(): Boolean {
                        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
                        val lock = getSystemService(Context.KEYGUARD_SERVICE) as android.app.KeyguardManager
                        if (!exposed && container.isShown && container.isAttachedToWindow && power.isInteractive && !lock.isKeyguardLocked) {
                            exposed = true
                            container.post {
                                if (redPacketView === container) runCatching { cardDb().recordExposure(cardId, "floating_preview", exposureSession) }.onFailure { exposed = false }
                            }
                        }
                        return true
                    }
                })
            }
            redPacketCircleView = circle
            redPacketParams = params
            floatingCardId = cardId
            floatingDetailRequested = false
            floatingRightEdge = false
            redPacketPackage = foregroundPackage
            redPacketRuleId = ruleId
            // 收起态：拖拽换位置 + 轻点展开知识卡
            // 绿色气泡右下角的 ✕ 是气泡内的子 View，自带点击事件（关闭并冷却），
            // 这里用 hasClickableChild 让触摸优先落到 ✕ 上，其余区域仍走「拖拽 / 轻点」。
            val dragSlop = dp(8)
            var startX = 0
            var startY = 0
            var downRawX = 0f
            var downRawY = 0f
            var dragging = false
            container.setOnTouchListener { view, event ->
                if (event.actionMasked == MotionEvent.ACTION_DOWN && isTapOnCloseButton(event)) {
                    // 命中 ✕：由 ✕ 自己的 OnClickListener 处理（关闭 + 冷却），不再展开/拖拽
                    return@setOnTouchListener false
                }
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        downRawX = event.rawX
                        downRawY = event.rawY
                        startX = params.x
                        startY = params.y
                        dragging = false
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = (event.rawX - downRawX).toInt()
                        val dy = (event.rawY - downRawY).toInt()
                        if (!dragging &&
                            (kotlin.math.abs(dx) > dragSlop || kotlin.math.abs(dy) > dragSlop)
                        ) {
                            dragging = true
                        }
                        if (dragging) {
                            params.x = startX + dx
                            params.y = startY + dy
                            runCatching { windowManager.updateViewLayout(container, params) }
                        }
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        if (dragging) {
                            snapRedPacketToEdge(container, params)
                        } else {
                            openFloatingDetail()
                        }
                        true
                    }
                    MotionEvent.ACTION_CANCEL -> true
                    else -> false
                }
            }
            true
        } catch (error: Exception) {
            adSlotArbiter.release(AdSlotArbiter.Kind.FLOATING)
            android.util.Log.e("Huanri", "showRedPacket failed", error)
            false
        }
    }

    // ---------------- 悬浮气泡三种收起态外观（老板 2026-12-17 拍板方案 B：贴近拼多多原文案） ----------------

    /**
     * 绿色气泡：白底绿框圆角卡片「滑1次 / 得余额」+ 下方绿色圆角按钮「滑5次得」+ 内嵌小红包图标，右上角 ✕。
     * 文案走方案 B 原样保留；点整块打开已绑定资料详情，点 ✕ 关闭。
     * [bubbleOverride] 为「直接显示资料」（showContent）时用于替换标题（真实卡片内容）。
     */
    private fun buildGreenBubble(
        packetBitmap: android.graphics.Bitmap,
        bubbleOverride: String? = null,
    ): View {
        fun dp(value: Int) = floatingDp(value)
        val card = FrameLayout(this)
        // 白底绿框圆角卡片
        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            background = roundedBackground(0xFFFFFFFF.toInt(), dp(12).toFloat(), 0xFF22A06B.toInt())
            setPadding(dp(6), dp(5), dp(6), dp(5))
        }
        val titleLine1 = if (bubbleOverride != null && bubbleOverride.isNotBlank()) {
            // 「直接显示资料」：标题换成真实卡片内容（限制 2 行）
            bubbleOverride
        } else {
            "滑1次"
        }
        body.addView(TextView(this).apply {
            text = titleLine1
            textSize = 13f * 0.8f
            gravity = Gravity.CENTER
            setTextColor(0xFF1A1A1A.toInt())
            maxLines = 2
            ellipsize = android.text.TextUtils.TruncateAt.END
            includeFontPadding = false
            typeface = Typeface.DEFAULT_BOLD
        }, LinearLayout.LayoutParams(-1, -2))
        body.addView(TextView(this).apply {
            text = "得余额"
            textSize = 13f * 0.8f
            gravity = Gravity.CENTER
            setTextColor(0xFF1A1A1A.toInt())
            includeFontPadding = false
            typeface = Typeface.DEFAULT_BOLD
        }, LinearLayout.LayoutParams(-1, -2))
        // 底部绿色圆角按钮：内嵌小红包图标（复用 red_packet.png，YT 图）+「滑5次得」
        val button = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = roundedBackground(0xFF22A06B.toInt(), dp(9).toFloat())
            setPadding(dp(4), dp(3), dp(6), dp(3))
        }
        button.addView(ImageView(this).apply {
            setImageBitmap(packetBitmap)
            scaleType = ImageView.ScaleType.FIT_CENTER
        }, LinearLayout.LayoutParams(dp(12), dp(12)).apply { rightMargin = dp(3) })
        button.addView(TextView(this).apply {
            text = "滑5次得"
            textSize = 11f * 0.8f
            setTextColor(0xFFFFFFFF.toInt())
            includeFontPadding = false
            typeface = Typeface.DEFAULT_BOLD
        }, LinearLayout.LayoutParams(-2, -2))
        body.addView(button, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(4) })
        card.addView(body, FrameLayout.LayoutParams(-1, -1))

        // 右上角 ✕：关闭并冷却（沿用现有 removeRedPacket：移除 + 计数/下次间隔照旧）
        val close = TextView(this).apply {
            text = "✕"
            textSize = 11f * 0.8f
            gravity = Gravity.CENTER
            setTextColor(0xFFFFFFFF.toInt())
            includeFontPadding = false
            background = roundedBackground(0xFF9AA4A2.toInt(), dp(99).toFloat())
            setPadding(dp(6), dp(4), dp(6), dp(4))
            contentDescription = "关闭"
            setOnClickListener { removeRedPacket() }
        }
        card.clipChildren = false
        card.clipToPadding = false
        card.addView(
            close,
            FrameLayout.LayoutParams(dp(28), dp(28), Gravity.TOP or Gravity.END).apply {
                topMargin = dp(2)
                rightMargin = dp(2)
            },
        )
        redPacketCloseButton = close
        return card
    }

    /**
     * 浅黄胶囊「余额0.11元 >」：浅黄底、橙红字、右侧 > 箭头。
     * 点胶囊打开已绑定资料的Flutter详情。
     * 数字 0.11 为示例显示，不做真钱账（方案 B）。
     */
    private fun buildPillBubble(maxWidth: Int): View {
        fun dp(value: Int) = floatingDp(value)
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = roundedBackground(0xFFFFF7CC.toInt(), dp(99).toFloat(), 0xFFFFD666.toInt())
            setPadding(dp(12), 0, dp(8), 0)
        }
        row.addView(TextView(this).apply {
            text = "余额0.11元"
            textSize = 13f * 0.8f
            setTextColor(0xFFFF5722.toInt())
            includeFontPadding = false
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
        }, LinearLayout.LayoutParams(-2, -2))
        row.addView(TextView(this).apply {
            text = ">"
            textSize = 15f * 0.8f
            setTextColor(0xFFFF5722.toInt())
            includeFontPadding = false
            typeface = Typeface.DEFAULT_BOLD
            setPadding(dp(4), 0, 0, 0)
        }, LinearLayout.LayoutParams(-2, -2))
        row.measure(
            View.MeasureSpec.makeMeasureSpec(maxWidth, View.MeasureSpec.AT_MOST),
            View.MeasureSpec.makeMeasureSpec(dp(48), View.MeasureSpec.AT_MOST),
        )
        row.layoutParams = FrameLayout.LayoutParams(row.measuredWidth.coerceAtMost(maxWidth), dp(34))
        return row
    }

    private fun measureBubbleWidth(view: View, maxWidth: Int): Int {
        fun dp(value: Int) = floatingDp(value)
        view.measure(
            View.MeasureSpec.makeMeasureSpec(maxWidth, View.MeasureSpec.AT_MOST),
            View.MeasureSpec.makeMeasureSpec(dp(48), View.MeasureSpec.AT_MOST),
        )
        return view.measuredWidth.coerceAtMost(maxWidth)
    }

    /** 独立红包样式复用仓库红包图，不叠加在其他气泡样式上。 */
    private fun buildIndependentRedPacketBubble(packetBitmap: android.graphics.Bitmap): View =
        ImageView(this).apply {
            setImageBitmap(packetBitmap)
            scaleType = ImageView.ScaleType.FIT_CENTER
            background = roundedBackground(0xFFFFF4E5.toInt(), floatingDp(99).toFloat())
            setPadding(floatingDp(6), floatingDp(6), floatingDp(6), floatingDp(6))
        }

    /**
     * 橙色圆「看02:29 / 得8000」：橙圆 + 浅黄边 + 左上高光 + 右上红点徽标；
     * 内两行：白字「看02:29」+ 米黄底橙字「得8000」。
     * 「看02:29」先做静态显示（假倒计时，不做真倒计时）；右上红点显示一个红点。
     * 点圆打开已绑定资料的Flutter详情。
     */
    private fun buildOrangeRoundBubble(): View {
        fun dp(value: Int) = floatingDp(value)
        val circle = FrameLayout(this)
        // 橙色圆底 + 浅黄边
        circle.background = roundedBackground(0xFFFF6A00.toInt(), dp(99).toFloat(), 0xFFFFE08A.toInt())
        // 左上高光（小白色椭圆，透明度低）
        circle.addView(View(this).apply {
            background = roundedBackground(0x66FFFFFF.toInt(), dp(99).toFloat())
        }, FrameLayout.LayoutParams(dp(26), dp(14), Gravity.TOP or Gravity.START).apply {
            topMargin = dp(7)
            leftMargin = dp(10)
        })
        // 两行文字：白字「看02:29」+ 米黄底橙字「得8000」
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        column.addView(TextView(this).apply {
            text = "看02:29"
            textSize = 11f * 0.8f
            setTextColor(0xFFFFFFFF.toInt())
            includeFontPadding = false
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
        }, LinearLayout.LayoutParams(-2, -2))
        column.addView(TextView(this).apply {
            text = "得8000"
            textSize = 11f * 0.8f
            setTextColor(0xFFE85A00.toInt())
            includeFontPadding = false
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            background = roundedBackground(0xFFFFF3D6.toInt(), dp(6).toFloat())
            setPadding(dp(6), dp(1), dp(6), dp(1))
        }, LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(2) })
        circle.addView(column, FrameLayout.LayoutParams(-2, -2, Gravity.CENTER))
        // 右上红点徽标（画一个红点，不显示数字）
        circle.addView(View(this).apply {
            background = roundedBackground(0xFFFF3B30.toInt(), dp(99).toFloat())
        }, FrameLayout.LayoutParams(dp(10), dp(10), Gravity.TOP or Gravity.END).apply {
            topMargin = dp(4)
            rightMargin = dp(4)
        })
        return circle
    }

    /** 收起态 ✕ 命中判断：只有按下点落在 ✕ 按钮的可见范围内才交给它自己的点击事件。 */
    private fun isTapOnCloseButton(event: MotionEvent): Boolean {
        val close = redPacketCloseButton ?: return false
        if (!close.isShown) return false
        val loc = IntArray(2)
        close.getLocationOnScreen(loc)
        val x = event.rawX
        val y = event.rawY
        return x >= loc[0] && x <= loc[0] + close.width &&
            y >= loc[1] && y <= loc[1] + close.height
    }

    /** 松手后吸附到最近的左右边缘（防越界，带平移动画）。 */
    /** 弹幕广告：目标 App 内按配置飘过几条知识弹幕（真实触发入口）。 */
    private fun handleDanmakuRules(packageName: String, now: Long) {
        if (packageName.isBlank()) return
        if (!Settings.canDrawOverlays(this)) return
        if (danmakuView != null) return
        if (packageName != danmakuSessionPackage) {
            danmakuSessionPackage = packageName
            danmakuSessionStart.clear()
            danmakuSessionDelay.clear()
        }
        val rules = readRules().filter {
            rulePackages(it).contains(packageName) && ruleHasTrigger(it, "danmaku")
        }
        for (rule in rules) {
            if (triggerDanmakuRule(rule, now, bypassGates = false)) return
        }
    }

    /**
     * 触发一条规则的弹幕：真实触发与「立即测试」共用同一入口。
     * [bypassGates] 仅供手动测试：把免打扰、每日条数、随机延迟/间隔等门槛开关为绕过，
     * 其余流程（按规则数据源抽卡并遵守「已记住」冷却、渲染、计数/冷却状态记录）与真实触发完全一致。
     */
    private fun triggerDanmakuRule(
        rule: JSONObject,
        now: Long = System.currentTimeMillis(),
        bypassGates: Boolean = false,
    ): Boolean {
        if (danmakuView != null) return false
        if (!Settings.canDrawOverlays(this)) return false
        val ruleId = rule.optInt("id").toString()
        if (!bypassGates) {
            if (isQuietHours(now)) return false
            val dailyLimit = modeConfig(rule, "danmaku", "dailyLimit", "dailyLimit", 12)
            val sent = danmakuCount[ruleId] ?: 0
            // dailyLimit <= 0 表示不限条数
            if (dailyLimit > 0 && sent >= dailyLimit) return false
            val sessionStart = danmakuSessionStart.getOrPut(ruleId) { now }
            val delayMs = danmakuSessionDelay.getOrPut(ruleId) {
                val minSeconds =
                    modeConfig(rule, "danmaku", "delayMinSeconds", "delayMinSeconds", 30)
                        .coerceAtLeast(10)
                val maxSeconds =
                    modeConfig(rule, "danmaku", "delayMaxSeconds", "delayMaxSeconds", 120)
                        .coerceAtLeast(minSeconds)
                (minSeconds + Random().nextInt(maxSeconds - minSeconds + 1)) * 1000L
            }
            val firstDueAt = sessionStart + delayMs
            val intervalMinutes =
                modeConfig(rule, "danmaku", "intervalMinutes", "openCooldownSeconds", 10)
                    .coerceAtLeast(3)
            val intervalMs = (intervalMinutes * 60_000L *
                (0.7 + Random().nextDouble() * 0.6)).toLong()
            val last = lastDanmakuAt[ruleId] ?: 0L
            val dueAt = if (last == 0L) firstDueAt else maxOf(firstDueAt, last + intervalMs)
            if (now < dueAt) return false
        }
        if (!showDanmaku(rule, bypassGates)) return false
        lastDanmakuAt[ruleId] = now
        danmakuCount[ruleId] = (danmakuCount[ruleId] ?: 0) + 1
        return true
    }

    /** 渲染一批知识弹幕：单个自定义 View 用 Canvas 每帧统一绘制，避免多 TextView 重建/测量卡顿。 */
    private fun showDanmaku(rule: JSONObject, bypassGates: Boolean = false): Boolean {
        if (danmakuView != null) return false
        if (!Settings.canDrawOverlays(this)) return false
        if (!bypassGates && isQuietHours(System.currentTimeMillis())) return false
        if (!acquireAdSlot(AdSlotArbiter.Kind.DANMAKU)) return false
        return try {
            val metrics = resources.displayMetrics
            val opacity =
                (modeConfig(rule, "danmaku", "opacity", "opacity", 80).coerceIn(20, 100)) / 100f
            val fontSize =
                modeConfig(rule, "danmaku", "fontSize", "fontSize", 18).coerceIn(12, 30)
            val speed = modeConfig(rule, "danmaku", "speed", "speed", 2)
            val position =
                modeConfigString(rule, "danmaku", "position", "position", "bottom")
            val count = modeConfig(rule, "danmaku", "count", "count", 1).coerceIn(1, 6)
            // 复用 chooseCard 的多张入口，遵守规则数据源与「已记住」冷却，不再直接读全量卡片
            val cards = chooseCards(rule, count)
            if (cards.isEmpty()) {
                adSlotArbiter.release(AdSlotArbiter.Kind.DANMAKU)
                return false
            }
            val fontPx = TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_SP, fontSize.toFloat(), metrics,
            )
            // 测量与绘制共用 DanmakuLayer 里的同一个 TextPaint（同字体、同字号），
            // 避免宽度不一致导致文字被提前裁掉或只显示一部分。
            val layer = DanmakuLayer(this).apply {
                this.opacity = opacity
                this.textSizePx = fontPx
            }
            val textHeight = layer.textHeightPx()
            val laneHeight = (textHeight + dp(10)).toInt().coerceAtLeast(dp(24))
            layer.laneHeight = laneHeight
            val desiredLanes = maxOf(3, minOf(cards.size, MAX_DANMAKU_LANES))
            val trackHeight: Int
            val trackTop: Int
            when (position) {
                "top" -> {
                    trackHeight = laneHeight * desiredLanes
                    trackTop = dp(64)
                }
                "full" -> {
                    // 全屏：轨道区从状态栏下方一直铺到接近屏幕底部，不再只占屏幕上半部分
                    trackTop = dp(64)
                    trackHeight = (metrics.heightPixels - dp(64) - dp(80))
                        .coerceAtLeast(laneHeight * 6)
                }
                else -> {
                    trackHeight = laneHeight * desiredLanes
                    trackTop = (metrics.heightPixels - trackHeight - dp(170))
                        .coerceAtLeast(dp(80))
                }
            }
            val laneCount = minOf(trackHeight / laneHeight, MAX_DANMAKU_LANES).coerceAtLeast(1)
            // 轨道随机分配：先从候选轨道里随机不放回地抽取（同一屏内不撞同一条轨道），
            // 轨道数不够时（比如 top/bottom 只有 3 条轨道却要显示 5 条）剩余的再随机追加
            val laneCandidates = (0 until laneCount).toMutableList()
            laneCandidates.shuffle()
            val lanes = ArrayList<Int>(cards.size)
            for (index in 0 until minOf(laneCandidates.size, cards.size)) {
                lanes.add(laneCandidates[index])
            }
            while (lanes.size < cards.size) {
                lanes.add(laneCandidates[Random().nextInt(laneCandidates.size)])
            }
            // 速度按像素/秒换算：长文本会持续更久，保证整条内容完整滑过屏幕
            val pxPerSecond = when (speed) {
                1 -> dp(80).toFloat()
                3 -> dp(170).toFloat()
                else -> dp(120).toFloat()
            }.coerceAtLeast(dp(30).toFloat())
            val items = ArrayList<DanmakuItem>(cards.size)
            var maxDuration = 0L
            for ((index, card) in cards.withIndex()) {
                val text = danmakuText(card)
                android.util.Log.d(
                    "Huanri",
                    "danmaku card=${card.optInt("id")} len=${text.length} text=$text",
                )
                if (text.isBlank()) continue
                val measured = layer.measureTextWidth(text)
                val distance = metrics.widthPixels + measured + dp(32)
                val duration = ((distance / pxPerSecond) * 1000f).toLong().coerceAtLeast(2500L)
                // 错峰启动：每条弹幕相对动画起点延迟 200ms + 600ms * index
                val startDelay = 200L + index * 600L
                items.add(
                    DanmakuItem(
                        text = text,
                        cardId = card.optInt("id", -1),
                        lane = lanes[index],
                        startDelayMs = startDelay,
                        durationMs = duration,
                        textWidth = measured,
                        textHeight = textHeight,
                    ),
                )
                maxDuration = maxOf(maxDuration, startDelay + duration)
            }
            android.util.Log.d(
                "Huanri",
                "showDanmaku lanes=$laneCount laneHeight=$laneHeight trackTop=$trackTop " +
                    "trackHeight=$trackHeight fontPx=$fontPx items=${items.size}",
            )
            if (items.isEmpty()) {
                adSlotArbiter.release(AdSlotArbiter.Kind.DANMAKU)
                return false
            }
            layer.items = items
            val params = WindowManager.LayoutParams(
                metrics.widthPixels,
                trackHeight,
                overlayWindowType(),
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                x = 0
                y = trackTop
            }
            windowManager.addView(layer, params)
            danmakuView = layer
            // 单一动画驱动整层重绘，避免每帧重建/测量多个 TextView。
            // 进度用 animator.animatedValue（0..1）换算成已过毫秒数，onDraw 只用这份时间轴，
            // 不再自己每帧读 uptime，避免和动画计时重复导致滑行到一半跳一下。
            val totalDuration = (maxDuration + 120L).coerceAtLeast(1L)
            val animator = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = totalDuration
                interpolator = LinearInterpolator()
                addUpdateListener { anim ->
                    layer.elapsedMs = (anim.animatedValue as Float) * totalDuration
                    layer.invalidate()
                }
                addListener(object : AnimatorListenerAdapter() {
                    override fun onAnimationEnd(animation: Animator) {
                        if (danmakuView === layer) removeDanmaku()
                    }
                })
            }
            danmakuAnimator?.cancel()
            danmakuAnimator = animator
            animator.start()
            handler.postDelayed(danmakuRemoveTask, totalDuration + 1500L)
            true
        } catch (error: Exception) {
            adSlotArbiter.release(AdSlotArbiter.Kind.DANMAKU)
            android.util.Log.e("Huanri", "showDanmaku failed", error)
            false
        }
    }

    /**
     * 弹幕展示整条纯文本：标题 + 正文 + 答案区（不再 strip 答案区），
     * 否则「标题 + ::: answer ... :::」的资料会被剥得只剩标题一行。
     */
    private fun danmakuText(card: JSONObject): String =
        plainText(card.optString("content"), includeAnswers = true)

    private fun removeDanmaku() {
        // 弹幕自然结束/关闭也开启全局间隔，避免下一条弹幕或浮层紧接着出现。
        if (!manualCardPreview) adSlotArbiter.markDismissed()
        adSlotArbiter.release(AdSlotArbiter.Kind.DANMAKU)
        handler.removeCallbacks(danmakuRemoveTask)
        val view = danmakuView
        danmakuView = null
        val animator = danmakuAnimator
        danmakuAnimator = null
        if (animator != null && animator.isRunning) {
            runCatching { animator.cancel() }
        }
        if (view != null && view.isAttachedToWindow) {
            runCatching { windowManager.removeView(view) }
        }
    }

    /** 弹幕绘制层：所有弹幕共用一次 onDraw，按动画进度（同一时间轴）计算 x 坐标。 */
    private inner class DanmakuLayer(context: Context) : View(context) {
        var items: List<DanmakuItem> = emptyList()
        var opacity: Float = 0.8f
        var textSizePx: Float = 40f
        var laneHeight: Int = 0
        /** 已过毫秒数，由外部 ValueAnimator 的 animatedValue 驱动（0..totalDuration）。 */
        var elapsedMs: Float = 0f

        private val textPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.WHITE
            typeface = Typeface.DEFAULT
            setShadowLayer(dp(2).toFloat(), 0f, dp(1).toFloat(), 0x99000000.toInt())
        }
        private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0x7A000000
        }
        private val rect = RectF()

        /** 用绘制时的同一支 TextPaint 测量文本高度。 */
        fun textHeightPx(): Float {
            textPaint.textSize = textSizePx
            val fm = textPaint.fontMetrics
            return (fm.descent - fm.ascent).coerceAtLeast(1f)
        }

        /** 用绘制时的同一支 TextPaint（同字体、同字号）测量整条文本宽度。 */
        fun measureTextWidth(text: String): Float {
            textPaint.textSize = textSizePx
            return textPaint.measureText(text).coerceAtLeast(1f)
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val viewWidth = width.toFloat()
            if (viewWidth <= 0f || items.isEmpty()) return
            textPaint.textSize = textSizePx
            textPaint.alpha = (opacity * 255f).toInt().coerceIn(0, 255)
            bgPaint.alpha = (opacity * 0x7A).toInt().coerceIn(0, 255)
            val padH = dp(12).toFloat()
            val padV = dp(3).toFloat()
            val radius = dp(14).toFloat()
            val endPadding = dp(16).toFloat()
            val fm = textPaint.fontMetrics
            // 文本实际高度用字体 metrics 算（与 textHeightPx 同一套公式）
            val fmHeight = (fm.descent - fm.ascent).coerceAtLeast(1f)
            for (item in items) {
                // 动画进度统一来自 animator，错峰启动靠 item.startDelayMs 表达
                val elapsed = elapsedMs - item.startDelayMs
                if (elapsed < 0f) continue
                val progress = (elapsed / item.durationMs).coerceIn(0f, 1f)
                if (progress >= 1f) continue
                val startX = viewWidth
                val endX = -item.textWidth - endPadding
                val x = startX + (endX - startX) * progress
                // 同一套 lane 坐标：文字垂直居中在 lane 内，背景 rect 与 baseline 都由它推出，
                // 保证背景圆角矩形和文字严格同步（不再引用 View.top 造成错位）。
                val laneTop = item.lane * laneHeight.toFloat()
                val textTop = laneTop + (laneHeight.toFloat() - fmHeight) / 2f
                val baseline = textTop - fm.ascent
                rect.set(
                    x - padH,
                    textTop - padV,
                    x + item.textWidth + padH,
                    textTop + fmHeight + padV,
                )
                canvas.drawRoundRect(rect, radius, radius, bgPaint)
                canvas.drawText(item.text, x, baseline, textPaint)
                if (!item.exposed && x < width && x + item.textWidth > 0 && isShown && isAttachedToWindow) {
                    val power = getSystemService(Context.POWER_SERVICE) as PowerManager
                    val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as android.app.KeyguardManager
                    if (power.isInteractive && !keyguard.isKeyguardLocked) {
                        item.exposed = true
                        post { runCatching { cardDb().recordExposure(item.cardId, "danmaku", item.sessionId) }.onFailure { item.exposed = false } }
                    }
                }
            }
        }
    }

    private fun snapRedPacketToEdge(view: View, params: WindowManager.LayoutParams) {
        val metrics = resources.displayMetrics
        // 气泡宽度（绿色/橙色圆是正方形，胶囊是横向的），半露出屏幕
        val width = redPacketBubbleWidth.coerceAtLeast(1)
        // 收起形态统一「一半露在屏幕外」：左边缘 -width/2，右边缘 widthPixels-width/2
        val targetX = if (params.x + width / 2 < metrics.widthPixels / 2) {
            floatingEdgeX(false, width)
        } else {
            floatingEdgeX(true, width)
        }
        params.y = floatingY(params.y, redPacketBubbleHeight)
        floatingRightEdge = params.x + width / 2 >= metrics.widthPixels / 2
        positionFloatingClose(floatingRightEdge)
        redPacketDragAnimator?.cancel()
        redPacketDragAnimator = ValueAnimator.ofInt(params.x, targetX).apply {
            duration = 180
            addUpdateListener { animator ->
                if (redPacketView !== view) return@addUpdateListener
                params.x = animator.animatedValue as Int
                runCatching { windowManager.updateViewLayout(view, params) }
            }
            start()
        }
        view.alpha = 1f
    }

    /** 兼容旧状态调用：不再自动缩到屏幕外。 */
    private fun tuckRedPacketAway() {
        val view = redPacketView ?: return
        val params = redPacketParams ?: return
        snapRedPacketToEdge(view, params)
    }

    private fun floatingDp(value: Int) = (value * resources.displayMetrics.density * 0.8f).toInt().coerceAtLeast(1)
    private fun floatingSafeRect(): android.graphics.Rect {
        if (Build.VERSION.SDK_INT >= 30) {
            val metrics = windowManager.currentWindowMetrics
            val inset = metrics.windowInsets.getInsetsIgnoringVisibility(android.view.WindowInsets.Type.systemBars() or android.view.WindowInsets.Type.displayCutout())
            return android.graphics.Rect(inset.left, inset.top, metrics.bounds.width() - inset.right, metrics.bounds.height() - inset.bottom)
        }
        val metrics = resources.displayMetrics
        return android.graphics.Rect(0, dp(28), metrics.widthPixels, (metrics.heightPixels - dp(48)).coerceAtLeast(dp(28)))
    }
    private fun floatingY(y: Int, height: Int): Int {
        val safe = floatingSafeRect()
        return y.coerceIn(safe.top, (safe.bottom - height).coerceAtLeast(safe.top))
    }
    private fun floatingEdgeX(right: Boolean, width: Int): Int {
        val safe = floatingSafeRect()
        // Keep half-hidden behavior; close is moved into the visible half.
        return if (right) safe.right - width / 2 else safe.left - width / 2
    }
    private fun positionFloatingClose(right: Boolean) {
        val close = redPacketCloseButton ?: return
        val layout = close.layoutParams as? FrameLayout.LayoutParams ?: return
        layout.gravity = Gravity.TOP or (if (right) Gravity.START else Gravity.END)
        layout.leftMargin = if (right) floatingDp(2) else 0
        layout.rightMargin = if (right) 0 else floatingDp(2)
        close.layoutParams = layout
    }
    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        val view = redPacketView ?: return
        val params = redPacketParams ?: return
        redPacketDragAnimator?.cancel()
        val right = floatingRightEdge
        params.x = floatingEdgeX(right, redPacketBubbleWidth)
        params.y = floatingY(params.y, redPacketBubbleHeight)
        positionFloatingClose(right)
        runCatching { windowManager.updateViewLayout(view, params) }
    }

    private fun openFloatingDetail() {
        if (floatingDetailRequested || floatingCardId < 0) return
        floatingDetailRequested = true
        requestKnowledgeDetail(floatingCardId, redPacketRuleId?.toIntOrNull() ?: -1)
        removeRedPacket()
    }

    /** Called only by an explicit detail tap, never by timers or preloads. */
    private fun requestKnowledgeDetail(cardId: Int, ruleId: Int = -1) {
        if (cardId < 0) return
        val request = DetailRequests.intent(this, cardId, ruleId)
        DetailRequests.accept(this, request)
        // 请求已落盘，直到 Flutter 确认前都有效；不再弹任何提示 Toast。
        runCatching { startActivity(request) }
    }

    private fun removeRedPacket() {
        // 悬浮气泡关闭（点关闭/点详情/切走应用）开启全局间隔。
        if (!manualCardPreview) adSlotArbiter.markDismissed()
        adSlotArbiter.release(AdSlotArbiter.Kind.FLOATING)
        handler.removeCallbacks(removeRedPacketTask)
        redPacketTuckTask?.let { handler.removeCallbacks(it) }
        redPacketTuckTask = null
        redPacketDragAnimator?.cancel()
        redPacketDragAnimator = null
        redPacketPackage = ""
        redPacketRuleId = null
        redPacketCircleView = null
        redPacketCloseButton = null
        redPacketBubbleWidth = 0
        redPacketBubbleHeight = 0
        redPacketParams = null
        floatingCardId = -1
        val view = redPacketView ?: return
        redPacketView = null
        if (view.isAttachedToWindow) {
            runCatching { windowManager.removeView(view) }
        }
    }

    private fun loadRedPacketBitmap(): android.graphics.Bitmap? {
        redPacketBitmap?.let { return it }
        val bitmap = runCatching {
            assets.open("red_packet.png").use {
                android.graphics.BitmapFactory.decodeStream(it)
            }
        }.getOrNull() ?: return null
        redPacketBitmap = bitmap
        return bitmap
    }

    private fun resetDailyUsageIfNeeded(timestamp: Long) {
        val calendar = Calendar.getInstance().apply { timeInMillis = timestamp }
        val dateKey = "${calendar.get(Calendar.YEAR)}-${calendar.get(Calendar.DAY_OF_YEAR)}"
        if (dateKey == usageDateKey) return

        usageDateKey = dateKey
        firedDurationRules.clear()
        firedReviveRules.clear()
        if (monitorMode == MODE_ACCESSIBILITY) accessibilityUsageMs.clear()
        if (foregroundPackage.isNotBlank()) {
            foregroundSince = dayStartMillis(timestamp)
            foregroundUsageAtSessionStart = 0L
        }
        if (monitorMode == MODE_ACCESSIBILITY) saveAccessibilityUsageState()
    }

    private fun handleAccessibilityForegroundChanged(packageName: String) {
        if (packageName.isBlank() || packageName == foregroundPackage) return
        if (monitorMode == MODE_ACCESSIBILITY) {
            val now = System.currentTimeMillis()
            resetDailyUsageIfNeeded(now)
            val previousPackage = foregroundPackage
            if (previousPackage.isNotBlank() && foregroundSince > 0L) {
                val hasDurationRule = readRules().any {
                    rulePackages(it).contains(previousPackage) &&
                        ruleHasTrigger(it, "afterMinutes")
                }
                if (hasDurationRule) {
                    val sessionStart = maxOf(foregroundSince, dayStartMillis(now))
                    val sessionUsage = (now - sessionStart).coerceAtLeast(0L)
                    accessibilityUsageMs[previousPackage] =
                        (accessibilityUsageMs[previousPackage] ?: 0L) + sessionUsage
                }
            }
            foregroundPackage = packageName
            foregroundSince = now
            foregroundUsageAtSessionStart = 0L
            if (packageName.isNotBlank()) {
                handleOpenRules(packageName)
                handleDurationRules(packageName, now)
            }
            saveAccessibilityUsageState()
            return
        }
        // 使用情况（或双通道）模式下，无障碍只负责「打开时」的即时触发：
        // 计时状态仍以 UsageStats 为准，避免两套来源互相覆盖。
        handleOpenRules(packageName)
    }

    private fun restoreAccessibilityUsageState(timestamp: Long) {
        val preferences = getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
        val dateKey = dateKey(timestamp)
        usageDateKey = preferences.getString(ACCESSIBILITY_DATE_KEY, "").orEmpty()
        if (usageDateKey != dateKey) {
            resetDailyUsageIfNeeded(timestamp)
            return
        }
        val savedUsage = JSONObject(
            preferences.getString(ACCESSIBILITY_USAGE_KEY, "{}") ?: "{}",
        )
        val packageNames = savedUsage.keys()
        while (packageNames.hasNext()) {
            val packageName = packageNames.next()
            accessibilityUsageMs[packageName] = savedUsage.optLong(packageName)
        }
        firedDurationRules.addAll(
            preferences.getStringSet(ACCESSIBILITY_FIRED_RULES_KEY, emptySet()).orEmpty(),
        )
    }

    private fun saveAccessibilityUsageState() {
        if (monitorMode != MODE_ACCESSIBILITY) return
        val savedUsage = JSONObject()
        accessibilityUsageMs.forEach { (packageName, durationMs) ->
            savedUsage.put(packageName, durationMs)
        }
        getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(ACCESSIBILITY_DATE_KEY, dateKey(System.currentTimeMillis()))
            .putString(ACCESSIBILITY_USAGE_KEY, savedUsage.toString())
            .putStringSet(ACCESSIBILITY_FIRED_RULES_KEY, firedDurationRules.toSet())
            .apply()
    }

    private fun dateKey(timestamp: Long): String = Calendar.getInstance().run {
        timeInMillis = timestamp
        "${get(Calendar.YEAR)}-${get(Calendar.DAY_OF_YEAR)}"
    }

    private fun dayStartMillis(timestamp: Long): Long = Calendar.getInstance().run {
        timeInMillis = timestamp
        set(Calendar.HOUR_OF_DAY, 0)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
        timeInMillis
    }

    private fun readRules(): List<JSONObject> {
        // 规则也按配置字符串引用缓存：几万张卡时 JSONObject(configJson) 很贵，不能每次轮询都全量解析。
        val current = configJson
        val cached = cachedRules
        if (cached != null && cachedRulesRef === current) return cached
        val root = JSONObject(current)
        val source = root.optJSONArray("rules") ?: JSONArray()
        val parsed = List(source.length()) { index -> source.getJSONObject(index) }
        cachedRules = parsed
        cachedRulesRef = current
        return parsed
    }

    /** 规则的目标包名列表；兼容旧单值字段 packageNames 缺省。 */
    private fun rulePackages(rule: JSONObject): List<String> {
        val arr = rule.optJSONArray("packageNames")
        if (arr != null && arr.length() > 0) {
            return (0 until arr.length())
                .map { arr.optString(it) }
                .filter { it.isNotBlank() }
        }
        val legacy = rule.optString("packageName")
        return if (legacy.isNotBlank()) listOf(legacy) else emptyList()
    }

    /** 规则包含的触发模式；每个模式带自己的 config。兼容旧 triggers 扁平格式。 */
    private fun ruleModes(rule: JSONObject): List<JSONObject> {
        val arr = rule.optJSONArray("modes") ?: return emptyList()
        val list = ArrayList<JSONObject>(arr.length())
        for (i in 0 until arr.length()) {
            arr.optJSONObject(i)?.let { list.add(it) }
        }
        return list
    }

    private fun ruleHasTrigger(rule: JSONObject, trigger: String): Boolean {
        val modes = ruleModes(rule)
        if (modes.isNotEmpty()) {
            return modes.any { it.optString("type") == trigger }
        }
        // 旧格式：triggers 数组 / trigger 单值
        val arr = rule.optJSONArray("triggers")
        if (arr != null && arr.length() > 0) {
            for (i in 0 until arr.length()) {
                if (arr.optString(i) == trigger) return true
            }
            return false
        }
        return rule.optString("trigger") == trigger
    }

    /** 读取某触发模式的配置项；兼容旧扁平字段。 */
    private fun modeConfig(
        rule: JSONObject,
        trigger: String,
        key: String,
        legacyKey: String,
        fallback: Int,
    ): Int {
        val mode = ruleModes(rule).firstOrNull { it.optString("type") == trigger }
        val fromMode = mode?.optJSONObject("config")?.optInt(key, Int.MIN_VALUE)
        if (fromMode != null && fromMode != Int.MIN_VALUE) return fromMode
        return rule.optInt(legacyKey, fallback)
    }

    /** 读取某触发模式的字符串配置项。 */
    private fun modeConfigString(
        rule: JSONObject,
        trigger: String,
        key: String,
        legacyKey: String,
        fallback: String,
    ): String {
        val mode = ruleModes(rule).firstOrNull { it.optString("type") == trigger }
        val fromMode = mode?.optJSONObject("config")?.optString(key).orEmpty()
        if (fromMode.isNotBlank()) return fromMode
        return rule.optString(legacyKey, fallback)
    }

    /** 规则的卡片集列表；兼容旧单值 collectionNames 缺省。 */
    private fun ruleCollections(rule: JSONObject): List<String> {
        val arr = rule.optJSONArray("collectionNames")
        if (arr != null && arr.length() > 0) {
            return (0 until arr.length()).map { arr.optString(it) }
        }
        val legacy = rule.optString("collectionName")
        return if (legacy.isNotBlank()) listOf(legacy) else emptyList()
    }

    private fun randomCard(): JSONObject? = cardDb().draw(null, 1, System.currentTimeMillis()).firstOrNull()

    private fun markCardRemembered(cardId: Int, now: Long = System.currentTimeMillis()) {
        if (cardId < 0) return
        cardDb().remember(cardId, now, reviewEventSession) { count ->
            cardCooldownRule.nextVisibleAt(JSONObject(), now, count)
        }
    }
    private fun isCardVisible(card: JSONObject, now: Long): Boolean {
        return now >= (cardDb().record(card.optInt("id", -1))?.optLong("nextVisibleAt") ?: 0L)
    }
    private fun chooseCard(rule: JSONObject, now: Long = System.currentTimeMillis()): JSONObject? =
        if (manualCardPreview) previewCards.firstOrNull()
        else cardDb().draw(rule, 1, now).firstOrNull()
    private fun chooseCards(rule: JSONObject, limit: Int, now: Long = System.currentTimeMillis()): List<JSONObject> =
        if (manualCardPreview) previewCards.take(limit.coerceAtLeast(0))
        else cardDb().draw(rule, limit, now)

    /** 全局免打扰：config 里 quietHours 生效时，所有模式都静默。 */
    private fun isQuietHours(now: Long): Boolean {
        val root = runCatching { JSONObject(configJson) }.getOrNull() ?: return false
        val quiet = root.optJSONObject("quietHours") ?: return false
        if (!quiet.optBoolean("enabled", false)) return false
        val start = quiet.optInt("startHour", 23).coerceIn(0, 23)
        val end = quiet.optInt("endHour", 8).coerceIn(0, 23)
        if (start == end) return false
        val hour = Calendar.getInstance().apply { timeInMillis = now }.get(Calendar.HOUR_OF_DAY)
        return if (start < end) hour in start until end else hour >= start || hour < end
    }

    /** 解析某个模式自己的关闭方式（兼容旧数据的全局 closeType / seconds）。 */
    private fun closePolicyFor(rule: JSONObject?, mode: String): ClosePolicy {
        if (rule == null || mode.isBlank() || rule.optInt("id", -1) < 0) {
            return ClosePolicy(CLOSE_MANUAL, 15)
        }
        val config = ruleModes(rule)
            .firstOrNull { it.optString("type") == mode }
            ?.optJSONObject("config")
        val rawMethod = config?.optString("closeMethod").orEmpty()
        if (rawMethod == CLOSE_MANUAL || rawMethod == CLOSE_AUTO || rawMethod == CLOSE_COUNTDOWN) {
            val seconds =
                if (config?.has("closeSeconds") == true) {
                    config.optInt("closeSeconds", 15)
                } else {
                    15
                }
            return ClosePolicy(rawMethod, seconds.coerceIn(1, 600))
        }
        // 旧规则兜底：rule.closeType / seconds + 各模式旧的 skipSeconds / lockSeconds
        val legacyType = rule.optString("closeType", CLOSE_MANUAL)
        val legacySeconds = rule.optInt("seconds", 15).coerceIn(1, 600)
        if (mode == "onOpen") {
            if (!rule.has("closeType") && config?.has("skipSeconds") != true && !rule.has("skipSeconds")) {
                return ClosePolicy(CLOSE_AUTO, (config?.optInt("closeSeconds", 5) ?: 5).coerceIn(1, 600))
            }
            val skip = modeConfig(rule, "onOpen", "skipSeconds", "skipSeconds", 5)
            return when {
                legacyType == "automatic" -> ClosePolicy(CLOSE_AUTO, legacySeconds)
                skip > 0 -> ClosePolicy(CLOSE_COUNTDOWN, skip.coerceIn(1, 600))
                else -> ClosePolicy(CLOSE_MANUAL, legacySeconds)
            }
        }
        if (mode == "revive") {
            val lock = modeConfig(rule, "revive", "lockSeconds", "lockSeconds", 15)
            return when {
                legacyType == "automatic" -> ClosePolicy(CLOSE_AUTO, legacySeconds)
                lock > 0 -> ClosePolicy(CLOSE_COUNTDOWN, lock.coerceIn(1, 600))
                else -> ClosePolicy(CLOSE_MANUAL, legacySeconds)
            }
        }
        return ClosePolicy(
            if (legacyType == "automatic") CLOSE_AUTO else CLOSE_MANUAL,
            legacySeconds,
        )
    }

    private fun showReminder(rule: JSONObject): Boolean {
        if (reminderView != null) return false
        if (isQuietHours(System.currentTimeMillis())) return false
        val card = chooseCard(rule) ?: return false
        return displayCard(card, rule, mode = "onOpen", adStyle = "splash")
    }

    private fun displayCard(
        card: JSONObject,
        rule: JSONObject,
        mode: String = "",
        adStyle: String = "",
        showTopBar: Boolean = true,
        directContent: Boolean = false,
        blurBody: Boolean? = null,
    ): Boolean {
        if (reminderView != null) return false
        if (!Settings.canDrawOverlays(this)) return false
        if (!acquireAdSlot(AdSlotArbiter.Kind.CARD)) return false
        reminderRule = rule
        val policy = closePolicyFor(rule, mode)
        activeClosePolicy = policy
        // 各模式自己的「正文模糊处理」开关；未显式传入时按当前 mode 的配置读取
        val blur = blurBody ?: modeConfigBool(rule, mode, "blurBody", false)
        val root = buildReminderCard(
            card, rule, policy, adStyle, showTopBar, directContent, blur,
        )
        val scrim = FrameLayout(this).apply { setBackgroundColor(0x33000000) }
        windowManager.addView(scrim, overlayParams(touchable = false))
        windowManager.addView(root, overlayParams(touchable = true))
        scrimView = scrim
        reminderView = root
        // 插屏知识卡已改为独立的小尺寸居中弹窗（showMidrollKnowledge），这里不再有 afterMinutes 的全屏弹卡
        reminderPopAnimated = false
        return true
    }

    private fun overlayParams(touchable: Boolean): WindowManager.LayoutParams {
        var flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
        flags = if (touchable) {
            flags or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
        } else {
            flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        }
        return WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            overlayWindowType(),
            flags,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }

    private fun overlayWindowType(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
    }

    /**
     * 申请全局广告槽位。抢占到低优先级浮层时先移除它，保证同一时刻只有一个浮层广告；
     * 被拒绝的触发不写任何计数/冷却状态，下一次轮询仍按既有门槛参与调度（延后而非丢失）。
     * 真实投放统一检查全局最小间隔；「立即测试」通过 manualCardPreview 绕过。
     */
    private fun acquireAdSlot(kind: AdSlotArbiter.Kind): Boolean {
        val result = adSlotArbiter.tryAcquire(kind, manualCardPreview)
        if (!result.acquired) return false
        // 浮层广告一旦占用槽位，先收起通知广告，保证同一时刻只显示一个广告。
        clearAdNotifications()
        when (result.evicted) {
            AdSlotArbiter.Kind.FLOATING -> removeRedPacket()
            AdSlotArbiter.Kind.DANMAKU -> removeDanmaku()
            AdSlotArbiter.Kind.CARD -> closeReminder()
            else -> Unit
        }
        return true
    }

    /** 悬浮窗铺满整块屏幕（含状态栏、刘海与底部手势条），内容再按系统安全区留白。 */
    @Suppress("DEPRECATION")
    private fun applyFullScreenInsets(view: View) {
        view.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
            View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        var insetsHandled = false
        view.setOnApplyWindowInsetsListener { target, insets ->
            val bars = safeInsetsOf(insets)
            if (bars.first > 0 || bars.second > 0) {
                insetsHandled = true
                applySafePadding(target, bars.first, bars.second)
            }
            insets
        }
        view.post {
            if (!insetsHandled) {
                // 部分机型不向悬浮窗派发 Insets：确认窗口确实铺满整屏后再补估算留白。
                if (view.height >= realDisplayHeight() - dp(1)) {
                    applySafePadding(view, fallbackInset(true), fallbackInset(false))
                } else {
                    applySafePadding(view, 0, 0)
                }
            }
        }
    }

    private fun safeInsetsOf(insets: WindowInsets): Pair<Int, Int> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bars = insets.getInsets(
                WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()
            )
            return bars.top to bars.bottom
        }
        val cutoutTop: Int
        val cutoutBottom: Int
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            cutoutTop = insets.displayCutout?.safeInsetTop ?: 0
            cutoutBottom = insets.displayCutout?.safeInsetBottom ?: 0
        } else {
            cutoutTop = 0
            cutoutBottom = 0
        }
        @Suppress("DEPRECATION")
        val systemTop = insets.systemWindowInsetTop
        @Suppress("DEPRECATION")
        val systemBottom = insets.systemWindowInsetBottom
        return maxOf(systemTop, cutoutTop) to maxOf(systemBottom, cutoutBottom)
    }

    private fun applySafePadding(view: View, topInset: Int, bottomInset: Int) {
        view.setPadding(0, topInset + dp(6), 0, bottomInset + dp(6))
    }

    private fun fallbackInset(statusBar: Boolean): Int {
        val name = if (statusBar) "status_bar_height" else "navigation_bar_height"
        val id = resources.getIdentifier(name, "dimen", "android")
        if (id > 0) {
            val value = resources.getDimensionPixelSize(id)
            if (value > 0) return value
        }
        return if (statusBar) dp(24) else 0
    }

    private fun realDisplayHeight(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            windowManager.currentWindowMetrics.bounds.height()
        } else {
            @Suppress("DEPRECATION")
            val metrics = android.util.DisplayMetrics()
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.getRealMetrics(metrics)
            metrics.heightPixels
        }
    }

    /**
     * 大引号装饰：开屏与全屏广告共用同一套背景层引号，位置与之前引号背景一致（左上/右下），
     * 半透明绘制在背景层，不遮挡上层卡片正文。
     */
    private fun addQuoteDecor(host: FrameLayout, color: Int = 0x2EFFFFFF.toInt()) {
        host.addView(TextView(this).apply {
            text = "\u201C"
            textSize = 260f
            setTextColor(color)
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            gravity = Gravity.TOP or Gravity.START
            setPadding(dp(10), dp(30), 0, 0)
            includeFontPadding = false
        }, FrameLayout.LayoutParams(-1, -1))
        host.addView(TextView(this).apply {
            text = "\u201D"
            textSize = 260f
            setTextColor(color)
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            gravity = Gravity.BOTTOM or Gravity.END
            setPadding(0, 0, dp(10), dp(40))
            includeFontPadding = false
        }, FrameLayout.LayoutParams(-1, -1))
    }

    /**
     * 开屏默认背景：本地渐变底图 + 大引号装饰 + 轻微遮罩。
     * 不联网、不依赖第三方图片服务；正文面板半透明覆盖其上，保证知识卡文字可读。
     */
    private fun splashBackgroundHost(content: View): View = FrameLayout(this).apply {
        addView(ImageView(this@ReminderMonitorService).apply {
            setImageResource(R.drawable.splash_quote_background)
            scaleType = ImageView.ScaleType.CENTER_CROP
            contentDescription = "开屏背景"
        }, FrameLayout.LayoutParams(-1, -1))
        addQuoteDecor(this)
        // 轻微遮罩：压住背景高光，正文与按钮仍由上层半透明白面板承载。
        addView(View(this@ReminderMonitorService).apply {
            setBackgroundColor(0x1F000000)
        }, FrameLayout.LayoutParams(-1, -1))
        addView(content, FrameLayout.LayoutParams(-1, -1))
    }

    /**
     * 全屏广告背景层：保持原有浅色背景（0xFFF5F7F6）与布局不变，
     * 仅在背景层叠加与开屏一致的大引号装饰；浅色底上用深色半透明引号保证可见。
     */
    private fun rewardedQuoteBackgroundHost(content: View): View = FrameLayout(this).apply {
        addView(View(this@ReminderMonitorService).apply {
            setBackgroundColor(0xFFF5F7F6.toInt())
        }, FrameLayout.LayoutParams(-1, -1))
        addQuoteDecor(this, 0x1A000000.toInt())
        addView(content, FrameLayout.LayoutParams(-1, -1))
    }

    private fun buildReminderCard(
        card: JSONObject,
        rule: JSONObject,
        closePolicy: ClosePolicy,
        adStyle: String = "",
        showTopBar: Boolean = true,
        directContent: Boolean = false,
        blurBody: Boolean = false,
    ): View {
        // 卡片不再区分知识类型，统一按「学习资料」展示。
        val typeLabel = "学习资料"
        val accent = when {
            Regex("法律|法规|法典").containsMatchIn(card.optString("tag")) -> 0xFF7A3B36.toInt()
            Regex("英语|词汇|四级|六级|考研").containsMatchIn(card.optString("tag")) -> 0xFF275C87.toInt()
            else -> 0xFF276C65.toInt()
        }
        val panelColor = 0xFFFFFFFF.toInt()
        val isSplash = adStyle == "splash"
        val isRewarded = adStyle == "rewarded"
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            // 开屏/全屏广告背景由外层背景宿主承载，卡片容器自身透明；其余模式保持原浅灰底不变。
            background = if (isSplash || isRewarded) null else roundedBackground(0xFFF5F7F6.toInt(), 0f)
            setPadding(0, dp(6), 0, dp(6))
        }
        applyFullScreenInsets(container)
        val topBar = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(22), dp(12), dp(22), dp(16))
        }
        if (adStyle != "splash") {
            val appMark = TextView(this).apply {
                text = "☼"
                gravity = Gravity.CENTER
                textSize = 14f
                setTextColor(0xFF276566.toInt())
                background = roundedBackground(0xFFE8F1F1.toInt(), dp(7).toFloat())
            }
            topBar.addView(appMark, LinearLayout.LayoutParams(dp(22), dp(22)))
            // 诱饵标题：用生活化的钩子吸引点击，点开才发现是学习卡
            topBar.addView(TextView(this).apply {
                text = BAIT_TITLES.random()
                textSize = 12f
                setTextColor(0xFF8A8A8A.toInt())
                setPadding(dp(8), 0, 0, 0)
            })
        }
        topBar.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
        if (adStyle == "splash") {
            // 开屏广告头部：右上角「跳过/关闭」胶囊。点它始终立即关闭（按老板要求修到点了就关）：
            // 任何关闭方式下都绑定点击、不靠 isEnabled=false 拦截；倒计时仅作剩余时间提示，
            // automatic 到点也会自动关，countdownManual 到点后文字由倒计时变回「跳过」。
            val manualClose = closePolicy.method == CLOSE_MANUAL
            val skipButton = TextView(this).apply {
                text = if (manualClose) "跳过" else "跳过 | ${closePolicy.seconds}"
                textSize = 12f
                setTextColor(0xFFFFFFFF.toInt())
                gravity = Gravity.CENTER
                setPadding(dp(14), dp(7), dp(14), dp(7))
                background = roundedBackground(0x66000000, dp(18).toFloat())
                setOnClickListener { closeReminder() }
            }
            topBar.addView(skipButton)
            if (!manualClose) {
                startCloseCountdown(
                    closePolicy.seconds,
                    onTick = { remaining -> skipButton.text = "跳过 | $remaining" },
                    onFinish = {
                        if (closePolicy.method == CLOSE_AUTO) {
                            closeReminder()
                        } else {
                            skipButton.text = "跳过"
                            skipButton.background =
                                roundedBackground(0x99000000.toInt(), dp(18).toFloat())
                        }
                    },
                )
            }
        } else {
            topBar.addView(TextView(this).apply {
                text = typeLabel
                textSize = 12f
                setTextColor(accent)
                gravity = Gravity.CENTER
                setPadding(dp(12), dp(7), dp(12), dp(7))
                background = roundedBackground(panelColor, dp(20).toFloat(), accent)
            })
        }
        if (adStyle == "rewarded") {
            // 全屏广告头部：广告 ▾ + 倒计时/状态提示（关闭行为完全由关闭方式决定）
            topBar.removeAllViews()
            topBar.setPadding(dp(18), dp(14), dp(18), dp(6))
            topBar.addView(TextView(this).apply {
                text = "广告 ▾"
                textSize = 11f
                setTextColor(0xFF8E8E8E.toInt())
                setPadding(dp(9), dp(4), dp(9), dp(4))
                background = roundedBackground(0x14000000, dp(12).toFloat())
            })
            val rewardLabel = TextView(this).apply {
                text = when (closePolicy.method) {
                    CLOSE_MANUAL -> "已可继续使用"
                    CLOSE_AUTO -> "${closePolicy.seconds} 秒后自动关闭"
                    else -> "${closePolicy.seconds} 秒后可获得奖励"
                }
                textSize = 11f
                setTextColor(0xFF8E8E8E.toInt())
                setPadding(dp(10), 0, 0, 0)
            }
            topBar.addView(rewardLabel)
            topBar.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
            lockRewardLabel = rewardLabel
        }
        if (showTopBar) container.addView(topBar)

        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            // 开屏卡片四周统一外边距；其它模式保持原内边距不变。
            if (isSplash) setPadding(dp(20), dp(20), dp(20), dp(20))
            else setPadding(dp(22), dp(20), dp(22), dp(18))
        }
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, 0, 0, 0)
            // 开屏：半透明白面板让底部背景隐约透出，同时保留深色正文的高对比度。
            background = roundedBackground(
                if (isSplash) 0xE6FFFFFF.toInt() else panelColor,
                dp(24).toFloat(),
            )
            if (isSplash) {
                // 四角统一裁剪：WebView 顶部与底部操作区都在卡片内，不露出直角。
                clipToOutline = true
                outlineProvider = object : android.view.ViewOutlineProvider() {
                    override fun getOutline(view: View, outline: android.graphics.Outline) {
                        outline.setRoundRect(0, 0, view.width, view.height, dp(24).toFloat())
                    }
                }
            }
        }
        // 正文用 WebView 渲染 Markdown（标题/列表/代码/链接/图片/答案区），原生 TextView 无法渲染富文本
        // 直显模式：内容与答案一次性全部展示；普通模式仍由答案区模糊遮挡、点击查看答案区；
        // 开启「正文模糊处理」后，除标题外的正文全部模糊，点击才展示
        val cardWeb = createCardWebView(
            card, showAll = directContent, blurBody = blurBody,
            adStyle = adStyle,
        )
        panel.addView(cardWeb, LinearLayout.LayoutParams(-1, 0, 1f))
        reminderWebView = cardWeb
        content.addView(panel, LinearLayout.LayoutParams(-1, 0, 1f))
        container.addView(content, LinearLayout.LayoutParams(-1, 0, 1f))

        if (adStyle == "splash" || adStyle == "rewarded") {
            // Each listener owns this exact display and id. Closing synchronously
            // invalidates both listeners before a second tap or timer can run.
            val displayedId = card.optInt("id", -1)
            val session = AdDisplaySession(displayedId)
            adDisplaySession = session
            val tools = LinearLayout(this).apply {
                gravity = Gravity.END or Gravity.CENTER_VERTICAL
                setPadding(dp(18), dp(10), dp(18), dp(16))
            }
            val remember = lightweightAction("✓ 标记为已记住", accent)
            val details = lightweightAction("ⓘ 详情", accent)
            tools.addView(remember, LinearLayout.LayoutParams(-2, -2))
            tools.addView(details, LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(12) })
            remember.setOnClickListener {
                if (reminderView !== reminderRootView || !session.claim(reminderCard?.optInt("id", -1) ?: -1)) return@setOnClickListener
                remember.isEnabled = false
                details.isEnabled = false
                completeReview(rememberCard = true, expectedCardId = displayedId)
            }
            details.setOnClickListener {
                if (reminderView !== reminderRootView || !session.claim(reminderCard?.optInt("id", -1) ?: -1)) return@setOnClickListener
                remember.isEnabled = false
                details.isEnabled = false
                closeReminder()
                requestKnowledgeDetail(displayedId)
            }
            // Inside the content panel, in normal flow after the scrolling body:
            // no overlay, screen-bottom toolbar, fixed height or button padding.
            panel.addView(tools, LinearLayout.LayoutParams(-1, -2))
        }

        if (closePolicy.method != CLOSE_MANUAL) {
            val progress = View(this).apply {
                setBackgroundColor(accent)
            }
            container.addView(progress, LinearLayout.LayoutParams(-1, dp(2)))
            progress.post {
                progress.pivotX = progress.width.toFloat()
                ObjectAnimator.ofFloat(progress, View.SCALE_X, 1f, 0f).apply {
                    duration = closePolicy.seconds * 1000L
                    start()
                }
            }
        }

        val actionArea = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(22), dp(12), dp(22), dp(12))
        }
        val primaryButton = actionButton(
            when {
                adStyle == "rewarded" -> when (closePolicy.method) {
                    CLOSE_MANUAL -> "继续使用 App"
                    CLOSE_AUTO -> "${closePolicy.seconds} 秒后自动继续"
                    else -> "还需 ${closePolicy.seconds} 秒"
                }
                // 详情页（通知栏 / 插屏「立即领取」统一入口）底部主按钮统一为「已记住」
                else -> "已记住"
            },
            filled = true,
            accent = accent,
        )
        if (adStyle == "rewarded") {
            // 「全屏广告」只有一个主按钮：按该模式的关闭方式决定解除锁定/自动关闭/手动解锁
            actionArea.addView(primaryButton, LinearLayout.LayoutParams(0, dp(52), 1f))
            container.addView(actionArea, LinearLayout.LayoutParams(-1, -2))
            when (closePolicy.method) {
                CLOSE_MANUAL -> primaryButton.setOnClickListener { completeReview() }
                CLOSE_AUTO -> {
                    primaryButton.isEnabled = false
                    primaryButton.alpha = 0.55f
                    startCloseCountdown(
                        closePolicy.seconds,
                        onTick = { remaining ->
                            primaryButton.text = "${remaining} 秒后自动继续"
                            lockRewardLabel?.text = "${remaining} 秒后自动关闭"
                        },
                        onFinish = { completeReview() },
                    )
                }
                else -> {
                    primaryButton.isEnabled = false
                    primaryButton.alpha = 0.55f
                    startCloseCountdown(
                        closePolicy.seconds,
                        onTick = { remaining ->
                            primaryButton.text = "还需 $remaining 秒"
                            lockRewardLabel?.text = "$remaining 秒后可获得奖励"
                        },
                        onFinish = {
                            primaryButton.isEnabled = true
                            primaryButton.alpha = 1f
                            primaryButton.text = "继续使用 App"
                            lockRewardLabel?.text = "已看完，奖励已到账"
                            primaryButton.setOnClickListener { completeReview() }
                        },
                    )
                }
            }
        } else if (adStyle == "splash") {
            // 开屏广告底部不放按钮：关闭/跳过胶囊在右上角，保留关闭语义
        } else {
            // 普通详情页（通知栏点击 / 插屏「立即领取」统一入口）：
            // 「已记住」（走记住逻辑：hits+1 + 冷却）与「关闭」（直接关掉，不记 hits、不写冷却）并排，
            // 关闭不再只能靠「已记住」，也不再提供旧的揭晓/跳过文案。
            actionArea.addView(primaryButton, LinearLayout.LayoutParams(0, dp(52), 1f))
            primaryButton.setOnClickListener { completeReview(rememberCard = true) }
            val closeButton = actionButton("关闭", filled = false, accent = accent)
            actionArea.addView(
                closeButton,
                LinearLayout.LayoutParams(dp(96), dp(52)).apply { leftMargin = dp(10) },
            )
            // 直接关掉：不走 completeReview 广播（不记 hits），不写「已记住」冷却记录
            closeButton.setOnClickListener { closeReminder() }
            when (closePolicy.method) {
                CLOSE_AUTO -> {
                    // 自动关闭：到点自动收起（未点「已记住」不计入记住）
                    startCloseCountdown(
                        closePolicy.seconds,
                        onTick = {},
                        onFinish = { closeReminder() },
                    )
                }
                CLOSE_COUNTDOWN -> {
                    // 倒计时后可手动关闭：倒计时期间锁定「已记住」，结束后才可点；「关闭」始终可用
                    primaryButton.isEnabled = false
                    primaryButton.alpha = 0.55f
                    startCloseCountdown(
                        closePolicy.seconds,
                        onTick = {},
                        onFinish = {
                            primaryButton.isEnabled = true
                            primaryButton.alpha = 1f
                        },
                    )
                }
            }
            container.addView(actionArea, LinearLayout.LayoutParams(-1, -2))
        }
        reminderActionArea = actionArea
        reminderAccent = accent
        // 广告底部应用标识，位于滚动正文之外。开屏改为与「跳过」胶囊一致的
        // 半透明深色背景 + 白字，图标用桌面 ic_launcher（鸟形 logo），不使用旧占位笑脸。
        if (adStyle == "rewarded" || adStyle == "splash") {
            val brandBar = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(14), dp(10), dp(14), dp(10))
                background = roundedBackground(
                    if (isSplash) 0x66000000 else 0xFFFFFFFF.toInt(),
                    dp(if (isSplash) 18 else 16).toFloat(),
                )
            }
            val logo = ImageView(this).apply { setImageResource(R.mipmap.ic_launcher) }
            brandBar.addView(logo, LinearLayout.LayoutParams(dp(34), dp(34)))
            val nameBox = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(10), 0, 0, 0)
            }
            nameBox.addView(TextView(this).apply {
                text = "广告学习法"
                textSize = 13f
                setTextColor(if (isSplash) 0xFFFFFFFF.toInt() else 0xFF2D2D2D.toInt())
                setTypeface(typeface, android.graphics.Typeface.BOLD)
            })
            brandBar.addView(nameBox, LinearLayout.LayoutParams(0, -2, 1f))
            container.addView(brandBar, LinearLayout.LayoutParams(-1, -2).apply {
                leftMargin = dp(22)
                rightMargin = dp(22)
                bottomMargin = dp(14)
            })
        }
        reminderCard = card
        reviewEventSession = java.util.UUID.randomUUID().toString()
        val root = when {
            isSplash -> splashBackgroundHost(container)
            isRewarded -> rewardedQuoteBackgroundHost(container)
            else -> container
        }
        reminderRootView = root
        return root
    }

    // ---------------- Markdown 卡片渲染（WebView） ----------------

    /** 把卡片里的本地相册图片转成 base64 data URI，供 WebView 渲染。 */
    private fun inlineLocalMedia(source: String): String {
        // 视频/音频在悬浮窗里无法播放，退化为可读提示
        var text = source.replace(
            Regex("@\\[(video|audio)]\\([^)]*\\)"),
            "▶ 音视频内容（打开 App 查看）",
        )
        if (!text.contains(MEDIA_SCHEME)) return text
        text = MEDIA_URI_REGEX.replace(text) { match ->
            val name = match.groupValues[1]
            val file = java.io.File(java.io.File(filesDir, "media"), name)
            val bytes = if (file.exists()) {
                runCatching { file.readBytes() }.getOrNull()
            } else {
                null
            }
            if (bytes == null) {
                match.value
            } else {
                val base64 = android.util.Base64.encodeToString(
                    bytes,
                    android.util.Base64.NO_WRAP,
                )
                "data:image/jpeg;base64,$base64"
            }
        }
        return text
    }

    private fun loadCardTemplate(): String {
        cardTemplateHtml?.let { return it }
        val html = runCatching {
            assets.open("reminder_card.html").bufferedReader().use { it.readText() }
        }.getOrDefault("")
        cardTemplateHtml = html
        return html
    }

    private fun createCardWebView(
        card: JSONObject,
        showAll: Boolean = false,
        blurBody: Boolean = false,
        webViewClient: android.webkit.WebViewClient? = null,
        adStyle: String = "",
        exposureType: String = adStyle.ifBlank { "knowledge_overlay" },
    ): WebView {
        val web = WebView(this)
        web.setBackgroundColor(android.graphics.Color.TRANSPARENT)
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = false
            allowFileAccess = false
            allowContentAccess = false
            loadWithOverviewMode = true
            useWideViewPort = true
            textZoom = 100
        }
        web.isVerticalScrollBarEnabled = false
        web.isHorizontalScrollBarEnabled = false
        web.overScrollMode = View.OVER_SCROLL_NEVER
        web.addJavascriptInterface(object {
            @android.webkit.JavascriptInterface
            fun onCardTap() {
                handler.post {
                    if (reminderWebView === web) onCardTapped()
                }
            }
        }, "Huanri")
        // 先设 webViewClient 再渲染，保证首次 loadData 的 onPageFinished 能回调到
        val exposureSession = java.util.UUID.randomUUID().toString()
        var recorded = false
        var pageReady = false
        val screen = getSystemService(Context.POWER_SERVICE) as PowerManager
        val lock = getSystemService(Context.KEYGUARD_SERVICE) as android.app.KeyguardManager
        fun opaqueAncestors(): Boolean {
            var current: View? = web
            while (current != null) {
                if (current.alpha <= 0f) return false
                current = current.parent as? View
            }
            return true
        }
        fun visible() = web.isAttachedToWindow && web.isShown && web.width > 0 && web.height > 0 &&
            opaqueAncestors() && screen.isInteractive && !lock.isKeyguardLocked &&
            web.getGlobalVisibleRect(android.graphics.Rect()) && reminderWebView === web
        web.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                if (pageReady && !recorded && visible()) {
                    // onPageCommitVisible prevents counting a blank preload. A visual
                    // state callback waits for the committed content to be drawable.
                    recorded = true
                    web.postVisualStateCallback(0, object : WebView.VisualStateCallback() {
                        override fun onComplete(requestId: Long) {
                            if (!visible()) { recorded = false; return }
                            runCatching { cardDb().recordExposure(card.optInt("id", -1), exposureType, exposureSession) }
                                .onFailure { recorded = false }
                        }
                    })
                }
                return true
            }
        })
        web.webViewClient = object : android.webkit.WebViewClient() {
            override fun onPageCommitVisible(view: WebView, url: String) {
                view.evaluateJavascript("(function(){var c=document.getElementById('content');return !!c && (c.innerText.trim().length>0 || !!c.querySelector('img,video,audio'));})()") { value ->
                    pageReady = value == "true"
                    view.invalidate()
                }
            }
            override fun onPageFinished(view: WebView, url: String) { webViewClient?.onPageFinished(view, url) }
            override fun onReceivedError(view: WebView, request: android.webkit.WebResourceRequest, error: android.webkit.WebResourceError) {
                if (request.isForMainFrame) pageReady = false
            }
        }
        renderCardWebView(
            web, card,
            showAll = showAll,
            blurBody = blurBody,
            adStyle = adStyle,
        )
        return web
    }

    private fun renderCardWebView(
        web: WebView,
        card: JSONObject,
        showAll: Boolean = false,
        blurBody: Boolean = false,
        adStyle: String = "",
    ) {
        // 卡片统一为一份 Markdown 正文；答案区默认由模板解析并模糊遮住、点击切换；
        // 开启「正文模糊处理」后不走答案块逻辑，除标题外的正文整体模糊、点击才展示。
        val text = card.optString("content")
        val cardHasAnswers = hasAnswerBlocks(text) && !blurBody
        var hint = when {
            adStyle == "splash" || adStyle == "rewarded" -> ""
            showAll -> ""
            cardHasAnswers -> ""
            else -> "读完后，点下方「已记住」"
        }
        if (!showAll && adStyle != "splash" && adStyle != "rewarded") {
            when (activeClosePolicy.method) {
                CLOSE_AUTO -> hint += " · ${activeClosePolicy.seconds} 秒后自动关闭"
                CLOSE_COUNTDOWN -> hint += " · ${activeClosePolicy.seconds} 秒后可手动关闭"
            }
        }
        val fontSize = if (showAll) 22 else 20
        val align = "start"
        val html = loadCardTemplate()
            .replace("__LAYOUT_SCRIPT__", assets.open("content_layout.js").bufferedReader().use { it.readText() })
            .replace("__AD_STYLE__", JSONObject.quote(adStyle))
            .replace("__TAG__", JSONObject.quote(card.optString("tag")))
            .replace("__FONT_SIZE__", fontSize.toString())
            .replace("__ALIGN_CLASS__", align)
            .replace("__ALIGN__", align)
            .replace("__CONTENT__", JSONObject.quote(inlineLocalMedia(text)))
            .replace("__HINT__", JSONObject.quote(hint))
            .replace("__BLUR_BODY__", blurBody.toString())
        web.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
    }

    /** 统一的关闭倒计时：每秒回调剩余秒数，结束时按关闭方式自动关闭或解锁按钮。 */
    private var closeTimerGeneration = 0L
    private var adDisplaySession: AdDisplaySession? = null

    private fun startCloseCountdown(
        seconds: Int,
        onTick: (Int) -> Unit,
        onFinish: () -> Unit,
    ) {
        closeTimer?.cancel()
        val generation = ++closeTimerGeneration
        val total = seconds.coerceAtLeast(1)
        closeTimer = object : CountDownTimer(total * 1000L, 1000L) {
            override fun onTick(millisUntilFinished: Long) {
                if (generation != closeTimerGeneration) return
                val remaining = ((millisUntilFinished + 999) / 1000).toInt().coerceAtLeast(0)
                onTick(remaining)
            }

            override fun onFinish() {
                if (generation != closeTimerGeneration) return
                closeTimer = null
                onFinish()
            }
        }.start()
    }

    // ---------------- 全屏广告 ----------------

    private fun handleReviveRules(packageName: String, now: Long) {
        if (packageName.isBlank()) return
        val rules = readRules().filter {
            rulePackages(it).contains(packageName) && ruleHasTrigger(it, "revive")
        }
        for (rule in rules) {
            val ruleId = rule.optInt("id").toString()
            val requiredMs = modeConfig(rule, "revive", "minutes", "minutes", 60)
                .coerceAtLeast(1) * 60_000L
            val usageMs = usageMsFor(rule, "revive", packageName, now)
            if (usageMs < requiredMs) continue
            if (usageStyle(rule, "revive") == "continuous") {
                // 连续模式：连续刷满即锁定，按冷却控制再次触发
                val cooldownMs = modeConfig(
                    rule, "revive", "cooldownSeconds", "openCooldownSeconds", 1800,
                ).coerceAtLeast(60) * 1000L
                val key = "revive:$ruleId"
                val last = lastContinuousFiredAt[key] ?: 0L
                if (now - last < cooldownMs) continue
                if (showReviveCard(rule)) {
                    lastContinuousFiredAt[key] = now
                    return
                }
            } else {
                if (ruleId in firedReviveRules) continue
                if (showReviveCard(rule)) {
                    firedReviveRules.add(ruleId)
                    return
                }
            }
        }
    }

    private fun showReviveCard(rule: JSONObject): Boolean {
        if (reminderView != null) return false
        if (isQuietHours(System.currentTimeMillis())) return false
        val card = chooseCard(rule) ?: return false
        return displayCard(
            card, rule,
            mode = "revive",
            adStyle = "rewarded",
        )
    }

    /** 「立即测试」：直接展示对应模式的广告，用传入的当前配置覆盖规则配置。 */
    private fun runTestAdMode(mode: String, configJson: String) {
        val request = ++previewRequest
        val override = runCatching { JSONObject(configJson) }.getOrNull()
        val rule = override?.optJSONObject("_testRule")
            ?: readRules().firstOrNull { ruleHasTrigger(it, mode) }
            ?: readRules().firstOrNull()
        if (rule == null) {
            Toast.makeText(this, "测试失败：请先配置学习规则", Toast.LENGTH_LONG).show()
            return
        }
        val descriptor = runCatching { JSONObject(this.configJson).optJSONObject("db") }.getOrNull()
        val expectedPath = getDatabasePath("huanri.db").canonicalPath
        val configuredPath = descriptor?.optString("path").orEmpty()
        val schema = descriptor?.optInt("schemaVersion", -1) ?: -1
        val ruleSnapshot = JSONObject(rule.toString())
        Thread {
            var issue: String? = null
            val cards = runCatching {
                check(configuredPath.isNotBlank() && java.io.File(configuredPath).canonicalPath == expectedPath) {
                    "监控配置数据库路径不匹配"
                }
                CardDatabase(expectedPath, schema).use { database ->
                    issue = database.readinessIssue()
                    if (issue == null) database.draw(ruleSnapshot, 24, System.currentTimeMillis(), includeCooling = true)
                    else emptyList()
                }
            }.getOrElse { issue = "测试读取失败：${it.message}"; emptyList() }
            handler.post {
                if (request != previewRequest || activeInstance !== this) return@post
                if (issue != null || cards.isEmpty()) {
                    val message = issue ?: "测试失败：当前规则没有匹配资料，请检查固定卡或分类"
                    android.util.Log.w("HuanriSQLite", message)
                    Toast.makeText(this, message, Toast.LENGTH_LONG).show()
                } else {
                    previewCards = cards
                    showPreparedTestAdMode(mode, configJson)
                }
            }
        }.start()
    }

    private fun showPreparedTestAdMode(mode: String, configJson: String) {
        manualCardPreview = true
        try {
        // 清掉残留的提醒卡，保证测试能看到新卡片
        if (reminderView != null) closeReminder()
        val override = runCatching { JSONObject(configJson) }.getOrNull()
        val baseRule = override?.optJSONObject("_testRule") ?: readRules().firstOrNull { ruleHasTrigger(it, mode) }
            ?: readRules().firstOrNull()
        if (baseRule == null) {
            Toast.makeText(this, "测试失败：还没有规则，先建一条规则", Toast.LENGTH_LONG).show()
            return
        }
        val rule = JSONObject(baseRule.toString())
        if (chooseCard(rule) == null) {
            Toast.makeText(this, "测试失败：当前规则没有匹配资料，请检查固定卡或分类", Toast.LENGTH_LONG).show()
            android.util.Log.w("HuanriSQLite", "manual test has no matching card source=${rule.optString("source")}")
            return
        }
        val modes = rule.optJSONArray("modes")
        if (modes != null && override != null) {
            for (index in 0 until modes.length()) {
                val modeJson = modes.optJSONObject(index) ?: continue
                if (modeJson.optString("type") != mode) continue
                val config = modeJson.optJSONObject("config") ?: JSONObject()
                val keys = override.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    if (key != "_testRule") config.put(key, override.get(key))
                }
                modeJson.put("config", config)
            }
        }
        when (mode) {
            "floating" -> {
                if (redPacketView != null) removeRedPacket()
                redPacketRuleId = rule.optInt("id").toString()
                val showContent = modeConfigBool(rule, "floating", "showContent", false)
                val card = chooseCard(rule) ?: return
                val bubble = if (showContent) {
                    plainPreview(card.optString("content"), 16).takeIf { it.isNotBlank() }
                } else {
                    null
                }
                showRedPacket(redPacketRuleId.orEmpty(), bubble, resolveBubbleStyle(rule), card.optInt("id", -1))
            }
            // 立即测试绕过全局间隔与互斥，直接展示通知（与真实触发共用渲染路径）。
            "notification" -> postAdNotification(rule, bypassGates = true)
            "revive" -> showReviveCard(rule)
            "onOpen" -> {
                val card = chooseCard(rule) ?: return
                val shown = displayCard(
                    card, rule,
                    mode = "onOpen",
                    adStyle = "splash",
                )
                android.util.Log.d("Huanri", "test onOpen shown=$shown")
            }
            "afterMinutes" -> showMidroll(rule)
            "danmaku" -> {
                // 与真实触发走同一入口 triggerDanmakuRule，仅把门槛开关成绕过
                removeDanmaku()
                triggerDanmakuRule(rule, bypassGates = true)
            }
            else -> Unit
        }
        } finally {
            manualCardPreview = false
            previewCards = emptyList()
        }
    }

    private fun onCardTapped() {
        // 记忆卡现在直接展示全部内容、答案在卡片内模糊遮挡并点击揭晓，
        // 不再需要整卡翻面；这里不做处理。
    }

    private fun lightweightAction(label: String, accent: Int): TextView = TextView(this).apply {
        text = label
        textSize = 14f
        setTextColor(accent)
        gravity = Gravity.CENTER_VERTICAL
        setPadding(0, 0, 0, 0)
        minWidth = 0
        minimumWidth = 0
        minHeight = 0
        minimumHeight = 0
        includeFontPadding = false
        background = null
        isFocusable = true
        contentDescription = label
    }

    private fun actionButton(label: String, filled: Boolean, accent: Int = 0xFF276566.toInt()): TextView {
        return TextView(this).apply {
            text = label
            textSize = 14f
            gravity = Gravity.CENTER
            setTextColor(if (filled) 0xFFFFFFFF.toInt() else accent)
            setPadding(dp(18), 0, dp(18), 0)
            minWidth = dp(64)
            maxLines = 1
            background = roundedBackground(
                if (filled) accent else 0xFFFFFFFF.toInt(),
                dp(12).toFloat(),
                if (filled) accent else 0xFFB7CECE.toInt(),
            )
        }
    }

    private fun roundedBackground(color: Int, radius: Float, stroke: Int? = null): GradientDrawable {
        return GradientDrawable().apply {
            setColor(color)
            cornerRadius = radius
            if (stroke != null) setStroke(dp(1), stroke)
        }
    }

    /** 渐变圆角背景（红包弹窗的红底）。 */
    private fun roundedGradientBackground(
        startColor: Int,
        endColor: Int,
        radius: Float,
    ): GradientDrawable {
        return GradientDrawable(
            GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(startColor, endColor),
        ).apply {
            cornerRadius = radius
        }
    }

    /**
     * 完成本次「已记住」：广播给 Flutter 侧记录复习（hits+1），
     * 详情页「已记住」按钮还会写入短时冷却，让这张卡短时间内不再出现。
     */
    private fun completeReview(rememberCard: Boolean = false, expectedCardId: Int? = null) {
        val cardId = reminderCard?.optInt("id", -1) ?: -1
        if (expectedCardId != null && cardId != expectedCardId) return
        if (rememberCard && cardId >= 0) markCardRemembered(cardId)
        cardDb().recordStudy(cardId)
        sendBroadcast(
            Intent(ACTION_REVIEWED).setPackage(packageName).putExtra("cardId", cardId)
        )
        closeReminder()
    }

    private fun closeReminder() {
        // 卡片/插屏/全屏广告关闭（跳过/记住/关闭/详情/自动关闭）开启全局间隔。
        if (!manualCardPreview) adSlotArbiter.markDismissed()
        adSlotArbiter.release(AdSlotArbiter.Kind.CARD)
        adDisplaySession?.invalidate()
        adDisplaySession = null
        ++closeTimerGeneration
        closeTimer?.cancel()
        closeTimer = null
        lockRewardLabel = null
        reminderWebView = null
        reminderActionArea = null
        reminderCard = null
        reminderRule = null
        reminderShowingBack = false
        activeClosePolicy = ClosePolicy(CLOSE_MANUAL, 15)
        val card = reminderView
        val scrim = scrimView
        val panel = reminderPopupPanel
        val animateOut = reminderPopAnimated && card != null && card.isAttachedToWindow && !reminderClosing
        reminderView = null
        reminderRootView = null
        scrimView = null
        reminderPopAnimated = false
        reminderPopupPanel = null
        if (animateOut && card != null) {
            // 插屏小弹窗收起：面板缩小淡出（与弹出 0.85→1 对应），遮罩淡出
            reminderClosing = true
            val finish = {
                reminderClosing = false
                if (card.isAttachedToWindow) runCatching { windowManager.removeView(card) }
                if (scrim != null && scrim.isAttachedToWindow) {
                    runCatching { windowManager.removeView(scrim) }
                }
            }
            if (panel != null && panel.isAttachedToWindow) {
                panel.animate()
                    .scaleX(0.85f)
                    .scaleY(0.85f)
                    .alpha(0f)
                    .setDuration(160)
                    .setInterpolator(android.view.animation.AccelerateInterpolator())
                    .withEndAction { finish() }
                    .start()
            } else {
                finish()
            }
            card.animate().alpha(0f).setDuration(160).start()
            if (scrim != null && scrim.isAttachedToWindow) {
                scrim.animate().alpha(0f).setDuration(160).start()
            }
            return
        }
        if (card != null && card.isAttachedToWindow) windowManager.removeView(card)
        if (scrim != null && scrim.isAttachedToWindow) windowManager.removeView(scrim)
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    companion object {
        const val ACTION_START = "cn.huanri.app.action.START_MONITOR"
        const val ACTION_UPDATE = "cn.huanri.app.action.UPDATE_MONITOR"
        const val ACTION_REVIEWED = "cn.huanri.app.action.REVIEWED"
        const val EXTRA_CONFIG_PATH = "configPath"
        const val EXTRA_TEST_MODE = "testMode"
        const val EXTRA_TEST_CONFIG = "testConfig"

        /** 与 Flutter 侧约定的监控配置文件（同一私有目录）。 */
        const val DEFAULT_CONFIG_FILE_NAME = "huanri_monitor_config.json"

        private const val NOTIFICATION_CHANNEL_ID = "huanri_monitor_silent"
        private const val LEGACY_CHANNEL_ID = "huanri_reminders"
        private const val NOTIFICATION_ID = 1001
        const val PREFERENCES_NAME = "huanri_monitor"
        const val ENABLED_KEY = "enabled"
        const val MODE_KEY = "mode"
        const val MODE_USAGE = "usage"
        const val MODE_ACCESSIBILITY = "accessibility"
        const val MODE_BOTH = "both"
        private const val ACCESSIBILITY_DATE_KEY = "accessibilityUsageDate"
        private const val ACCESSIBILITY_USAGE_KEY = "accessibilityUsage"
        private const val ACCESSIBILITY_FIRED_RULES_KEY = "accessibilityFiredRules"
        private const val POLL_INTERVAL_MS = 2500L
        private const val ON_OPEN_COOLDOWN_MS = 60_000L

        /**
         * SharedPreferences 中记录卡片「已记住」复习记录的 key。
         * 新格式：JSON cardId -> {reviewCount, lastRememberedAt, intervalMs, nextVisibleAt}；
         * 兼容旧格式：cardId -> 时间戳（迁移为 reviewCount=1）。
         */
        private const val PREF_REMEMBERED_CARDS = "rememberedCards"

        /**
         * 固定冷却规则（[FixedCardCooldownRule]）的默认冷却时长：30 分钟。
         * 默认实现已切换为 [EbbinghausCooldownRule]，此常量仅保留给可选固定冷却实现使用。
         */
        private const val DEFAULT_REMEMBERED_COOLDOWN_MS = 30 * 60_000L

        /**
         * 把单条「已记住」记录解析成统一格式，兼容旧格式（cardId -> 时间戳）。
         * 旧格式迁移为 reviewCount=1，并按 [rule] 计算 intervalMs / nextVisibleAt。
         */
        private fun parseRememberedEntry(
            entry: Any?,
            rule: CardCooldownRule,
            card: JSONObject = JSONObject(),
        ): CardReviewRecord? {
            return when (entry) {
                is JSONObject -> {
                    val last = entry.optLong("lastRememberedAt", 0L)
                    if (last <= 0L) return null
                    val count = entry.optInt("reviewCount", 1).coerceAtLeast(1)
                    var interval = entry.optLong("intervalMs", 0L)
                    var next = entry.optLong("nextVisibleAt", 0L)
                    if (next <= 0L) {
                        next = if (interval > 0L) {
                            last + interval
                        } else {
                            rule.nextVisibleAt(card, last, count)
                        }
                    }
                    if (interval <= 0L) interval = (next - last).coerceAtLeast(1L)
                    CardReviewRecord(count, last, interval, next)
                }
                is Number -> {
                    val last = entry.toLong()
                    if (last <= 0L) return null
                    val next = rule.nextVisibleAt(card, last, 1)
                    CardReviewRecord(1, last, (next - last).coerceAtLeast(1L), next)
                }
                is String -> {
                    val last = entry.toLongOrNull() ?: return null
                    if (last <= 0L) return null
                    val next = rule.nextVisibleAt(card, last, 1)
                    CardReviewRecord(1, last, (next - last).coerceAtLeast(1L), next)
                }
                else -> null
            }
        }

        /**
         * 规范化整个 rememberedCards JSON，返回（规范化后的 JSON, 是否发生迁移/补齐）。
         * 旧格式（cardId -> 时间戳）迁移为 reviewCount=1 且保留原时间，无法识别的条目原样保留。
         */
        private fun normalizeRememberedJson(
            raw: String,
            rule: CardCooldownRule,
        ): Pair<JSONObject, Boolean> {
            if (raw.isBlank()) return JSONObject() to false
            val parsed = runCatching { JSONObject(raw) }.getOrDefault(JSONObject())
            val normalized = JSONObject()
            var changed = false
            val keys = parsed.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val entry = parsed.opt(key)
                val record = parseRememberedEntry(entry, rule)
                if (record == null) {
                    normalized.put(key, entry)
                } else {
                    val recordJson = record.toJson()
                    normalized.put(key, recordJson)
                    if (entry !is JSONObject || entry.toString() != recordJson.toString()) {
                        changed = true
                    }
                }
            }
            return normalized to changed
        }

        /**
         * 读取各卡片的复习记录（含 reviewCount 与 nextVisibleAt），返回 JSON 字符串：
         * cardId -> {reviewCount, lastRememberedAt, intervalMs, nextVisibleAt}。
         * 供 Flutter 卡片库展示「下次约多久再出现」；旧格式会先迁移并写回。
         */
        fun readRememberedCardRecords(context: Context): String {
            val prefs = context.getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(PREF_REMEMBERED_CARDS, "") ?: ""
            if (raw.isBlank()) return "{}"
            val (normalized, _) =
                normalizeRememberedJson(raw, EbbinghausCooldownRule())
            return normalized.toString()
        }

        /** 各模式关闭方式（与 Flutter CloseMethod.name / closeMethod 配置一致）。 */
        private const val CLOSE_MANUAL = "manual"
        private const val CLOSE_AUTO = "automatic"
        private const val CLOSE_COUNTDOWN = "countdownManual"

        /** 弹幕轨道数上限：行高很小时避免轨道过密。 */
        private const val MAX_DANMAKU_LANES = 24

        /** 掌握一张卡需要累计记住的次数（与 Flutter 侧 StudyCard.masteryHits 一致）。 */
        private const val MASTERY_HITS = 3

        /** 诱饵标题库：用生活化钩子吸引点击，点开是学习卡。 */
        private val BAIT_TITLES = listOf(
            "你有一笔退款待领取",
            "你的快递已到驿站",
            "收到一条新消息",
            "限时优惠仅剩 3 分钟",
            "有人给你点了赞",
            "你关注的商品降价了",
            "红包即将过期",
        )

        /** 通知栏广告专用文案（更像系统通知）。 */
        private val AD_NOTIFICATION_TITLES = listOf(
            "你的快递在驿站放了 3 天",
            "1 笔退款已到账",
            "你关注的商品降价了，限时 3 折",
            "有人给你留言了",
            "你的红包即将过期",
            "你有一条新的学习提醒",
        )

        const val AD_CHANNEL_ID = "huanri_ad_notifications"

        /** 悬浮红包的气泡文案：出现时展示，3 秒后收起。 */
        private const val RED_PACKET_BUBBLE_TEXT = "你有一个红包待领取"

        /** 卡片里的本地媒体引用（相册图片）前缀。 */
        private const val MEDIA_SCHEME = "huanri-media://"
        private val MEDIA_URI_REGEX = Regex("huanri-media://([A-Za-z0-9_.-]+)")

        private const val AD_NOTIFICATION_ID_BASE = 3000
        private const val AD_REQUEST_CODE_BASE = 7000
        const val EXTRA_OPEN_REMINDER = "openReminder"
        const val EXTRA_RULE_ID = "ruleId"
        const val EXTRA_CARD_ID = "cardId"

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        private var activeInstance: ReminderMonitorService? = null

        /** 手动测试某个广告模式（绕过免打扰与随机延迟，用界面上当前的配置）。 */
        fun testAdMode(mode: String, configJson: String): Boolean {
            val service = activeInstance ?: return false
            service.handler.post { service.runTestAdMode(mode, configJson) }
            return true
        }

        fun detailConsumed(ruleId: Int) {
            val service = activeInstance ?: return
            service.handler.post {
                if (ruleId >= 0) {
                    val key = ruleId.toString()
                    service.lastRedPacketAt[key] = System.currentTimeMillis()
                    service.redPacketCount[key] = (service.redPacketCount[key] ?: 0) + 1
                }
            }
        }

        /** 服务没运行时：拉起服务并在启动后执行一次测试广告。 */
        fun startForTest(context: Context, mode: String, configJson: String) {
            val intent = Intent(context, ReminderMonitorService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_TEST_MODE, mode)
                putExtra(EXTRA_TEST_CONFIG, configJson)
                val configFile = java.io.File(context.filesDir, DEFAULT_CONFIG_FILE_NAME)
                if (configFile.exists()) {
                    putExtra(EXTRA_CONFIG_PATH, configFile.absolutePath)
                }
            }
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            }
        }

        fun onAccessibilityForegroundChanged(packageName: String) {
            val service = activeInstance ?: return
            service.handler.post {
                service.handleAccessibilityForegroundChanged(packageName)
            }
        }

        fun onAccessibilityServiceDisconnected() {
            val service = activeInstance ?: return
            service.handler.post {
                service.handleAccessibilityForegroundChanged("")
            }
        }
    }
}
