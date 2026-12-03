package com.huanri.huanri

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
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.CountDownTimer
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.webkit.WebView
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Random

class ReminderMonitorService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var usageStatsManager: UsageStatsManager
    private lateinit var windowManager: WindowManager
    private var configJson = ""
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
    private var reviveCountdownTimer: CountDownTimer? = null
    private var splashCountdownTimer: CountDownTimer? = null
    private var lockRewardLabel: TextView? = null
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
    private var redPacketCardView: View? = null
    private var redPacketCircleView: View? = null
    private var redPacketParams: WindowManager.LayoutParams? = null
    private var redPacketCircleSize = 0
    private var redPacketCardWidth = 0
    private var redPacketExpanded = false
    private var redPacketTuckTask: Runnable? = null
    private var redPacketWebView: WebView? = null
    private var badge99Bitmap: android.graphics.Bitmap? = null
    // 弹幕广告状态
    private var danmakuView: View? = null
    private var danmakuSessionPackage = ""
    private val danmakuCount = mutableMapOf<String, Int>()
    private val lastDanmakuAt = mutableMapOf<String, Long>()
    private val danmakuSessionStart = mutableMapOf<String, Long>()
    private val danmakuSessionDelay = mutableMapOf<String, Long>()
    private val danmakuRemoveTask = Runnable { removeDanmaku() }
    private var adNotificationId = 20_000
    private var redPacketAnimator: android.animation.ObjectAnimator? = null
    private var redPacketBreatheY: android.animation.ObjectAnimator? = null
    private val lastRedPacketAt = mutableMapOf<String, Long>()
    private val redPacketCount = mutableMapOf<String, Int>()
    private val redPacketSessionStart = mutableMapOf<String, Long>()
    private val redPacketSessionDelay = mutableMapOf<String, Long>()
    private var redPacketBitmap: android.graphics.Bitmap? = null
    private val removeRedPacketTask = Runnable { removeRedPacket() }
    private var scrimView: View? = null
    private var reminderView: View? = null
    private var reminderWebView: WebView? = null
    private var reminderActionArea: LinearLayout? = null
    private var reminderCard: JSONObject? = null
    private var reminderShowingBack = false
    private var reminderAccent = 0xFF3D7778.toInt()
    private var cardTemplateHtml: String? = null
    private var midrollTemplateHtml: String? = null
    private var previewMode = false
    private var previewOnlyService = false
    private var reminderRule: JSONObject? = null
    private var closeTimer: CountDownTimer? = null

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
        createNotificationChannel()
        startAsForegroundService()
        val previousConfig = configJson
        // 预览请求：只展示指定卡片，不进入监控循环
        if (intent?.action == ACTION_PREVIEW) {
            val cardJson = intent.getStringExtra(EXTRA_CARD_JSON).orEmpty()
            if (cardJson.isNotBlank()) {
                previewOnlyService = !getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
                    .getBoolean(ENABLED_KEY, false)
                showPreviewCard(cardJson)
            }
            return START_NOT_STICKY
        }
        val requestedConfigPath = intent?.getStringExtra(EXTRA_CONFIG_PATH)
        val requestedConfig = intent?.getStringExtra(EXTRA_CONFIG_JSON)
        if (!requestedConfigPath.isNullOrBlank()) {
            // 配置走私有文件，避免超过 Binder 事务上限
            val file = java.io.File(requestedConfigPath)
            if (file.exists()) {
                configJson = runCatching { file.readText() }.getOrDefault("")
            }
        } else if (!requestedConfig.isNullOrBlank()) {
            configJson = requestedConfig
            getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(CONFIG_KEY, configJson)
                .apply()
        } else if (configJson.isBlank()) {
            // 系统重启服务时 intent 为空：先读约定的私有配置文件，再回退 SharedPreferences
            val defaultConfigFile = java.io.File(filesDir, DEFAULT_CONFIG_FILE_NAME)
            if (defaultConfigFile.exists()) {
                configJson = runCatching { defaultConfigFile.readText() }.getOrDefault("")
            }
            if (configJson.isBlank()) {
                configJson = getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
                    .getString(CONFIG_KEY, "")
                    .orEmpty()
            }
        }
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
        closeReminder()
        removeRedPacket()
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
                handleNotificationRules(foregroundPackage, now)
                handleFloatingRules(foregroundPackage, now)
                handleDanmakuRules(foregroundPackage, now)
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
            handleNotificationRules(foregroundPackage, now)
            handleFloatingRules(foregroundPackage, now)
            handleDanmakuRules(foregroundPackage, now)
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

    /** 中场广告：淘宝优惠券式居中弹窗（半透明遮罩 + 红包大礼包 + 底部关闭）。 */
    private fun showMidroll(rule: JSONObject): Boolean {
        if (reminderView != null) return false
        if (isQuietHours(System.currentTimeMillis())) return false
        if (!Settings.canDrawOverlays(this)) return false
        return try {
            val ruleId = rule.optInt("id")
            val showContent = modeConfigBool(rule, "afterMinutes", "showContent", false)
            val contentCard = if (showContent) chooseCard(rule) else null
            val metrics = resources.displayMetrics
            val overlay = FrameLayout(this).apply {
                setBackgroundColor(0xA6000000.toInt())
                // 礼盒要顶出面板，不能被 overlay 裁剪
                clipChildren = false
            }
            val panelWidth = (minOf(metrics.widthPixels, metrics.heightPixels) *
                (if (metrics.widthPixels > metrics.heightPixels) 0.62f else 0.86f)).toInt()
            // 容器（不裁剪）：礼盒与角标画在容器里，背板从 overhang 位置开始，
            // 这样礼盒上半截露在背板之外
            val overhang = (panelWidth * 0.22f).toInt()
            val container = FrameLayout(this).apply { clipChildren = false }
            // 自定义背板（红色渐变圆角）
            val panel = FrameLayout(this).apply {
                clipChildren = false
                background = roundedGradientBackground(
                    0xFFFF5A4E.toInt(),
                    0xFFC81E12.toInt(),
                    dp(22).toFloat(),
                )
            }
            val column = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
            }
            // 背板内顶部给礼盒下半截留位置
            column.addView(View(this), LinearLayout.LayoutParams(-1, (panelWidth * 0.34f).toInt()))

            // 中间内容区：随内容拉长，最高 50vh，超出可滚动；最少约 4 行高度
            val contentMinHeight = dp(104)
            val contentArea = FrameLayout(this).apply {
                minimumHeight = contentMinHeight
            }
            // 内容最高高度：同时受屏高一半与「面板其他部分占位后剩余空间」限制，
            // 横屏时面板变窄、剩余空间更小，避免整体超出屏幕
            val reservedHeight = (panelWidth * 0.86f).toInt() + dp(60)
            val maxContentHeight = (metrics.heightPixels - reservedHeight)
                .coerceIn(contentMinHeight, (metrics.heightPixels * 0.5).toInt())
            if (contentCard == null) {
                val scroll = ScrollView(this).apply {
                    isVerticalScrollBarEnabled = false
                    overScrollMode = View.OVER_SCROLL_NEVER
                }
                val contentBox = LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL
                    gravity = Gravity.CENTER_HORIZONTAL
                    setPadding(dp(24), dp(4), dp(24), dp(10))
                }
                contentBox.addView(TextView(this).apply {
                    text = "恭喜获得学习大礼包"
                    textSize = 19f
                    setTextColor(0xFFFFD54F.toInt())
                    gravity = Gravity.CENTER
                    setPadding(0, dp(10), 0, dp(6))
                    setTypeface(typeface, android.graphics.Typeface.BOLD)
                }, LinearLayout.LayoutParams(-1, -2))
                contentBox.addView(TextView(this).apply {
                    text = "点击立即领取，拆开你的专属礼包"
                    textSize = 13f
                    setTextColor(0xFFFFE9C4.toInt())
                    gravity = Gravity.CENTER
                    setLineSpacing(dp(3).toFloat(), 1f)
                }, LinearLayout.LayoutParams(-1, -2))
                scroll.addView(contentBox, FrameLayout.LayoutParams(-1, -2))
                contentArea.addView(scroll, FrameLayout.LayoutParams(-1, -1))
            } else {
                // 「直接显示资料」：用 WebView 渲染 Markdown（红底浅金配色）
                val contentWeb = WebView(this).apply {
                    setBackgroundColor(android.graphics.Color.TRANSPARENT)
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = false
                    settings.allowFileAccess = false
                    settings.allowContentAccess = false
                    settings.loadWithOverviewMode = true
                    settings.useWideViewPort = true
                    isVerticalScrollBarEnabled = false
                    isHorizontalScrollBarEnabled = false
                    overScrollMode = View.OVER_SCROLL_NEVER
                }
                // 翻转卡把答案和题目一起展示，避免内容显得太短（不加「答案」标题，避免噪音）
                val frontText = contentCard.optString("front")
                val backText = contentCard.optString("back")
                val markdown = if (contentCard.optString("type") == "flip" &&
                    backText.isNotBlank()
                ) {
                    "$frontText\n\n---\n\n$backText"
                } else {
                    frontText
                }
                val html = loadMidrollTemplate()
                    .replace("__CONTENT__", JSONObject.quote(inlineLocalMedia(markdown)))
                contentWeb.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
                contentWeb.webViewClient = object : android.webkit.WebViewClient() {
                    override fun onPageFinished(view: WebView, url: String) {
                        view.evaluateJavascript("document.body.scrollHeight") { value ->
                            val raw = value?.replace("\"", "")?.toFloatOrNull() ?: return@evaluateJavascript
                            if (raw <= 0f) return@evaluateJavascript
                            // 至少 4 行高度，最多 50% 屏高
                            val target = maxContentHeight
                                .coerceAtMost(raw.toInt() + dp(12))
                                .coerceAtLeast(contentMinHeight)
                            view.layoutParams =
                                view.layoutParams.apply { height = target }
                            view.requestLayout()
                        }
                    }
                }
                contentArea.addView(contentWeb, FrameLayout.LayoutParams(-1, -2))
            }
            column.addView(contentArea, LinearLayout.LayoutParams(-1, -2))

            // 底部给「立即领取」按钮留出的位置
            column.addView(View(this), LinearLayout.LayoutParams(-1, (panelWidth * 0.30f).toInt()))
            panel.addView(column, FrameLayout.LayoutParams(-1, -2))

            // 背板先入容器（下移到 overhang），礼盒与角标叠在背板之上
            container.addView(panel, FrameLayout.LayoutParams(panelWidth, FrameLayout.LayoutParams.WRAP_CONTENT).apply {
                topMargin = overhang
            })
            container.addView(View(this), FrameLayout.LayoutParams(-1, (panelWidth * 0.06f).toInt()).apply {
                gravity = Gravity.BOTTOM
            })

            // 礼盒：骑在背板上沿，上半截露在背板之外
            loadAssetBitmap("element_gift.png")?.let { bitmap ->
                val giftWidth = (panelWidth * 0.56f).toInt()
                val giftHeight = (giftWidth.toFloat() * bitmap.height / bitmap.width).toInt()
                val gift = ImageView(this).apply {
                    setImageBitmap(bitmap)
                    scaleType = ImageView.ScaleType.FIT_XY
                }
                container.addView(gift, FrameLayout.LayoutParams(giftWidth, giftHeight).apply {
                    gravity = Gravity.TOP or Gravity.START
                    leftMargin = -(panelWidth * 0.03f).toInt()
                    topMargin = 0
                })
            }
            // 限时活动角标：与背板上沿齐平、贴住右上角
            loadAssetBitmap("element_badge.png")?.let { bitmap ->
                val badgeWidth = (panelWidth * 0.26f).toInt()
                val badgeHeight = (badgeWidth.toFloat() * bitmap.height / bitmap.width).toInt()
                val badge = ImageView(this).apply {
                    setImageBitmap(bitmap)
                    scaleType = ImageView.ScaleType.FIT_XY
                }
                container.addView(badge, FrameLayout.LayoutParams(badgeWidth, badgeHeight).apply {
                    gravity = Gravity.TOP or Gravity.END
                    rightMargin = 0
                    topMargin = overhang
                })
            }
            // 立即领取按钮：底部居中（回到背板内部）
            loadAssetBitmap("element_button.png")?.let { bitmap ->
                val buttonWidth = (panelWidth * 0.82f).toInt()
                val buttonHeight = (buttonWidth.toFloat() * bitmap.height / bitmap.width).toInt()
                val button = ImageView(this).apply {
                    setImageBitmap(bitmap)
                    scaleType = ImageView.ScaleType.FIT_XY
                    setOnClickListener {
                        closeReminder()
                        showAdCard(ruleId)
                    }
                }
                panel.addView(button, FrameLayout.LayoutParams(buttonWidth, buttonHeight).apply {
                    gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                    bottomMargin = (panelWidth * 0.05f).toInt()
                })
            }

            overlay.addView(container, FrameLayout.LayoutParams(panelWidth, FrameLayout.LayoutParams.WRAP_CONTENT)
                .apply { gravity = Gravity.CENTER })

            val closeButton = TextView(this).apply {
                text = "关闭"
                textSize = 14f
                gravity = Gravity.CENTER
                setTextColor(0xCCFFFFFF.toInt())
                setPadding(dp(28), dp(10), dp(28), dp(10))
                background = roundedBackground(0x33FFFFFF, dp(20).toFloat())
                setOnClickListener { closeReminder() }
            }
            // 竖屏放在面板下方居中；横屏面板几乎占满高度，改放右侧靠边，避免与卡片重叠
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
            reminderCard = contentCard
            reminderRule = rule
            true
        } catch (error: Exception) {
            false
        }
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
            }
        }
    }

    private fun postAdNotification(rule: JSONObject): Boolean {
        if (isQuietHours(System.currentTimeMillis())) return false
        return try {
            ensureAdChannel()
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val ruleId = rule.optInt("id")
            // 通知展现时就是知识本身：标题取正面，正文取答案摘要
            val contentCard = chooseCard(rule)
            val cardId = contentCard?.optInt("id") ?: -1
            val intent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(EXTRA_OPEN_REMINDER, true)
                putExtra(EXTRA_RULE_ID, ruleId)
                // 记住这条通知用的是哪张卡，点开时显示同一张
                putExtra(EXTRA_CARD_ID, cardId)
            }
            val pending = PendingIntent.getActivity(
                this,
                ruleId + AD_REQUEST_CODE_BASE,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val title = contentCard?.let {
                plainPreview(it.optString("front"), 26)
            }?.takeIf { it.isNotBlank() } ?: AD_NOTIFICATION_TITLES.random()
            val answerText = contentCard
                ?.let { plainPreview(it.optString("back"), 40) }
                .orEmpty()
            val body = answerText.takeIf { it.isNotBlank() } ?: "点击查看详情"
            val notification = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, AD_CHANNEL_ID)
                    .setSmallIcon(android.R.drawable.ic_menu_info_details)
                    .setLargeIcon(targetAppIcon(rule))
                    .setContentTitle(title)
                    .setContentText(body)
                    .setAutoCancel(true)
                    .setContentIntent(pending)
                    .build()
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
                    .setSmallIcon(android.R.drawable.ic_menu_info_details)
                    .setLargeIcon(targetAppIcon(rule))
                    .setContentTitle(title)
                    .setContentText(body)
                    .setAutoCancel(true)
                    .setContentIntent(pending)
                    .build()
            }
            // 每条通知用独立 id，这样才能像真实 App 一样堆叠，而不是互相覆盖
            adNotificationId += 1
            val notifyId = adNotificationId
            manager.notify(notifyId, notification)
            true
        } catch (error: Exception) {
            false
        }
    }

    /** 通知大图标换成规则目标 App 的图标：看起来就像那个 App 推的通知。 */
    private fun targetAppIcon(rule: JSONObject): android.graphics.Bitmap? {
        val pkg = rulePackages(rule).firstOrNull() ?: return null
        return runCatching {
            val drawable = packageManager.getApplicationIcon(pkg)
            val size = dp(64).coerceAtLeast(48)
            val bitmap = android.graphics.Bitmap.createBitmap(
                size, size, android.graphics.Bitmap.Config.ARGB_8888,
            )
            val canvas = android.graphics.Canvas(bitmap)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
            bitmap
        }.getOrNull()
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

    /** 去掉 Markdown 标记，取前若干字作为通知/气泡文案。 */
    private fun plainPreview(source: String, maxLength: Int): String {
        var text = source
            .replace(Regex("!\\[[^\\]]*]\\([^)]*\\)"), "")
            .replace(Regex("\\[([^\\]]*)]\\([^)]*\\)"), "$1")
            .replace(Regex("[#*_>`~]"), "")
            .replace(Regex("\\s+"), " ")
            .trim()
        if (text.length > maxLength) {
            text = text.take(maxLength) + "…"
        }
        return text.ifBlank { "点击查看详情" }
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
            val bubbleText = if (showContent) {
                chooseCard(rule)?.let { plainPreview(it.optString("front"), 16) }
            } else {
                null
            }
            showRedPacket(ruleId, bubbleText)
            return
        }
    }

    /**
     * 在目标 App 内飘出悬浮知识气泡：
     * 收起态是半透明圆形红包（一半露在屏幕外），点击展开成圆角知识卡直接显示资料，
     * 再点收起。不点击不会消失。
     */
    private fun showRedPacket(ruleId: String, bubbleOverride: String? = null): Boolean {
        // 旧气泡还在时先清掉，保证测试/重新出现都能看到
        if (redPacketView != null) removeRedPacket()
        if (!Settings.canDrawOverlays(this)) {
            Toast.makeText(this, "悬浮失败：没有悬浮窗权限", Toast.LENGTH_SHORT).show()
            return false
        }
        val bitmap = loadRedPacketBitmap() ?: run {
            Toast.makeText(this, "悬浮失败：缺少图片资源", Toast.LENGTH_SHORT).show()
            return false
        }
        return try {
            val metrics = resources.displayMetrics
            val circleSize = dp(56)
            val packetSize = dp(42)
            // 收起态：半透明白色圆底 + 图片（红包图或消息 99+ 图，随机）
            val useBadge = kotlin.random.Random.nextBoolean()
            val face = if (useBadge) {
                loadBadge99Bitmap() ?: bitmap
            } else {
                bitmap
            }
            val circle = FrameLayout(this).apply {
                background = roundedBackground(0xD9FFFFFF.toInt(), circleSize / 2f)
                addView(
                    ImageView(this@ReminderMonitorService).apply {
                        setImageBitmap(face)
                        scaleType = ImageView.ScaleType.FIT_CENTER
                    },
                    FrameLayout.LayoutParams(packetSize, packetSize, Gravity.CENTER),
                )
            }
            // 展开态：圆角知识卡（标题行 + 资料内容）
            val cardWidth = (metrics.widthPixels * 0.82f).toInt().coerceAtMost(dp(430))
            val rule = readRules().firstOrNull { it.optInt("id").toString() == ruleId }
            val card = if (rule != null) chooseCard(rule) else readCards().randomOrNull()
            val content = if (card == null) {
                "暂无学习资料，去资料库添加一条吧"
            } else {
                redPacketCardContent(card)
            }
            val web = WebView(this).apply {
                setBackgroundColor(android.graphics.Color.TRANSPARENT)
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = false
                settings.allowFileAccess = false
                settings.allowContentAccess = false
                settings.loadWithOverviewMode = true
                settings.useWideViewPort = true
                isVerticalScrollBarEnabled = false
                overScrollMode = View.OVER_SCROLL_NEVER
            }
            val html = redPacketCardHtml(content)
            web.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
            redPacketWebView = web
            val header = LinearLayout(this).apply {
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(14), dp(10), dp(10), dp(2))
            }
            header.addView(TextView(this).apply {
                text = "知识卡"
                textSize = 12f
                setTextColor(0xFF34877F.toInt())
                background = roundedBackground(0xFFDFF3F0.toInt(), dp(10).toFloat())
                setPadding(dp(10), dp(3), dp(10), dp(3))
            })
            header.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
            fun iconButton(res: Int, onClick: () -> Unit): ImageButton {
                return ImageButton(this).apply {
                    setImageResource(res)
                    background = null
                    scaleType = ImageView.ScaleType.FIT_CENTER
                    setColorFilter(0xFF8A9B99.toInt())
                    setPadding(dp(8), dp(8), dp(8), dp(8))
                    setOnClickListener { onClick() }
                }
            }
            // 随机一条
            header.addView(
                iconButton(android.R.drawable.ic_menu_rotate) { refreshRedPacketCard() },
                LinearLayout.LayoutParams(dp(32), dp(32)),
            )
            // 收起
            header.addView(
                iconButton(android.R.drawable.arrow_down_float) { collapseRedPacket() },
                LinearLayout.LayoutParams(dp(32), dp(32)),
            )
            // 关闭
            header.addView(
                iconButton(android.R.drawable.ic_menu_close_clear_cancel) { removeRedPacket() },
                LinearLayout.LayoutParams(dp(32), dp(32)),
            )
            val cardView = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                background = roundedBackground(0xFFFFFFFF.toInt(), dp(18).toFloat())
                elevation = dp(10).toFloat()
                addView(header, LinearLayout.LayoutParams(-1, -2))
                addView(web, LinearLayout.LayoutParams(-1, dp(230)))
            }
            val container = FrameLayout(this).apply {
                addView(circle, FrameLayout.LayoutParams(circleSize, circleSize))
                addView(cardView, FrameLayout.LayoutParams(cardWidth, -2))
                cardView.visibility = View.GONE
            }
            val params = WindowManager.LayoutParams(
                circleSize,
                circleSize,
                overlayWindowType(),
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                // 刚出现时正常显示（完整、不透明），位置放在屏幕上方偏中，避免被状态栏遮挡
                x = dp(20)
                y = (metrics.heightPixels * 0.18f).toInt().coerceAtLeast(dp(120))
            }
            windowManager.addView(container, params)
            redPacketView = container
            redPacketCardView = cardView
            redPacketCircleView = circle
            redPacketParams = params
            redPacketCircleSize = circleSize
            redPacketCardWidth = cardWidth
            redPacketExpanded = false
            redPacketPackage = foregroundPackage
            redPacketRuleId = ruleId
            // 收起态：拖拽换位置 + 轻点展开知识卡
            val dragSlop = dp(8)
            var startX = 0
            var startY = 0
            var downRawX = 0f
            var downRawY = 0f
            var dragging = false
            container.setOnTouchListener { _, event ->
                if (redPacketExpanded) return@setOnTouchListener false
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
                            expandRedPacket()
                        }
                        true
                    }
                    MotionEvent.ACTION_CANCEL -> true
                    else -> false
                }
            }
            // 呼吸效果：圆形红包缩放来回循环，吸引注意力
            redPacketAnimator = ObjectAnimator.ofFloat(circle, View.SCALE_X, 1f, 0.9f, 1f).apply {
                duration = 1100
                repeatCount = ObjectAnimator.INFINITE
            }
            val breatheY = ObjectAnimator.ofFloat(circle, View.SCALE_Y, 1f, 0.9f, 1f).apply {
                duration = 1100
                repeatCount = ObjectAnimator.INFINITE
            }
            redPacketBreatheY = breatheY
            redPacketAnimator?.start()
            breatheY.start()
            // 5 秒内没被理睬：自动缩到屏幕外并变半透明
            redPacketTuckTask = Runnable { tuckRedPacketAway() }
            handler.postDelayed(redPacketTuckTask!!, 5_000L)
            true
        } catch (error: Exception) {
            android.util.Log.e("Huanri", "showRedPacket failed", error)
            false
        }
    }

    /** 松手后吸附到最近的左右边缘（防越界，带平移动画）。 */
    /** 弹幕广告：目标 App 内按配置飘过几条知识弹幕。 */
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
            val ruleId = rule.optInt("id").toString()
            val dailyLimit = modeConfig(rule, "danmaku", "dailyLimit", "dailyLimit", 12)
            val sent = danmakuCount[ruleId] ?: 0
            // dailyLimit <= 0 表示不限条数
            if (dailyLimit > 0 && sent >= dailyLimit) continue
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
            if (now < dueAt) continue
            if (showDanmaku(rule)) {
                lastDanmakuAt[ruleId] = now
                danmakuCount[ruleId] = sent + 1
            }
            return
        }
    }

    /** 渲染一批知识弹幕（从右向左滚动，指定时长后自动消失）。 */
    private fun showDanmaku(rule: JSONObject): Boolean {
        if (danmakuView != null) {
            Toast.makeText(this, "弹幕已在显示中", Toast.LENGTH_SHORT).show()
            return false
        }
        if (!Settings.canDrawOverlays(this)) {
            Toast.makeText(this, "弹幕失败：没有悬浮窗权限", Toast.LENGTH_SHORT).show()
            return false
        }
        if (isQuietHours(System.currentTimeMillis())) {
            Toast.makeText(this, "弹幕失败：当前处于免打扰时段", Toast.LENGTH_SHORT).show()
            return false
        }
        return try {
            val metrics = resources.displayMetrics
            val opacity =
                (modeConfig(rule, "danmaku", "opacity", "opacity", 80).coerceIn(20, 100)) / 100f
            val fontSize =
                modeConfig(rule, "danmaku", "fontSize", "fontSize", 18).coerceIn(12, 30)
            val speed = modeConfig(rule, "danmaku", "speed", "speed", 2)
            val position =
                modeConfigString(rule, "danmaku", "position", "position", "bottom")
            val durationMs = when (speed) {
                1 -> 14000L
                3 -> 6000L
                else -> 9000L
            }
            val cards = readCards().shuffled()
                .take(modeConfig(rule, "danmaku", "count", "count", 1).coerceIn(1, 6))
            if (cards.isEmpty()) {
                Toast.makeText(this, "弹幕失败：资料库是空的", Toast.LENGTH_SHORT).show()
                return false
            }
            android.util.Log.d(
                "Huanri",
                "showDanmaku cards=${cards.size} opacity=$opacity fontSize=$fontSize " +
                    "speed=$speed position=$position",
            )
            val laneHeight = dp(fontSize + 14)
            val trackHeight: Int
            val trackTop: Int
            when (position) {
                "top" -> {
                    trackHeight = laneHeight * 3
                    trackTop = dp(64)
                }
                "full" -> {
                    trackTop = dp(80)
                    trackHeight = (metrics.heightPixels - dp(280)).coerceAtLeast(laneHeight * 6)
                }
                else -> {
                    trackHeight = laneHeight * 3
                    trackTop = (metrics.heightPixels - trackHeight - dp(170))
                        .coerceAtLeast(dp(80))
                }
            }
            val container = FrameLayout(this).apply {
                setBackgroundColor(android.graphics.Color.TRANSPARENT)
                clipChildren = false
            }
            val laneCount = (trackHeight / laneHeight).coerceAtLeast(1)
            var added = 0
            for ((index, card) in cards.withIndex()) {
                val front = plainPreview(card.optString("front"), 80)
                val back = plainPreview(card.optString("back"), 120)
                val text = listOf(front, back)
                    .filter { it.isNotBlank() }
                    .joinToString("  ·  ")
                if (text.isBlank()) continue
                val item = TextView(this).apply {
                    this.text = text
                    textSize = fontSize.toFloat()
                    setTextColor(0xFFFFFFFF.toInt())
                    alpha = opacity
                    isSingleLine = true
                    maxLines = 1
                    setPadding(dp(14), dp(4), dp(14), dp(4))
                    background = roundedBackground(0x7A000000, dp(fontSize).toFloat())
                    setShadowLayer(dp(2).toFloat(), 0f, dp(1).toFloat(), 0x99000000.toInt())
                }
                val lane = index % laneCount
                // leftMargin 保持 0，用 translationX 定位，避免 WRAP_CONTENT 被挤压成竖排
                container.addView(item, FrameLayout.LayoutParams(-2, -2).apply {
                    leftMargin = 0
                    topMargin = lane * laneHeight
                })
                added += 1
                item.translationX = metrics.widthPixels.toFloat()
                val startAt = System.currentTimeMillis() + index * 700L
                val totalMs = (durationMs + index * 900L).toFloat()
                val stepper = object : Runnable {
                    override fun run() {
                        if (danmakuView !== container) return
                        val elapsed = (System.currentTimeMillis() - startAt).toFloat()
                        if (elapsed < 0f) {
                            handler.postDelayed(this, 32L)
                            return
                        }
                        val progress = (elapsed / totalMs).coerceIn(0f, 1f)
                        val startX = metrics.widthPixels.toFloat()
                        val endX = -(item.width + dp(80)).toFloat()
                        item.translationX = startX + (endX - startX) * progress
                        if (progress < 1f) handler.postDelayed(this, 16L)
                    }
                }
                handler.postDelayed(stepper, 0L)
            }
            if (added == 0) {
                Toast.makeText(this, "弹幕失败：卡片内容为空", Toast.LENGTH_LONG).show()
                return false
            }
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
            windowManager.addView(container, params)
            danmakuView = container
            handler.postDelayed(danmakuRemoveTask, durationMs + 8000L)
            true
        } catch (error: Exception) {
            android.util.Log.e("Huanri", "showDanmaku failed", error)
            Toast.makeText(this, "弹幕失败：${error.message}", Toast.LENGTH_LONG).show()
            false
        }
    }

    private fun removeDanmaku() {
        handler.removeCallbacks(danmakuRemoveTask)
        val view = danmakuView ?: return
        danmakuView = null
        if (view.isAttachedToWindow) {
            runCatching { windowManager.removeView(view) }
        }
    }

    private fun snapRedPacketToEdge(view: View, params: WindowManager.LayoutParams) {
        val metrics = resources.displayMetrics
        val size = redPacketCircleSize.coerceAtLeast(dp(48))
        // 收起形态统一「一半露在屏幕外」：左边缘 -size/2，右边缘 width-size/2
        val targetX = if (params.x + size / 2 < metrics.widthPixels / 2) {
            -size / 2
        } else {
            metrics.widthPixels - size / 2
        }
        params.y = params.y.coerceIn(dp(40), metrics.heightPixels - size - dp(120))
        redPacketDragAnimator?.cancel()
        redPacketDragAnimator = ValueAnimator.ofInt(params.x, targetX).apply {
            duration = 180
            addUpdateListener { animator ->
                params.x = animator.animatedValue as Int
                runCatching { windowManager.updateViewLayout(view, params) }
            }
            start()
        }
        view.animate().alpha(0.72f).setDuration(180).start()
    }

    /** 悬浮知识卡展示的正文：记忆卡 = 正面 + 分隔 + 答案。 */
    private fun redPacketCardContent(card: JSONObject): String {
        val front = card.optString("front")
        val back = card.optString("back").trim()
        return if (card.optString("type") == "flip" && back.isNotEmpty()) {
            "$front\n\n---\n\n$back"
        } else {
            front
        }
    }

    /** 悬浮知识卡的 HTML（浅色卡片模板）。 */
    private fun redPacketCardHtml(content: String): String = loadCardTemplate()
        .replace("__FONT_SIZE__", "15")
        .replace("__ALIGN_CLASS__", "start")
        .replace("__ALIGN__", "start")
        .replace("__CONTENT__", JSONObject.quote(inlineLocalMedia(content)))
        .replace("__ANSWER__", JSONObject.quote(""))
        .replace("__HINT__", JSONObject.quote(""))

    /** 「随机一条」：换一张资料重新渲染知识卡。 */
    private fun refreshRedPacketCard() {
        val web = redPacketWebView ?: return
        val ruleId = redPacketRuleId
        val rule = readRules().firstOrNull { it.optInt("id").toString() == ruleId }
        val card = (if (rule != null) chooseCard(rule) else readCards().randomOrNull())
            ?: return
        web.loadDataWithBaseURL(
            null,
            redPacketCardHtml(redPacketCardContent(card)),
            "text/html",
            "UTF-8",
            null,
        )
    }

    /** 5 秒没被理会：自动缩到屏幕外并变半透明。 */
    private fun tuckRedPacketAway() {
        val view = redPacketView ?: return
        val params = redPacketParams ?: return
        if (redPacketExpanded) return
        redPacketDragAnimator?.cancel()
        redPacketDragAnimator = ValueAnimator.ofInt(params.x, -redPacketCircleSize / 2).apply {
            duration = 320
            addUpdateListener { animator ->
                params.x = animator.animatedValue as Int
                runCatching { windowManager.updateViewLayout(view, params) }
            }
            start()
        }
        view.animate().alpha(0.72f).setDuration(320).start()
    }

    /** 展开：圆形红包收起，显示圆角知识卡（直接展示资料）。 */
    private fun expandRedPacket() {
        val view = redPacketView ?: return
        val circle = redPacketCircleView ?: return
        val cardView = redPacketCardView ?: return
        val params = redPacketParams ?: return
        redPacketExpanded = true
        circle.visibility = View.GONE
        cardView.visibility = View.VISIBLE
        view.alpha = 1f
        val metrics = resources.displayMetrics
        params.width = redPacketCardWidth
        params.height = WindowManager.LayoutParams.WRAP_CONTENT
        params.x = dp(16).coerceAtMost(metrics.widthPixels - redPacketCardWidth - dp(16))
        params.y = params.y.coerceIn(dp(60), (metrics.heightPixels - dp(320)).coerceAtLeast(dp(60)))
        runCatching { windowManager.updateViewLayout(view, params) }
        // 只有展开过才计入间隔与每日次数；不点击就一直在
        val ruleId = redPacketRuleId
        if (ruleId != null) {
            lastRedPacketAt[ruleId] = System.currentTimeMillis()
            redPacketCount[ruleId] = (redPacketCount[ruleId] ?: 0) + 1
        }
    }

    /** 收起：回到一半露在屏幕外的半透明圆形红包。 */
    private fun collapseRedPacket() {
        val view = redPacketView ?: return
        val circle = redPacketCircleView ?: return
        val cardView = redPacketCardView ?: return
        val params = redPacketParams ?: return
        redPacketExpanded = false
        cardView.visibility = View.GONE
        circle.visibility = View.VISIBLE
        view.alpha = 0.72f
        params.width = redPacketCircleSize
        params.height = redPacketCircleSize
        params.x = -redPacketCircleSize / 2
        runCatching { windowManager.updateViewLayout(view, params) }
    }

    private fun removeRedPacket() {
        handler.removeCallbacks(removeRedPacketTask)
        redPacketTuckTask?.let { handler.removeCallbacks(it) }
        redPacketTuckTask = null
        redPacketDragAnimator?.cancel()
        redPacketDragAnimator = null
        redPacketAnimator?.cancel()
        redPacketBreatheY?.cancel()
        redPacketAnimator = null
        redPacketBreatheY = null
        redPacketPackage = ""
        redPacketRuleId = null
        redPacketCardView = null
        redPacketCircleView = null
        redPacketParams = null
        redPacketExpanded = false
        val view = redPacketView ?: return
        redPacketView = null
        if (view.isAttachedToWindow) {
            runCatching { windowManager.removeView(view) }
        }
    }

    /** 读取打包在 assets 里的图片。 */
    private fun loadAssetBitmap(name: String): android.graphics.Bitmap? {
        return runCatching {
            assets.open(name).use { android.graphics.BitmapFactory.decodeStream(it) }
        }.getOrNull()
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

    /** 悬浮载体的另一种外观：消息 99+ 图片（随机展示，不可配置）。 */
    private fun loadBadge99Bitmap(): android.graphics.Bitmap? {
        badge99Bitmap?.let { return it }
        val bitmap = runCatching {
            assets.open("badge_99.png").use {
                android.graphics.BitmapFactory.decodeStream(it)
            }
        }.getOrNull() ?: return null
        badge99Bitmap = bitmap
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
        val root = JSONObject(configJson)
        val source = root.optJSONArray("rules") ?: JSONArray()
        return List(source.length()) { index -> source.getJSONObject(index) }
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

    private fun readCards(): List<JSONObject> {
        val root = JSONObject(configJson)
        val source = root.optJSONArray("cards") ?: JSONArray()
        return List(source.length()) { index -> source.getJSONObject(index) }
    }

    private fun chooseCard(rule: JSONObject): JSONObject? {
        val cards = readCards()
        if (cards.isEmpty()) return null
        return when (rule.optString("source")) {
            "fixed" -> cards.firstOrNull { it.optInt("id") == rule.optInt("fixedCardId", -1) }
            "collection" -> {
                val collections = ruleCollections(rule)
                if (collections.any { it == "全部卡片" }) {
                    cards.randomOrNull()
                } else {
                    val matching = cards.filter { card ->
                        val tag = card.optString("tag")
                        collections.any { collection ->
                            when {
                                // 「未分类」= 没有标签的卡片
                                collection == "未分类" -> tag.isBlank()
                                tag.isBlank() -> false
                                else -> collection.contains(tag) || tag.contains(collection)
                            }
                        }
                    }
                    matching.randomOrNull()
                }
            }
            else -> cards.randomOrNull()
        }
    }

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

    private fun showReminder(rule: JSONObject): Boolean {
        if (reminderView != null) return false
        if (isQuietHours(System.currentTimeMillis())) return false
        val card = chooseCard(rule) ?: return false
        // 开屏广告：右上角「跳过 | N」倒计时，倒计时结束才能跳过
        val skipSeconds = if (ruleHasTrigger(rule, "onOpen")) {
            modeConfig(rule, "onOpen", "skipSeconds", "skipSeconds", 5)
        } else {
            -1
        }
        return displayCard(
            card, rule,
            preview = false,
            adStyle = if (skipSeconds >= 0) "splash" else "",
            skipSeconds = skipSeconds,
        )
    }

    /** 预览：直接展示指定卡片，手动关闭、不计入复习统计。 */
    fun showPreviewCard(cardJson: String) {
        val card = runCatching { JSONObject(cardJson) }.getOrNull() ?: return
        val rule = JSONObject().apply {
            put("id", -1)
            put("closeType", "manual")
            put("source", "fixed")
            put("fixedCardId", card.optInt("id", -1))
        }
        displayCard(card, rule, preview = true)
    }

    /** 通知栏广告被点击：用同一套原生卡片展示资料（按规则数据源抽卡）。 */
    fun showAdCard(ruleId: Int, cardId: Int = -1) {
        val rules = readRules()
        val rule = if (ruleId >= 0) {
            rules.firstOrNull { it.optInt("id") == ruleId }
        } else {
            null
        }
        // 通知点进来时按记录下的卡片 id 打开同一张，避免又随机抽到别的
        val pinned = if (cardId >= 0) {
            readCards().firstOrNull { it.optInt("id") == cardId }
        } else {
            null
        }
        val card = pinned ?: if (rule != null) chooseCard(rule) else readCards().randomOrNull()
        if (card == null) return
        val displayRule = rule ?: JSONObject().apply {
            put("id", -1)
            put("closeType", "manual")
            put("source", "random")
        }
        displayCard(card, displayRule, preview = false, showTopBar = false)
    }

    private fun displayCard(
        card: JSONObject,
        rule: JSONObject,
        preview: Boolean,
        lockSeconds: Int = 0,
        adStyle: String = "",
        showTopBar: Boolean = true,
        skipSeconds: Int = -1,
        directContent: Boolean = false,
    ): Boolean {
        if (reminderView != null) return false
        if (!Settings.canDrawOverlays(this)) return false
        previewMode = preview
        reminderRule = rule
        val root = buildReminderCard(
            card, rule, lockSeconds, adStyle, showTopBar, skipSeconds, directContent,
        )
        val scrim = FrameLayout(this).apply { setBackgroundColor(0x33000000) }
        windowManager.addView(scrim, overlayParams(touchable = false))
        windowManager.addView(root, overlayParams(touchable = true))
        scrimView = scrim
        reminderView = root
        if (rule.optString("closeType") == "automatic") {
            startAutoClose(rule.optInt("seconds", 15).coerceAtLeast(1))
        }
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

    private fun buildReminderCard(
        card: JSONObject,
        rule: JSONObject,
        lockSeconds: Int = 0,
        adStyle: String = "",
        showTopBar: Boolean = true,
        skipSeconds: Int = -1,
        directContent: Boolean = false,
    ): View {
        val type = card.optString("type")
        val typeLabel = when (type) {
            "knowledge" -> "知识点卡"
            "task" -> "轻任务卡"
            else -> "翻转卡"
        }
        val accent = when (type) {
            "knowledge" -> 0xFF4F8A8B.toInt()
            "task" -> 0xFFB8794D.toInt()
            else -> 0xFF3D7778.toInt()
        }
        val panelColor = when (type) {
            "knowledge" -> 0xFFEFF6F5.toInt()
            "task" -> 0xFFFFF5EC.toInt()
            else -> 0xFFFFFFFF.toInt()
        }
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            // 马卡龙渐变背板：开屏（淡紫→淡粉）、复活（淡蓝→淡紫）
            background = when (adStyle) {
                "splash" -> roundedGradientBackground(
                    0xFFEAD9FF.toInt(), 0xFFFFD9EC.toInt(), 0f,
                )
                "rewarded" -> roundedGradientBackground(
                    0xFFDDEBFF.toInt(), 0xFFE8D9FF.toInt(), 0f,
                )
                else -> roundedBackground(0xFFF7F7F7.toInt(), 0f)
            }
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
            // 开屏广告头部：右上角「跳过 | N」胶囊（倒计时结束才可点）
            val skipButton = TextView(this).apply {
                text = if (skipSeconds > 0) "跳过 | $skipSeconds" else "跳过"
                textSize = 12f
                setTextColor(0xFFFFFFFF.toInt())
                gravity = Gravity.CENTER
                setPadding(dp(14), dp(7), dp(14), dp(7))
                background = roundedBackground(0x66000000, dp(18).toFloat())
                isEnabled = skipSeconds <= 0
                setOnClickListener { closeReminder() }
            }
            topBar.addView(skipButton)
            if (skipSeconds > 0) startSplashCountdown(skipButton, skipSeconds)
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
            // 激励广告头部：广告 ▾ + 「N 秒后可获得奖励」 + 关闭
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
                text = "${lockSeconds.coerceAtLeast(15)} 秒后可获得奖励"
                textSize = 11f
                setTextColor(0xFF8E8E8E.toInt())
                setPadding(dp(10), 0, 0, 0)
            }
            topBar.addView(rewardLabel)
            topBar.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
            topBar.addView(TextView(this).apply {
                text = "✕ 关闭"
                textSize = 13f
                setTextColor(0xFF7A7A7A.toInt())
                setPadding(dp(10), dp(4), 0, dp(4))
                setOnClickListener { closeReminder() }
            })
            lockRewardLabel = rewardLabel
        }
        if (showTopBar) container.addView(topBar)

        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(22), dp(20), dp(22), dp(18))
        }
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = if (type == "knowledge") Gravity.CENTER_VERTICAL else Gravity.CENTER
            setPadding(0, 0, 0, 0)
            background = roundedBackground(panelColor, dp(24).toFloat())
        }
        if (type == "task") {
            val check = TextView(this).apply {
                text = "○"
                textSize = 44f
                gravity = Gravity.CENTER
                setTextColor(accent)
                setPadding(0, dp(18), 0, 0)
                setOnClickListener {
                    text = if (text == "○") "✓" else "○"
                }
            }
            panel.addView(check, LinearLayout.LayoutParams(-2, -2))
        }
        // 正文用 WebView 渲染 Markdown（标题/列表/代码/链接/图片），原生 TextView 无法渲染富文本
        // 直显模式：内容与答案一次性全部展示，不再需要「查看答案」
        val cardWeb = createCardWebView(card, showAll = directContent)
        panel.addView(cardWeb, LinearLayout.LayoutParams(-1, 0, 1f))
        reminderWebView = cardWeb
        content.addView(panel, LinearLayout.LayoutParams(-1, 0, 1f))
        container.addView(content, LinearLayout.LayoutParams(-1, 0, 1f))

        if (rule.optString("closeType") == "automatic") {
            val progress = View(this).apply {
                setBackgroundColor(accent)
            }
            container.addView(progress, LinearLayout.LayoutParams(-1, dp(2)))
            progress.post {
                progress.pivotX = progress.width.toFloat()
                val duration = rule.optInt("seconds", 15).coerceAtLeast(1) * 1000L
                ObjectAnimator.ofFloat(progress, View.SCALE_X, 1f, 0f).apply {
                    this.duration = duration
                    addListener(object : android.animation.AnimatorListenerAdapter() {
                        override fun onAnimationEnd(animation: android.animation.Animator) {
                            closeReminder()
                        }
                    })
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
                directContent -> "关闭"
                type == "task" -> "完成了"
                type == "knowledge" -> "已掌握"
                else -> "揭晓答案"
            },
            filled = true,
            accent = accent,
        )
        // 开屏广告底部不放按钮：跳过在右上角，内容本身即可揭晓
        if (adStyle != "splash") {
            actionArea.addView(primaryButton, LinearLayout.LayoutParams(0, dp(52), 1f))
            val skip = actionButton("跳过", filled = false)
            skip.setOnClickListener { closeReminder() }
            val skipParams =
                LinearLayout.LayoutParams(-2, dp(52)).apply { leftMargin = dp(10) }
            // 「看广告复活」锁定模式不给跳过；直显模式只保留一个关闭按钮
            if (lockSeconds <= 0 && !directContent) {
                actionArea.addView(skip, skipParams)
            }
            container.addView(actionArea, LinearLayout.LayoutParams(-1, -2))
        }

        if (lockSeconds > 0) {
            // 右上角不太明显的关闭按钮（应急出口）
            topBar.addView(TextView(this).apply {
                text = "×"
                textSize = 17f
                setTextColor(0x558A8A8A)
                setPadding(dp(10), 0, 0, 0)
                setOnClickListener { closeReminder() }
            })
            startLockCountdown(primaryButton, lockSeconds)
        } else if (directContent) {
            primaryButton.setOnClickListener { closeReminder() }
        } else if (type == "flip") {
            // 不再翻面：直接揭晓 WebView 里被模糊遮住的答案
            primaryButton.setOnClickListener {
                reminderWebView?.evaluateJavascript(
                    "window.revealAnswer && window.revealAnswer()",
                    null,
                )
            }
        } else {
            primaryButton.setOnClickListener { completeReview() }
        }
        reminderActionArea = actionArea
        reminderAccent = accent
        // 激励广告底部品牌条：图标 + 名称 + 查看详情
        if (adStyle == "rewarded") {
            val brandBar = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(14), dp(10), dp(14), dp(10))
                background = roundedBackground(0xFFFFFFFF.toInt(), dp(16).toFloat())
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
                setTextColor(0xFF2D2D2D.toInt())
                setTypeface(typeface, android.graphics.Typeface.BOLD)
            })
            nameBox.addView(TextView(this).apply {
                text = "一起把注意力抢回来"
                textSize = 11f
                setTextColor(0xFF8A8A8A.toInt())
            })
            brandBar.addView(nameBox, LinearLayout.LayoutParams(0, -2, 1f))
            brandBar.addView(TextView(this).apply {
                text = "查看详情"
                textSize = 13f
                gravity = Gravity.CENTER
                setTextColor(0xFFFFFFFF.toInt())
                setPadding(dp(16), dp(9), dp(16), dp(9))
                background = roundedBackground(0xFF3D7778.toInt(), dp(10).toFloat())
                setOnClickListener { closeReminder() }
            })
            container.addView(brandBar, LinearLayout.LayoutParams(-1, -2).apply {
                leftMargin = dp(22)
                rightMargin = dp(22)
                bottomMargin = dp(14)
            })
        }
        reminderCard = card
        // 开屏广告：底部轻提示「上滑关闭」，并支持上滑关闭
        if (adStyle == "splash") {
            container.addView(TextView(this).apply {
                text = "↑ 上滑关闭"
                textSize = 11f
                gravity = Gravity.CENTER
                setTextColor(0x99000000.toInt())
                setPadding(0, dp(6), 0, dp(12))
            }, LinearLayout.LayoutParams(-1, -2))
            val wrapper = SwipeDismissLayout(this).apply {
                onSwipeUp = { closeReminder() }
                addView(container, FrameLayout.LayoutParams(-1, -1))
            }
            return wrapper
        }
        return container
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

    /** 中场弹窗内容区模板（红底 + 浅金文字的 Markdown 渲染）。 */
    private fun loadMidrollTemplate(): String {
        midrollTemplateHtml?.let { return it }
        val html = runCatching {
            assets.open("midroll_card.html").bufferedReader().use { it.readText() }
        }.getOrDefault("")
        midrollTemplateHtml = html
        return html
    }

    private fun createCardWebView(card: JSONObject, showAll: Boolean = false): WebView {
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
        renderCardWebView(web, card, showBack = false, showAll = showAll)
        return web
    }

    private fun renderCardWebView(
        web: WebView,
        card: JSONObject,
        showBack: Boolean,
        showAll: Boolean = false,
    ) {
        val type = card.optString("type")
        val tagText = card.optString("tag").trim()
        var text = when {
            showAll -> {
                val front = card.optString("front")
                val back = card.optString("back").trim()
                if (back.isEmpty()) front else "$front\n\n---\n\n$back"
            }
            showBack -> card.optString("back")
            else -> card.optString("front")
        }
        if (!showBack && !showAll && type == "knowledge" && tagText.isNotBlank()) {
            text = "$tagText\n\n$text"
        }
        // 记忆卡：答案随正面一起下发，由 WebView 内默认模糊遮住，点击揭晓
        val answer = if (!showAll && !showBack && type == "flip") {
            card.optString("back")
        } else {
            ""
        }
        var hint = when {
            showAll -> ""
            !showBack && type == "flip" -> ""
            !showBack && type == "knowledge" -> "读完后，试着回想一个重点"
            !showBack && type == "task" -> "做完这件小事后，点下方完成"
            else -> "回想一下，再做个自评"
        }
        val rule = reminderRule
        if (rule != null && rule.optString("closeType") == "automatic") {
            hint += " · ${rule.optInt("seconds", 15)} 秒后自动消失"
        }
        val fontSize = when {
            showAll -> 21
            type == "task" -> 24
            type == "knowledge" -> 19
            else -> if (showBack) 20 else 26
        }
        val align = if (type == "knowledge" || showAll) "start" else "center"
        // 回忆卡：题目主题色加粗、比答案大一点（模板里靠 recall class 控制）
        val modeClass = if (type == "flip" && !showAll && !showBack) " recall" else ""
        val html = loadCardTemplate()
            .replace("__FONT_SIZE__", fontSize.toString())
            .replace("__ALIGN_CLASS__", align + modeClass)
            .replace("__ALIGN__", align)
            .replace("__CONTENT__", JSONObject.quote(inlineLocalMedia(text)))
            .replace("__ANSWER__", JSONObject.quote(inlineLocalMedia(answer)))
            .replace("__HINT__", JSONObject.quote(hint))
        web.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
    }

    /** 开屏广告：右上角「跳过 | N」倒计时，倒计时期间不可跳过。 */
    private fun startSplashCountdown(button: TextView, skipSeconds: Int) {
        splashCountdownTimer?.cancel()
        var remaining = skipSeconds
        splashCountdownTimer = object : CountDownTimer(skipSeconds * 1000L, 1000L) {
            override fun onTick(millisUntilFinished: Long) {
                remaining = ((millisUntilFinished + 999) / 1000).toInt().coerceAtLeast(0)
                button.text = "跳过 | $remaining"
            }

            override fun onFinish() {
                button.text = "跳过"
                button.isEnabled = true
                button.background = roundedBackground(0x99000000.toInt(), dp(18).toFloat())
            }
        }.start()
    }

    /** 「看广告复活」：按钮锁定倒计时，看满才能继续用 App。 */
    private fun startLockCountdown(button: TextView, lockSeconds: Int) {
        reviveCountdownTimer?.cancel()
        var remaining = lockSeconds
        button.isEnabled = false
        button.alpha = 0.55f
        button.text = "还需 ${remaining} 秒"
        reviveCountdownTimer = object : CountDownTimer(lockSeconds * 1000L, 1000L) {
            override fun onTick(millisUntilFinished: Long) {
                remaining = ((millisUntilFinished + 999) / 1000).toInt().coerceAtLeast(0)
                button.text = "还需 ${remaining} 秒"
                lockRewardLabel?.text = "$remaining 秒后可获得奖励"
            }

            override fun onFinish() {
                button.isEnabled = true
                button.alpha = 1f
                button.text = "继续使用 App"
                lockRewardLabel?.text = "已看完，奖励已到账"
                button.setOnClickListener { completeReview() }
            }
        }.start()
    }

    // ---------------- 看广告复活 ----------------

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
        val lockSeconds = modeConfig(rule, "revive", "lockSeconds", "lockSeconds", 15)
            .coerceAtLeast(5)
        return displayCard(
            card, rule,
            preview = false,
            lockSeconds = lockSeconds,
            adStyle = "rewarded",
        )
    }

    /** 「立即测试」：直接展示对应模式的广告，用传入的当前配置覆盖规则配置。 */
    private fun runTestAdMode(mode: String, configJson: String) {
        // 清掉残留的提醒卡，保证测试能看到新卡片
        if (reminderView != null) closeReminder()
        val override = runCatching { JSONObject(configJson) }.getOrNull()
        val baseRule = readRules().firstOrNull { ruleHasTrigger(it, mode) }
            ?: readRules().firstOrNull()
        if (baseRule == null) {
            Toast.makeText(this, "测试失败：还没有规则，先建一条规则", Toast.LENGTH_LONG).show()
            return
        }
        val rule = JSONObject(baseRule.toString())
        val modes = rule.optJSONArray("modes")
        if (modes != null && override != null) {
            for (index in 0 until modes.length()) {
                val modeJson = modes.optJSONObject(index) ?: continue
                if (modeJson.optString("type") != mode) continue
                val config = modeJson.optJSONObject("config") ?: JSONObject()
                val keys = override.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    config.put(key, override.get(key))
                }
                modeJson.put("config", config)
            }
        }
        when (mode) {
            "floating" -> {
                if (redPacketView != null) removeRedPacket()
                redPacketRuleId = rule.optInt("id").toString()
                val showContent = modeConfigBool(rule, "floating", "showContent", false)
                val bubble = if (showContent) {
                    chooseCard(rule)?.let { plainPreview(it.optString("front"), 16) }
                } else {
                    null
                }
                showRedPacket(redPacketRuleId.orEmpty(), bubble)
            }
            "notification" -> postAdNotification(rule)
            "revive" -> showReviveCard(rule)
            "onOpen" -> {
                val card = chooseCard(rule) ?: return
                val skipSeconds =
                    modeConfig(rule, "onOpen", "skipSeconds", "skipSeconds", 5)
                val shown = displayCard(
                    card, rule,
                    preview = false,
                    adStyle = "splash",
                    skipSeconds = skipSeconds,
                )
                android.util.Log.d("Huanri", "test onOpen shown=$shown")
            }
            "afterMinutes" -> showMidroll(rule)
            "danmaku" -> {
                removeDanmaku()
                showDanmaku(rule)
            }
            else -> Unit
        }
    }

    private fun onCardTapped() {
        // 记忆卡现在直接展示全部内容、答案在卡片内模糊遮挡并点击揭晓，
        // 不再需要整卡翻面；这里不做处理。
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

    private fun startAutoClose(seconds: Int) {
        closeTimer?.cancel()
        closeTimer = object : CountDownTimer(seconds * 1000L, 1000L) {
            override fun onTick(millisUntilFinished: Long) = Unit
            override fun onFinish() = closeReminder()
        }.start()
    }

    private fun completeReview() {
        // 预览不计入复习统计
        if (!previewMode) {
            val cardId = reminderCard?.optInt("id", -1) ?: -1
            sendBroadcast(
                Intent(ACTION_REVIEWED).setPackage(packageName).putExtra("cardId", cardId)
            )
        }
        closeReminder()
    }

    private fun closeReminder() {
        closeTimer?.cancel()
        closeTimer = null
        reviveCountdownTimer?.cancel()
        reviveCountdownTimer = null
        splashCountdownTimer?.cancel()
        splashCountdownTimer = null
        lockRewardLabel = null
        reminderWebView = null
        reminderActionArea = null
        reminderCard = null
        reminderRule = null
        reminderShowingBack = false
        previewMode = false
        val previewOnly = previewOnlyService
        previewOnlyService = false
        val card = reminderView
        reminderView = null
        if (card != null && card.isAttachedToWindow) windowManager.removeView(card)
        val scrim = scrimView
        scrimView = null
        if (scrim != null && scrim.isAttachedToWindow) windowManager.removeView(scrim)
        if (previewOnly) stopSelf()
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    /** 开屏广告：向上滑动可直接关闭（不阻塞内部滚动/点击，未达阈值时交给子 View）。 */
    private inner class SwipeDismissLayout(context: Context) : FrameLayout(context) {
        var onSwipeUp: (() -> Unit)? = null
        private var startY = 0f
        private var startX = 0f
        private var dismissed = false

        override fun dispatchTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    startY = event.rawY
                    startX = event.rawX
                    dismissed = false
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!dismissed) {
                        val dy = event.rawY - startY
                        val dx = event.rawX - startX
                        if (dy < -dp(110) && kotlin.math.abs(dx) < dp(90)) {
                            dismissed = true
                            onSwipeUp?.invoke()
                            return true
                        }
                    }
                }
            }
            return super.dispatchTouchEvent(event)
        }
    }

    companion object {
        const val ACTION_START = "cn.huanri.app.action.START_MONITOR"
        const val ACTION_UPDATE = "cn.huanri.app.action.UPDATE_MONITOR"
        const val ACTION_PREVIEW = "cn.huanri.app.action.PREVIEW_CARD"
        const val EXTRA_CARD_JSON = "cardJson"
        const val ACTION_REVIEWED = "cn.huanri.app.action.REVIEWED"
        const val EXTRA_CONFIG_JSON = "configJson"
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
        private const val CONFIG_KEY = "config"
        private const val ACCESSIBILITY_DATE_KEY = "accessibilityUsageDate"
        private const val ACCESSIBILITY_USAGE_KEY = "accessibilityUsage"
        private const val ACCESSIBILITY_FIRED_RULES_KEY = "accessibilityFiredRules"
        private const val POLL_INTERVAL_MS = 2500L
        private const val ON_OPEN_COOLDOWN_MS = 60_000L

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
            "1 笔退款已到账，点击查看",
            "你关注的商品降价了，限时 3 折",
            "有人给你留言了",
            "你的红包即将过期",
            "你有一条新的学习提醒",
        )

        private const val AD_CHANNEL_ID = "huanri_ad_notifications"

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

        /** 请求展示一张卡片预览（与真实提醒共用同一原生渲染组件）。 */
        fun requestPreview(context: Context, cardJson: String): Boolean {            val service = activeInstance
            if (service != null) {
                service.handler.post { service.showPreviewCard(cardJson) }
                return true
            }
            return try {
                val intent = Intent(context, ReminderMonitorService::class.java)
                    .setAction(ACTION_PREVIEW)
                    .putExtra(EXTRA_CARD_JSON, cardJson)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (error: Exception) {
                false
            }
        }

        /** 通知点击：让运行中的服务用原生卡展示资料（按规则数据源抽卡）。 */
        fun showAdCardFromNotification(ruleId: Int, cardId: Int = -1): Boolean {
            val service = activeInstance ?: return false
            service.handler.post { service.showAdCard(ruleId, cardId) }
            return true
        }

        /** 手动测试某个广告模式（绕过免打扰与随机延迟，用界面上当前的配置）。 */
        fun testAdMode(mode: String, configJson: String): Boolean {
            val service = activeInstance ?: return false
            service.handler.post { service.runTestAdMode(mode, configJson) }
            return true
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
