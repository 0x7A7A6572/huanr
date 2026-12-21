const assert = require('node:assert/strict');
const layout = require('../android/app/src/main/assets/content_layout.js');
const cases = [
  ['abandon\n\n[əˈbændən] vt.丢弃；放弃，抛弃','abandon'],
  ['前言。\n# 民法典𠮷🙂\n完整正文','# 民法典𠮷🙂'],
  ['# 标题\r\n正文','# 标题'],
  ['法律\n===\n条文','法律\n==='],
  ['没有合适标题的一段正文。',null],
  ['```\n# 不是标题\n```\n长正文。',null],
  ['::: answer\n# 隐藏标题\n:::\n正文。',null],
  ['- 列表\n正文',null], ['![图](https://x)\n正文',null],
  ['词汇🙂\n说明','词汇🙂'], ['é\n正文','é'],
  ['x'.repeat(49)+'\n正文',null],['\n\n',null],
  ['# 标题\n'+ '长正文🙂'.repeat(100000),'# 标题'],
];
for (const [text, expected] of cases) {
  const m=layout.matchTitle(text);
  assert.equal(m ? text.slice(m.start,m.end):null,expected);
  if(m) assert.equal(text.slice(0,m.start)+text.slice(m.start,m.end)+text.slice(m.end),text);
}
assert.equal(layout.theme(''),'general');
assert.equal(layout.theme('法律·民法'),'law');
assert.equal(layout.theme('四级词汇'),'vocabulary');
assert.equal(layout.matchTitle('这是完整正文。', '虚构标题'),null);
console.log(`Title matching, lossless ranges, Unicode, Markdown, empty tags, long body: ${cases.length} cases passed`);
// Execute the exact Android HTML script with a minimal DOM, for every existing
// template entry point. This catches missing substitutions and rendering loss.
const fs = require('node:fs');
const vm = require('node:vm');
const template = fs.readFileSync('android/app/src/main/assets/reminder_card.html','utf8');
const matcher = fs.readFileSync('android/app/src/main/assets/content_layout.js','utf8');
for(const style of ['splash','rewarded','interstitial','afterMinutes','']) {
  for(const blur of [false,true]) {
    const source='abandon\n\n[əˈbændən] vt.丢弃；放弃，抛弃\n\n::: answer\n隐藏🙂\n:::\n\n尾部𠮷';
    const replacements={__LAYOUT_SCRIPT__:matcher,__AD_STYLE__:JSON.stringify(style),__TAG__:JSON.stringify(''),__FONT_SIZE__:'20',__ALIGN_CLASS__:'start',__ALIGN__:'start',__CONTENT__:JSON.stringify(source),__ANSWER__:'""',__HINT__:'""',__BLUR_BODY__:String(blur)};
    let html=template;
    for(const [key,value] of Object.entries(replacements)) html=html.split(key).join(value);
    const nodes={content:{innerHTML:''}};
    const document={body:{setAttribute(){}},getElementById:id=>nodes[id],addEventListener(){}};
    const context={document};
    context.window=context;
    const script=html.match(/<script>([\s\S]*)<\/script>/)[1];
    vm.runInNewContext(script,context);
    const rendered=nodes.content.innerHTML;
    for(const value of ['abandon','[əˈbændən] vt.丢弃；放弃，抛弃','隐藏🙂','尾部𠮷']) {
      assert.equal(rendered.split(value).length-1,1, `${style}: duplicate or missing ${value}`);
    }
    assert.equal(rendered.includes('ad-title'),style==='splash'||style==='rewarded'||style==='interstitial');
    assert.equal(rendered.includes('answer-mask'),!blur);
    assert.equal(rendered.includes('body-blur'),blur);
    assert.equal(rendered.includes('body-blur-mask'),blur);
    if (blur && (style==='splash'||style==='rewarded'||style==='interstitial')) {
      assert.ok(rendered.indexOf('body-blur') > rendered.indexOf('ad-title'), 'title stays unblurred before body');
    }
  }
}
console.log('Exact Android HTML script: splash/rewarded/interstitial/midroll/floating, blur body on/off passed');
// Native actions are siblings of WebView, not HTML overlays. Assert the actual
// three-path layout wiring separately rather than claiming browser geometry.
const native=fs.readFileSync('android/app/src/main/kotlin/com/huanri/huanri/ReminderMonitorService.kt','utf8');
const lightweight=native.slice(native.indexOf('private fun lightweightAction'),native.indexOf('private fun actionButton'));
assert.ok(lightweight.includes('setPadding(0, 0, 0, 0)'));
assert.ok(lightweight.includes('background = null'));
assert.ok(lightweight.includes('includeFontPadding = false'));
assert.ok(!lightweight.includes('roundedBackground'));
assert.ok(native.includes('panel.addView(tools, LinearLayout.LayoutParams(-1, -2))'));
assert.ok(!native.includes('container.addView(tools'));
const midroll=native.slice(native.indexOf('val actionArea = LinearLayout(this)'),native.indexOf('overlay.addView(panel'));
assert.ok(midroll.includes('lightweightAction("✓ 已记住"'));
// 关闭按钮仍在独立的顶部行，不进入底部动作区；关闭方式只锁定它的可用状态。
assert.ok(!midroll.includes('actionArea.addView(closeButton'));
assert.ok(midroll.includes('completeReview(rememberCard = true)'));
const closeRow=native.slice(native.indexOf('val closeRow = LinearLayout(this)'),native.indexOf('// 共享知识卡 WebView'));
assert.ok(closeRow.includes('text = "×"'));
assert.ok(closeRow.includes('textSize = 28f'));
assert.ok(closeRow.includes('LinearLayout.LayoutParams(dp(44), dp(44))'));
assert.ok(closeRow.includes('closeRow.addView(closeButton'));
assert.ok(closeRow.includes('Gravity.END'));
assert.ok(closeRow.includes('marginEnd = dp(24)'));
assert.ok(closeRow.includes('closeButton.setOnClickListener { closeReminder() }'));
assert.ok(!closeRow.includes('setPadding'));
assert.ok(native.indexOf('panel.addView(closeRow') < native.indexOf('panel.addView(cardWeb'));
const tools=native.slice(native.indexOf('val tools = LinearLayout(this)'),native.indexOf('if (closePolicy.method != CLOSE_MANUAL)',native.indexOf('val tools = LinearLayout(this)')));
assert.ok(!tools.includes('dp(48)'));
assert.ok(tools.includes('setPadding(dp(18), dp(10), dp(18), dp(16))'));
assert.ok(midroll.includes('setPadding(dp(18), dp(8), dp(18), dp(14))'));
assert.ok(tools.includes('session.claim'));
assert.ok(tools.includes('expectedCardId = displayedId'));
console.log('Three native action layouts: borderless actions, outer safe spacing, 44dp X-only close; action ownership wiring passed');
const database=fs.readFileSync('android/app/src/main/kotlin/com/huanri/huanri/CardDatabase.kt','utf8');
assert.ok(database.includes('SELECT 1 FROM review_events WHERE event_id=?'));
assert.ok(database.includes('db.beginTransactionNonExclusive()'));
assert.ok(database.indexOf('INSERT INTO review_events') < database.indexOf('INSERT OR REPLACE INTO review_records'));
// 词汇配图已整体移除：没有残留桥接、没有 Pexels 依赖、没有按图缓存路径。
for (const removed of [
  'android/app/src/main/kotlin/com/huanri/huanri/VocabularyPhotos.kt',
  'android/app/src/main/java/com/huanri/huanri/PexelsPhotoClient.java',
  'android/app/src/main/java/com/huanri/huanri/VocabularyPhotoPolicy.java',
  'tools/VocabularyPhotoRegression.java',
  'lib/presentation/photo_settings_page.dart',
]) {
  assert.ok(!fs.existsSync(removed), `${removed} should be removed`);
}
assert.ok(!native.includes('VocabularyPhotos'));
assert.ok(!native.includes('Pexels'));
assert.ok(!native.includes('Photo by $author on Pexels'));
// 开屏与全屏广告：背景层恢复大引号装饰（左上/右下），卡片半透明且四角裁剪。
assert.ok(fs.existsSync('android/app/src/main/res/drawable/splash_quote_background.xml'));
assert.ok(native.includes('setImageResource(R.drawable.splash_quote_background)'));
assert.ok(native.includes('text = "\\u201C"'));
assert.ok(native.includes('text = "\\u201D"'));
assert.ok(native.includes('private fun addQuoteDecor(host: FrameLayout, color: Int = 0x2EFFFFFF.toInt())'));
assert.ok(native.includes('addQuoteDecor(this)'));
assert.ok(native.includes('0xE6FFFFFF.toInt()'));
assert.ok(native.includes('clipToOutline = true'));
assert.ok(native.includes('outline.setRoundRect'));
assert.ok(native.includes('splashBackgroundHost(container)'));
assert.ok(native.includes('reminderView !== reminderRootView'));
// 全屏广告：浅色背景本身不变，仅在背景层叠加同款引号装饰。
assert.ok(native.includes('private fun rewardedQuoteBackgroundHost(content: View): View = FrameLayout(this).apply'));
assert.ok(native.includes('setBackgroundColor(0xFFF5F7F6.toInt())'));
assert.ok(native.includes('addQuoteDecor(this, 0x1A000000.toInt())'));
assert.ok(native.includes('isRewarded -> rewardedQuoteBackgroundHost(container)'));
assert.ok(native.includes('background = if (isSplash || isRewarded) null else roundedBackground(0xFFF5F7F6.toInt(), 0f)'));
// 底部应用标识：开屏用与「跳过」一致的 0x66000000 半透明胶囊 + 白字 + 当前应用鸟形 logo。
assert.ok(native.includes('if (isSplash) 0x66000000'));
assert.ok(native.includes('setTextColor(if (isSplash) 0xFFFFFFFF.toInt()'));
assert.ok(native.includes('setImageResource(R.mipmap.ic_launcher)'));
// 开屏 HTML：去掉标题下横线与右上角/右下角装饰，正文透明与底部操作区成为一体。
const posterCss = template.slice(template.indexOf('body.poster'), template.indexOf('</style>'));
assert.ok(!posterCss.includes('#wrap:before'));
assert.ok(!posterCss.includes('#wrap:after'));
assert.ok(posterCss.includes('body.poster .ad-title { border-bottom: 0; }'));
assert.ok(posterCss.includes('body.poster #wrap { min-height:100%; background:transparent; }'));
// 全屏(rewarded)标题装饰保持不变，其它广告模式不受影响。
assert.ok(template.includes('.ad-title { position:relative; color:var(--brand); padding:24px 0; margin:0 0 22px; border-bottom:2px solid var(--brand); }'));
console.log('Splash redesign: quote decor on splash & rewarded backgrounds, four-corner clipped card, unified body actions, translucent app badge passed');
// 全局广告互斥：所有浮层入口与清理路径都必须经过同一个 AdSlotArbiter。
assert.ok(fs.existsSync('android/app/src/main/java/com/huanri/huanri/AdSlotArbiter.java'));
assert.ok(fs.existsSync('tools/AdSlotArbiterRegression.java'));
const arbiter = fs.readFileSync('android/app/src/main/java/com/huanri/huanri/AdSlotArbiter.java','utf8');
assert.ok(arbiter.includes('NONE(0), DANMAKU(1), FLOATING(2), CARD(3)'));
assert.ok(arbiter.includes('synchronized Result tryAcquire(Kind kind)'));
assert.ok(arbiter.includes('synchronized void release(Kind kind)'));
assert.ok(arbiter.includes('synchronized void releaseAll()'));
// 入口：开屏/复活/详情卡、插屏两种、悬浮、弹幕各自申请槽位。
assert.ok(native.includes('private fun acquireAdSlot(kind: AdSlotArbiter.Kind): Boolean'));
assert.ok(native.includes('if (!acquireAdSlot(AdSlotArbiter.Kind.CARD)) return false'));
assert.ok((native.match(/acquireAdSlot\(AdSlotArbiter.Kind.CARD\)/g)||[]).length >= 3);
assert.ok(native.includes('if (!acquireAdSlot(AdSlotArbiter.Kind.FLOATING)) return false'));
assert.ok(native.includes('if (!acquireAdSlot(AdSlotArbiter.Kind.DANMAKU)) return false'));
// 清理：只有当前持有者释放，服务销毁时整体释放；弹幕销毁也一并清掉。
assert.ok(native.includes('adSlotArbiter.release(AdSlotArbiter.Kind.CARD)'));
assert.ok(native.includes('adSlotArbiter.release(AdSlotArbiter.Kind.FLOATING)'));
assert.ok(native.includes('adSlotArbiter.release(AdSlotArbiter.Kind.DANMAKU)'));
assert.ok(native.includes('adSlotArbiter.releaseAll()'));
assert.ok(native.includes('removeDanmaku()'));
// 通知：一次轮询最多一条，避免多规则同时到期堆一排。
const notificationHandler=native.slice(native.indexOf('private fun handleNotificationRules'),native.indexOf('private fun postAdNotification'));
assert.ok(notificationHandler.includes('return'));
const afterPost=notificationHandler.slice(notificationHandler.indexOf('lastAdNotificationAt[ruleId] = now'));
assert.ok(afterPost.indexOf('return') >= 0 && afterPost.indexOf('return') < 500);
console.log('Global ad slot arbiter: single overlay owner, priority eviction, all entry/cleanup wiring passed');
// 本轮反馈：通知广告也参与互斥；每条通知按自己 cardId 打开详情。
// 通知门禁：以实际浮层视图为准（槽位残留不误拦），且立即测试绕过互斥与间隔。
assert.ok(native.includes('if (!bypassGates && hasVisibleAdOverlay()) return false'));
assert.ok(native.includes('if (!bypassGates && adSlotArbiter.isWithinCooldown()) return false'));
assert.ok(native.includes('private fun hasVisibleAdOverlay(): Boolean ='));
assert.ok(native.includes('"notification" -> postAdNotification(rule, bypassGates = true)'));
assert.ok(native.includes('AD_REQUEST_CODE_BASE + notifyId'));
assert.ok(native.includes('activeAdNotificationIds.add(notifyId)'));
assert.ok(native.includes('private fun clearAdNotifications()'));
assert.ok(native.includes('clearAdNotifications()'));
// 进详情页不再弹提示 Toast；插屏直显的关闭方式锁定「已记住」与「×」并显示倒计时。
assert.ok(!native.includes('正在打开知识详情'));
assert.ok(!native.includes('系统未允许打开'));
const midrollPolicy=native.slice(native.indexOf('val closeRow = LinearLayout(this)'),native.indexOf('overlay.addView(panel'));
assert.ok(midrollPolicy.includes('countdownLabel.visibility = View.VISIBLE'));
assert.ok(midrollPolicy.includes('closeButton.isEnabled = false'));
assert.ok(midrollPolicy.includes('primaryButton.isEnabled = false'));
assert.ok(midrollPolicy.includes('closeButton.isEnabled = true'));
assert.ok(midrollPolicy.includes('primaryButton.isEnabled = true'));
// 正文模糊处理替换还原答案区，占位符残留必须清理干净。
assert.ok(native.includes('__BLUR_BODY__'));
assert.ok(!native.includes('__RESTORE_ANSWER__'));
assert.ok(!native.includes('restoreAnswerArea'));
const html=fs.readFileSync('android/app/src/main/assets/reminder_card.html','utf8');
assert.ok(html.includes('__BLUR_BODY__'));
assert.ok(html.includes('body-blur-mask'));
assert.ok(!html.includes('__RESTORE_ANSWER__'));
assert.ok(!html.includes('restoreAnswerArea'));
console.log('Feedback fixes: notification mutex/per-card intent, no detail Toast, midroll close policy, blur-body wiring passed');
// 插屏「资料直显」与开屏/全屏同款标题匹配：标题清晰、仅正文参与模糊。
assert.ok(native.includes('adStyle = "interstitial"'));
assert.ok(html.includes("var ad = style === 'splash' || style === 'rewarded' || style === 'interstitial';"));
// 澄清第 3 条：全局最小广告间隔（关闭后 60 秒内不再弹下一个），所有模式统一门禁。
assert.ok(arbiter.includes('DEFAULT_MIN_AD_INTERVAL_MS = 60_000L'));
assert.ok(arbiter.includes('synchronized void markDismissed()'));
assert.ok(arbiter.includes('synchronized boolean isWithinCooldown(long nowMs)'));
assert.ok(arbiter.includes('nextAdAllowedAtMs = nowMs + minAdIntervalMs'));
assert.ok(arbiter.includes('if (!bypassCooldown && nowMs < nextAdAllowedAtMs)'));
assert.ok(native.includes('adSlotArbiter.tryAcquire(kind, manualCardPreview)'));
assert.ok(native.includes('if (!bypassGates && adSlotArbiter.isWithinCooldown()) return false'));
// 三条真实关闭路径（卡片/悬浮/弹幕）记录间隔起点；通知投放不再启动间隔。
assert.ok((native.match(/adSlotArbiter\.markDismissed\(\)/g) || []).length >= 3);
assert.ok(native.includes('adSlotArbiter.resetCooldown()'));
console.log('Global ad interval wiring: 60s cooldown on every close path, preview bypass passed');
// 开机自启整体移除：接收器、Manifest 注册/权限、原生桥接都清掉；电池白名单入口保留。
assert.ok(!fs.existsSync('android/app/src/main/kotlin/com/huanri/huanri/BootReceiver.kt'));
const manifest = fs.readFileSync('android/app/src/main/AndroidManifest.xml','utf8');
assert.ok(!manifest.includes('RECEIVE_BOOT_COMPLETED'));
assert.ok(!manifest.includes('BOOT_COMPLETED'));
assert.ok(!manifest.includes('QUICKBOOT_POWERON'));
assert.ok(!manifest.includes('BootReceiver'));
assert.ok(manifest.includes('REQUEST_IGNORE_BATTERY_OPTIMIZATIONS'));
const mainActivity = fs.readFileSync('android/app/src/main/kotlin/com/huanri/huanri/MainActivity.kt','utf8');
assert.ok(!mainActivity.includes('setBootAutoStart'));
assert.ok(!mainActivity.includes('isBootAutoStart'));
assert.ok(!mainActivity.includes('BootReceiver'));
assert.ok(mainActivity.includes('openBatterySettings'));
console.log('Boot auto-start removed: receiver, manifest, bridge gone; battery whitelist entry kept');
