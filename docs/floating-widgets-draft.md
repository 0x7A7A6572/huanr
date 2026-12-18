# 悬浮挂件复刻方案（拼多多风格三件套）— 老板 2026-12-17 已拍板方案 B

> 对应工作项 22（2026-12-17）。状态：**老板拍板方案 B（贴近拼多多原文案），已按 B 实现**；数字为示例显示、不做真钱账。
> 参考图：绿色气泡「滑1次 得余额」、浅黄胶囊「余额0.11元 >」、橙色圆「看02:29 / 得8000」。
> 现有实现位置：`ReminderMonitorService.kt` → `showRedPacket()` / `expandRedPacket()` / `refreshRedPacketCard()` / `removeRedPacket()`。
> 实现入口：`showRedPacket(ruleId, bubbleOverride, bubbleStyle)` 里的 `bubbleStyle` 三分支
> （`buildGreenBubble` / `buildPillBubble` / `buildOrangeRoundBubble`），以及 `resolveBubbleStyle(rule)`。

## 0. 先定一个前提（需老板拍板）

拼多多这三个挂件是「**进度数字**」——滑了几次 / 余额多少 / 看多久得多少。我们的 App 没有这些业务数据源。两种可选：

- **方案 A（推荐，纯学习激励）**：保留「滑/余额/倒计时」的**视觉与手感**，把数字换成学习进度：
  - 「滑1次 得余额」→「答1题 得积分」（或「学1条 得积分」）
  - 「余额0.11元 >」→「积分 1.2 >」
  - 「看02:29 得8000」→ 倒计时 = 距离下一条知识弹幕/下一张回忆卡还有多久，或「再看 02:29 免费解锁」的假倒计时
- **方案 B（贴近参考图文案）**：直接保留「滑」「余额」「元」「看」「得8000」字样。**不建议**——真钱/余额语义会让人以为是现金活动，且与原 App「广告变学习」的定位冲突。

后面三种挂件的文案按 **方案 A** 给出，B 只列差异。

## 1. 绿色气泡「滑1次 得余额」+ 底部按钮 + 小红包 + ✕

**做什么**：常驻绿色圆角气泡卡片（参考图 76×71 左右比例），两行标题 + 底部一条深绿圆角按钮（含内嵌小红包图）+ 右上角 ✕ 关闭。

**文案（方案 A）**：
- 标题第一行：`滑1次`（保留滑动动作的钩子）或 `答1题`
- 标题第二行：`得积分`（替代「得余额」）
- 底部按钮：`滑5次得`（点它 = 直接去刷题/开始滑）或 `答5题得`
- 内嵌小红包：复用 `assets/red_packet.png`（已换成 YT 图）

**行为**：
- 点击整块气泡 → 展开现有「知识卡」（等价 `expandRedPacket()`，复用 `redPacketCardHtml`）。
- 点 ✕ → `removeRedPacket()`，本会话不再出现（可加 10 分钟冷却）。
- 拖动：沿用现有拖拽 + 吸边逻辑（`snapRedPacketToEdge`）。
- 数据：滑/答次数取「今日已复习」`reviewedToday` 或本地计数器；0 次时显示「滑0次」也可以，或隐藏数字用「滑1次得」。

**和现有悬浮规则结合**：这个气泡就是现有 `showRedPacket` 收起态的**新外观**，触发条件不变（floating 模式的 delayMin/delayMax/intervalMinutes/dailyLimit 照旧）。不再随机微信 logo（已删），也不再随机「红包图 vs 微信」——只有这一种。

## 2. 浅黄胶囊「余额0.11元 >」

**做什么**：浅黄底（≈#FFF7CC）、橙红字（≈#FF5722）、圆角全圆角，右侧 `>` 箭头，高约 28dp 的胶囊。

**文案（方案 A）**：`积分 0.11 >` 或 `余额 0.11 >`。数字 = 本地积分/已掌握进度（示例性显示即可，不真做账）。

**行为**：
- 点胶囊 → 打开 App 的「我的/学习统计」页（或直接展开知识卡，看老板偏好）。
- 可常驻在气泡旁边，或作为气泡收起后的**第二形态**（点气泡 = 展开卡片，点胶囊 = 看统计）。
- 位置：贴屏幕边缘（与现有吸边一致），不挡输入框。

**和现有悬浮规则结合**：同属 floating 模式，可做成 `showRedPacket` 里的一个子样式开关（`bubbleStyle`：`green` / `pill` / `orange`），由规则配置或随机决定。

## 3. 橙色圆「看02:29 / 得8000」

**做什么**：橙色圆（≈#FF6A00，浅黄边）、左上高光、右上红点徽标；圆内两行：白字倒计时 `看02:29` + 米黄底橙字 `得8000`。

**文案（方案 A）**：`看02:29` 保留（看广告/看知识 2 分 29 秒），`得8000` → `得8积分` 或保留 `得8000`（把积分数字做大更唬人，老板定）。

**倒计时来源**：这是唯一有「时间」语义的挂件。实现上两种：
- **真倒计时**：进入目标 App 后从 02:29 递减（复刻拼多多「再看一会儿」），到 0 时弹一次知识卡。
- **假倒计时**：显示「看02:29」只是引诱，点开即展开知识卡（简单，先做这个）。

**行为**：点击 → 展开知识卡 / 或跳到「看」环节；右上红点 → 小红点提示（可复用 `badge_99.png` 或画一个红点）。

**和现有悬浮规则结合**：仍走 `showRedPacket` 的同一套窗口与规则；作为第三种 `bubbleStyle`。倒计时需要 `handler.postDelayed` 每秒更新文字（已有 `redPacketTuckTask` 这类定时任务可参考）。

## 4. 三种挂件怎么共用一套悬浮逻辑（建议）

- 把「收起态长什么样」抽成一个 `bubbleStyle` 枚举：`green`（默认）/ `pill` / `orangeRound`，在 `showRedPacket` 里按样式构建 `circle` 视图（都是 `FrameLayout` 里放 ImageView/TextView，尺寸沿用 `dp(56)` 圆形或按样式给宽高）。
- 触发/拖拽/吸边/自动收起/展开知识卡/点 ✕ 与现在**完全一致**，不新增规则模式，只改「收起态」的绘制。
- 规则配置里可选加 `bubbleStyle`（浮点模式配置项），不配则默认 `green`；三个样式可在一张规则里随机或固定。
- 现有 `showContent`（气泡文案换真实卡片内容）保留，作为 `green` 气泡里文字的另一种数据源；`pill` 里显示的数字也可从 `reviewedToday`/已掌握数取。

## 5. 已确定的改动（本轮已做，不在等待确认范围）

- 去掉微信 logo：`useBadge` 随机分支删除，只保留 `assets/red_packet.png`（YT 图）。
- 删除 `R.drawable.ic_wechat_logo` 资源（`android/app/src/main/res/drawable/ic_wechat_logo.xml`）。
- `red_packet.png` 已是老板给的 YT 图（132×132）。

## 6. 拍板结论（2026-12-17，老板已确认）

1. 文案走**方案 B**：保留「滑1次 得余额」「滑5次得」「余额0.11元 >」「看02:29」「得8000」原样。数字为示例显示，不做真钱账。
2. 三种挂件**不同时出现**：按 `bubbleStyle`（floating 模式配置项）每次固定一种或随机一种。
3. 「看02:29」按**假倒计时/静态显示**：先做静态文字，不真倒计时；点击圆 → 展开知识卡。右上红点只画一个红点（不显示数字）。
4. 胶囊「>」点击 → 展开知识卡（与「点气泡」同一套 `expandRedPacket`，复用 `redPacketCardHtml`）；暂不跳统计页（App 目前没有独立的「学习统计」页可跳）。
5. 字面按参考图原样，不做微调。三个挂件都只改「收起态外观」，触发条件、拖拽、吸边、自动缩边、5 秒自动缩边、展开知识卡、✕ 关闭冷却等沿用现有 floating 逻辑。

## 7. 实现细节（本轮已改）

### 7.1 bubbleStyle 选项

- Flutter 侧：`lib/domain/models.dart` 的 `TriggerType.floating.defaultConfig` 增加 `bubbleStyle: 'green'`；
  `lib/presentation/screens.dart` 的悬浮配置面板（`_buildNotificationConfig` 里 `isFloating` 分支）给了 4 个 chip：
  绿色气泡（green，默认）/ 余额胶囊（pill）/ 橙色计时球（orangeRound）/ 全部随机（random），写入 `mode.config.bubbleStyle`；
  模式卡片摘要也会显示当前样式。
- Kotlin 侧：`resolveBubbleStyle(rule)` 读 `floating.config.bubbleStyle`（`green`/`pill`/`orangeRound`/`random`），
  `random` 每次弹出随机三选一；未知值或旧数据缺省回退 `green`。
- 测试入口：`runTestAdMode("floating", config)` 把界面上的 config 覆盖到规则再调 `showRedPacket`，所以「立即测试」会按当前选中的样式出挂件。
  另外悬浮配置面板加了「直接看知识卡」按钮（`bridge.expandFloatingCard()` → 原生 `ReminderMonitorService.expandFloatingCard()` → `expandRedPacket()`），
  用于不改真实点击也可验证「点击 → 展开知识卡」。

### 7.2 三种收起态

- **绿色气泡**（`buildGreenBubble`，84×84dp）：白底绿框圆角卡片，两行标题「滑1次」「得余额」（粗体深色），
  底部绿色圆角按钮「滑5次得」+ 内嵌小红包图标（复用 `assets/red_packet.png`，12dp），右上角灰色圆形 ✕。
  点整块气泡 → `expandRedPacket()` 展开现有知识卡（`redPacketCardHtml`）；点 ✕ → `removeRedPacket()`（移除，冷却/计数沿用现有 `lastRedPacketAt` / `redPacketCount`）。
  `showContent`（「直接显示资料」）开启时，标题第一行换成真实卡片内容（最多 2 行，超出省略）。
  ✕ 是气泡内的子 View，`container` 的 `OnTouchListener` 里先做 `isTapOnCloseButton` 命中判断：按在 ✕ 上就不拦，交给 ✕ 自己的点击；其它区域照旧「拖拽 / 轻点展开」。
- **浅黄胶囊**（`buildPillBubble`，122×34dp）：浅黄底（#FFF7CC）+ 浅黄描边、橙红字（#FF5722）「余额0.11元」+ 右侧「>」箭头，全圆角。
  点胶囊 → `expandRedPacket()` 展开知识卡；拖拽/吸边/自动缩边同绿色气泡（吸边按气泡宽度半露屏幕，`redPacketBubbleWidth/Height` 记录尺寸）。
- **橙色圆**（`buildOrangeRoundBubble`，80×80dp）：橙圆（#FF6A00）+ 浅黄边（#FFE08A），左上白色半透明高光，右上红点（#FF3B30）徽标；
  圆内两行：白字「看02:29」+ 米黄底橙字「得8000」。点圆 → `expandRedPacket()` 展开知识卡。「看02:29」静态显示，不做倒计时。

### 7.3 沿用不变

触发条件（delayMin/delayMax/intervalMinutes/dailyLimit）、拖拽换位、松手吸边、5 秒自动缩边、展开/收起知识卡、
刷新一条、收起、关闭、每日计数与间隔（只有展开才计数）。三类挂件只是 `showRedPacket` 里「收起态」的三种外观。
**未实现**：胶囊点击跳统计页（App 无该页面，先做展开知识卡）、橙色圆真倒计时、「看02:29」每秒刷新、红点数字。

### 7.4 验证

- `dart analyze`：No issues found。
- Kotlin 编译：`:app:compileDebugKotlin` 通过（新增代码无告警）。
- `flutter build apk --debug` 等价产物（gradle `:app:assembleDebug`）BUILD SUCCESSFUL，`build/app/outputs/flutter-apk/app-debug.apk` 已更新（本机 flutter.bat 因 Android Studio jbr 目录只剩 `jbr/lib` 无法启动，改用 gradle 直接构建；未动 release）。
- 待老板真机确认：三种样式外观（配色/字号/圆角是否贴近参考图）、✕ 命中区域、胶囊吸边半露位置、点击展开与 ✕ 关闭冷却、5 秒自动缩边后的可见性。
