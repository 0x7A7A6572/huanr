import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app_theme.dart';
import '../data/huanri_store.dart';
import '../domain/models.dart';
import '../services/android_bridge.dart';

import 'assistant_page.dart';
import 'content_pack_page.dart';
import 'markdown_view.dart';
import 'quiz_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({required this.store, super.key});

  final HuanriStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final AndroidBridge bridge = AndroidBridge();
  int selectedTab = 0;
  bool monitoring = false;
  int messageBadge = 99;
  Timer? badgeTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshMonitoring();
    // 消息角标：随机时机重新冒出来，数量随机
    badgeTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted || messageBadge > 0 || selectedTab == 2) return;
      if (math.Random().nextDouble() > 0.4) return;
      setState(() => messageBadge = 1 + math.Random().nextInt(120));
    });
  }

  @override
  void dispose() {
    badgeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshMonitoring();
  }

  Future<void> _refreshMonitoring() async {
    final bool value = await bridge.isMonitoring();
    if (!mounted) return;
    setState(() => monitoring = value);
  }

  Future<void> _toggleService() async {
    if (monitoring) {
      await bridge.stopMonitoring();
    } else {
      final bool overlay = await bridge.hasOverlayPermission();
      if (!overlay) {
        await bridge.openOverlaySettings();
        return;
      }
      final bool notification = await bridge.hasNotificationPermission();
      if (!notification) {
        await bridge.requestNotificationPermission();
        return;
      }
      final bool usage = await bridge.hasUsageAccess();
      final bool accessibility = await bridge.hasAccessibilityServiceEnabled();
      if (!usage && !accessibility) {
        await bridge.openUsageSettings();
        return;
      }
      final String? issue = widget.store.monitorReadinessIssue;
      if (issue != null) {
        if (mounted) showInfo(context, '还差一点准备', issue);
        return;
      }
      await widget.store.startMonitoring();
    }
    await _refreshMonitoring();
  }

  @override
  Widget build(BuildContext context) {
    // 视频 tab 是暗色沉浸式，状态栏要求浅色图标
    final bool dark = selectedTab == 1;
    final List<Widget> pages = <Widget>[
      StudyPage(store: widget.store),
      QuizPage(store: widget.store),
      AssistantPage(store: widget.store),
      ProfilePage(store: widget.store),
    ];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark
          ? SystemUiOverlayStyle.light.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: const Color(0xFF0E1116),
            )
          : SystemUiOverlayStyle.dark.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.white,
            ),
      child: Scaffold(
        // 视频 tab 沉浸式：状态栏区域也用深色，避免白条
        backgroundColor: dark ? const Color(0xFF0E1116) : canvas,
        body: SafeArea(bottom: false, child: pages[selectedTab]),
        bottomNavigationBar: _buildAdTabBar(dark: dark),
      ),
    );
  }

  /// 广告式底部导航：首页 / 视频 /（中间悬浮开关）/ 消息 / 我的
  Widget _buildAdTabBar({bool dark = false}) {
    final Color barColor = dark ? const Color(0xFF0E1116) : Colors.white;
    final Color normalColor = dark ? const Color(0xFF8B93A1) : muted;
    final Color activeColor = dark ? const Color(0xFF6FD6C8) : brand;
    return Container(
      decoration: BoxDecoration(
        color: barColor,
        boxShadow: <BoxShadow>[
          BoxShadow(
              color: dark ? const Color(0x33000000) : const Color(0x11000000),
              blurRadius: 12,
              offset: const Offset(0, -2)),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Row(children: <Widget>[
                _tabItem(0, Icons.home_rounded, '首页',
                    normalColor: normalColor, activeColor: activeColor),
                _tabItem(1, Icons.play_circle_outline_rounded, '视频',
                    normalColor: normalColor, activeColor: activeColor),
                const SizedBox(width: 72),
                _tabItem(2, Icons.chat_bubble_outline_rounded, '消息',
                    showBadge: true,
                    normalColor: normalColor,
                    activeColor: activeColor),
                _tabItem(3, Icons.person_outline_rounded, '我的',
                    normalColor: normalColor, activeColor: activeColor),
              ]),
              Positioned(
                // 视频（暗色）时中间按钮回归普通 tab 位置与样式
                top: dark ? 8 : -22,
                left: 0,
                right: 0,
                child: Center(child: _serviceButton(dark: dark)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabItem(int index, IconData icon, String label,
      {bool showBadge = false,
      required Color normalColor,
      required Color activeColor}) {
    final bool active = selectedTab == index;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() {
          selectedTab = index;
          // 进入消息 tab 后角标消失
          if (index == 2) messageBadge = 0;
        }),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Stack(clipBehavior: Clip.none, children: <Widget>[
              Icon(icon, size: 23, color: active ? activeColor : normalColor),
              if (showBadge && messageBadge > 0)
                Positioned(
                  right: -18,
                  top: -8,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF3B30),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                        messageBadge > 99 ? '99+' : '$messageBadge',
                        style: const TextStyle(
                            fontSize: 10,
                            height: 1.1,
                            color: Colors.white,
                            fontWeight: FontWeight.w600)),
                  ),
                ),
            ]),
            const SizedBox(height: 3),
            Text(label,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    color: active ? activeColor : normalColor)),
          ],
        ),
      ),
    );
  }

  Widget _serviceButton({bool dark = false}) {
    final double size = dark ? 40 : 56;
    return GestureDetector(
      onTap: _toggleService,
      child: Column(
        children: <Widget>[
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              gradient: dark
                  ? null
                  : const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[Color(0xFF6FD6C8), Color(0xFF34877F)],
                    ),
              color: dark ? const Color(0xFF1B2228) : null,
              shape: BoxShape.circle,
              boxShadow: dark
                  ? null
                  : const <BoxShadow>[
                      BoxShadow(
                          color: Color(0x5534C7B5),
                          blurRadius: 14,
                          offset: Offset(0, 6)),
                    ],
              border: Border.all(
                  color: dark ? const Color(0xFF2A343C) : Colors.white,
                  width: dark ? 1 : 3),
            ),
            child: Icon(
                monitoring ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: dark ? const Color(0xFF6FD6C8) : Colors.white,
                size: dark ? 21 : 28),
          ),
          const SizedBox(height: 2),
          Text(monitoring ? '暂停' : '开始',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: dark ? FontWeight.w400 : FontWeight.w500,
                  color: dark ? const Color(0xFF8B93A1) : brand)),
        ],
      ),
    );
  }
}

/// 首页广告位 Banner：轮播随机知识卡片，每 4 秒自动切换。
class _KnowledgeBanner extends StatefulWidget {
  const _KnowledgeBanner({required this.store});

  final HuanriStore store;

  @override
  State<_KnowledgeBanner> createState() => _KnowledgeBannerState();
}

class _KnowledgeBannerState extends State<_KnowledgeBanner> {
  static const int _count = 5;
  static const List<List<Color>> _gradients = <List<Color>>[
    <Color>[Color(0xFF7C5CFF), Color(0xFFFF6B9D)],
    <Color>[Color(0xFF34C7B5), Color(0xFF2E7DFF)],
    <Color>[Color(0xFFFF9A3C), Color(0xFFFF5E62)],
    <Color>[Color(0xFF8E7CFF), Color(0xFF34C7B5)],
    <Color>[Color(0xFFFF5E9C), Color(0xFFFFB347)],
  ];

  final PageController controller = PageController();
  Timer? timer;
  int index = 0;
  List<StudyCard> cards = <StudyCard>[];

  @override
  void initState() {
    super.initState();
    _pickCards();
    timer = Timer.periodic(const Duration(seconds: 4), (_) => _next());
  }

  void _pickCards() {
    final List<StudyCard> all = widget.store.cards;
    if (all.isEmpty) return;
    final math.Random random = math.Random();
    cards = List<StudyCard>.generate(
      math.min(_count, all.length),
      (_) => all[random.nextInt(all.length)],
    );
  }

  void _next() {
    if (!mounted || cards.isEmpty || !controller.hasClients) return;
    final int next = (index + 1) % cards.length;
    controller.animateToPage(next,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    timer?.cancel();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (cards.isEmpty) {
      return Container(
        height: 124,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFF7C5CFF), Color(0xFFFF6B9D)],
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Text('资料库还是空的，先导入一点知识吧',
            style: TextStyle(fontSize: 13, color: Colors.white)),
      );
    }
    return SizedBox(
      height: 124,
      child: Stack(children: <Widget>[
        PageView.builder(
          controller: controller,
          onPageChanged: (int value) => setState(() => index = value),
          itemCount: cards.length,
          itemBuilder: (BuildContext context, int i) => _card(cards[i], i),
        ),
        Positioned(
          bottom: 8,
          left: 0,
          right: 0,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              for (int i = 0; i < cards.length; i++)
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  width: i == index ? 12 : 5,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white
                        .withValues(alpha: i == index ? 0.9 : 0.45),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _card(StudyCard card, int i) {
    final List<Color> gradient = _gradients[i % _gradients.length];
    final String front = stripMarkdown(card.front);
    final String title =
        front.length > 18 ? '${front.substring(0, 18)}…' : front;
    final String back = stripMarkdown(card.back);
    final String subtitle = card.type == StudyCardType.flip && back.isNotEmpty
        ? (back.length > 22 ? '${back.substring(0, 22)}…' : back)
        : '点击查看这张知识卡';
    return GestureDetector(
      onTap: () => _open(card),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradient,
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Stack(children: <Widget>[
          Positioned(
            right: -20,
            top: -20,
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Positioned(
            right: 18,
            bottom: 14,
            child: Icon(Icons.auto_awesome_rounded,
                size: 44, color: Colors.white.withValues(alpha: 0.82)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 76, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Text('知识卡片',
                      style: TextStyle(fontSize: 10, color: Colors.white)),
                ),
                const SizedBox(height: 7),
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: Colors.white)),
                const SizedBox(height: 3),
                Text(subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, color: Color(0xE6FFFFFF))),
              ],
            ),
          ),
        ]),
      ),
    );
  }

  void _open(StudyCard card) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) => _CardViewerSheet(
        card: card,
        store: widget.store,
      ),
    );
  }
}

/// Banner 点击后的卡片查看器：正面 + 模糊遮挡的答案（点击揭晓）。
class _CardViewerSheet extends StatefulWidget {
  const _CardViewerSheet({required this.card, required this.store});

  final StudyCard card;
  final HuanriStore store;

  @override
  State<_CardViewerSheet> createState() => _CardViewerSheetState();
}

class _CardViewerSheetState extends State<_CardViewerSheet> {
  bool revealed = false;

  @override
  Widget build(BuildContext context) {
    final StudyCard card = widget.card;
    final String back = card.back.trim();
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.72,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 6),
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                  color: const Color(0xFFE4E7EC),
                  borderRadius: BorderRadius.circular(2)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 12, 0),
            child: Row(children: <Widget>[
              Expanded(
                child: Text(card.typeLabel,
                    style: const TextStyle(
                        fontSize: 12, color: muted)),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded, size: 20, color: muted),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  MarkdownView(card.front,
                      fontSize: 19, bold: true, color: brand),
                  if (back.isNotEmpty) ...<Widget>[
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Divider(height: 1, color: Color(0xFFF0F0F0)),
                    ),
                    _BlurredAnswer(
                      back: card.back,
                      revealed: revealed,
                      fontSize: 17,
                      onReveal: () => setState(() => revealed = true),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
            child: SizedBox(
              height: 46,
              child: FilledButton(
                onPressed: () {
                  if (back.isNotEmpty && !revealed) {
                    setState(() => revealed = true);
                    return;
                  }
                  Navigator.of(context).maybePop();
                  widget.store.markCardHit(card.id);
                },
                child: Text(
                    back.isNotEmpty && !revealed ? '揭晓答案' : '记住了'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 学习主页：开始/暂停提醒服务为主入口，下方保留规则管理列表。
class StudyPage extends StatefulWidget {  const StudyPage({required this.store, super.key});

  final HuanriStore store;

  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> with WidgetsBindingObserver {
  final AndroidBridge bridge = AndroidBridge();
  bool overlayAccess = false;
  bool notificationAccess = false;
  bool usageAccess = false;
  bool accessibilityFallback = false;
  bool monitoring = false;
  bool loaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    final List<bool> values = await Future.wait<bool>(<Future<bool>>[
      bridge.hasOverlayPermission(),
      bridge.hasNotificationPermission(),
      bridge.hasUsageAccess(),
      bridge.hasAccessibilityServiceEnabled(),
      bridge.isMonitoring(),
      bridge.isServiceRunning(),
    ]);
    if (!mounted) return;
    final bool serviceRunning = values[5];
    setState(() {
      overlayAccess = values[0];
      notificationAccess = values[1];
      usageAccess = values[2];
      accessibilityFallback = values[3];
      monitoring = values[4];
      loaded = true;
    });
    // 重装/被系统杀进程后，prefs 仍是开启但服务已停：自动把服务拉起来
    if (monitoring && !serviceRunning) {
      await _restartServiceIfPossible();
    }
  }

  /// 状态显示开启但服务实际没跑时，尝试重新启动服务。
  Future<void> _restartServiceIfPossible() async {
    if (!overlayAccess || widget.store.monitorReadinessIssue != null) return;
    await widget.store.startMonitoring();
    if (!mounted) return;
    final bool running = await bridge.isServiceRunning();
    if (!running && mounted) {
      setState(() => monitoring = false);
    }
  }

  /// 供首页中间悬浮按钮调用：权限不全时引导补权限。
  Future<void> toggleMonitoringFromHome() async {
    if (monitoring) {
      await bridge.stopMonitoring();
    } else if (!overlayAccess) {
      await bridge.openOverlaySettings();
    } else if (!notificationAccess) {
      await bridge.requestNotificationPermission();
      return;
    } else if (!usageAccess && !accessibilityFallback) {
      await bridge.openUsageSettings();
    } else {
      final String? readinessIssue = widget.store.monitorReadinessIssue;
      if (readinessIssue != null) {
        showInfo(context, '还差一点准备', readinessIssue);
        return;
      }
      await widget.store.startMonitoring();
    }
    await _refreshStatus();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (BuildContext context, Widget? child) {
        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('首页',
                      style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          color: ink)),
                  const SizedBox(height: 14),
                  // Banner 广告位：轮播随机知识卡片
                  _KnowledgeBanner(store: widget.store),
                  const SizedBox(height: 12),
                  // 服务状态由底部中间按钮体现，这里不再重复展示状态卡
                  // 资料库入口（从底部 tab 收到首页菜单，带红点）
                  Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                              builder: (BuildContext context) => Scaffold(
                                    backgroundColor: canvas,
                                    body: SafeArea(
                                      child: CardsPage(
                                          store: widget.store,
                                          showBack: true),
                                    ),
                                  ))),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 14, 16, 14),
                        child: Row(children: <Widget>[
                          Stack(clipBehavior: Clip.none, children: <Widget>[
                            Container(
                              width: 38,
                              height: 38,
                              decoration: const BoxDecoration(
                                  color: softTeal, shape: BoxShape.circle),
                              child: const Icon(Icons.library_books_rounded,
                                  color: primary, size: 20),
                            ),
                            Positioned(
                              right: -1,
                              top: -1,
                              child: Container(
                                width: 9,
                                height: 9,
                                decoration: const BoxDecoration(
                                    color: Color(0xFFFF3B30),
                                    shape: BoxShape.circle),
                              ),
                            ),
                          ]),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Text('资料库',
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: ink)),
                                const SizedBox(height: 2),
                                Text('${widget.store.cards.length} 条资料 · 搜索 / 标签 / 导入',
                                    style: const TextStyle(
                                        fontSize: 12, color: muted)),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              color: muted),
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // 刷题已移到「视频」tab，首页不再重复入口
                  if (widget.store.cards.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(children: <Widget>[
                        const Icon(Icons.local_fire_department_rounded,
                            size: 15, color: brand),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '已掌握 ${widget.store.masteredCount} / ${widget.store.cards.length} 条'
                            ' · 超过 ${(widget.store.masteredCount * 100 / widget.store.cards.length).clamp(0, 99).toStringAsFixed(0)}% 的人',
                            style: const TextStyle(
                                fontSize: 12, color: muted),
                          ),
                        ),
                      ]),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(child: RulesPage(store: widget.store)),
          ],
        );
      },
    );
  }
}

class RulesPage extends StatelessWidget {
  const RulesPage({required this.store, super.key});

  final HuanriStore store;

  Future<void> _editRule(BuildContext context, [StudyRule? rule]) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (BuildContext context) =>
          RuleFormPage(store: store, original: rule),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (BuildContext context, Widget? child) {
        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 16, 12),
              child: Row(
                children: <Widget>[
                  const Expanded(
                      child: Text('规则',
                          style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              color: ink))),
                  IconButton.filledTonal(
                    onPressed: () => _editRule(context),
                    icon: const Icon(Icons.add_rounded),
                    style: IconButton.styleFrom(
                        backgroundColor: softTeal, foregroundColor: primary),
                  ),
                ],
              ),
            ),
            Expanded(
              child: store.rules.isEmpty
                  ? EmptyState(
                      icon: Icons.notifications_none_rounded,
                      title: '还没有规则',
                      subtitle: '给常用 App 加一条轻提醒吧',
                      actionLabel: '新建规则',
                      onPressed: () => _editRule(context),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                      itemCount: store.rules.length + 1,
                      separatorBuilder: (BuildContext context, int index) =>
                          const SizedBox(height: 12),
                      itemBuilder: (BuildContext context, int index) {
                        if (index == 0) {
                          return const Padding(
                            padding: EdgeInsets.only(bottom: 2),
                            child: Text('让打开 App 的瞬间，多一次轻松回忆。',
                                style: TextStyle(color: muted, fontSize: 13)),
                          );
                        }
                        final StudyRule rule = store.rules[index - 1];
                        return Dismissible(
                          key: ValueKey<int>(rule.id),
                          direction: DismissDirection.endToStart,
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 22),
                            decoration: BoxDecoration(
                                color: const Color(0xFFF2E8E5),
                                borderRadius: BorderRadius.circular(16)),
                            child: const Icon(Icons.delete_outline_rounded,
                                color: Color(0xFF9A5743)),
                          ),
                          // 滑动只做「露出删除」的提示，松手后弹确认，点删除才真删
                          confirmDismiss: (DismissDirection direction) async {
                            final bool? confirmed = await showDialog<bool>(
                              context: context,
                              builder: (BuildContext dialogContext) => AlertDialog(
                                title: const Text('删除这条规则？'),
                                content: Text('「${rule.appName}」的提醒规则将被删除。'),
                                actions: <Widget>[
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialogContext, false),
                                    child: const Text('取消'),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(dialogContext, true),
                                    child: const Text('删除'),
                                  ),
                                ],
                              ),
                            );
                            return confirmed ?? false;
                          },
                          onDismissed: (DismissDirection direction) async =>
                              store.removeRule(rule),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => _editRule(context, rule),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      InstalledApplicationIcon(
                                        packageName: rule.packageName,
                                        fallbackIcon: rule.appIcon,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                            Text(
                                                rule.effectivePackages.length > 1
                                                    ? '${rule.appName} 等${rule.effectivePackages.length}个应用'
                                                    : rule.appName,
                                                style: const TextStyle(
                                                    fontSize: 16,
                                                    fontWeight: FontWeight.w600,
                                                    color: ink)),
                                            const SizedBox(height: 4),
                                            Text(rule.triggerLabel,
                                                style: const TextStyle(
                                                    fontSize: 12,
                                                    color: muted)),
                                          ],
                                        ),
                                      ),
                                      Pill(label: rule.closeLabel),
                                    ],
                                  ),
                                  const Padding(
                                      padding:
                                          EdgeInsets.symmetric(vertical: 12),
                                      child: Divider(
                                          height: 1, color: Color(0xFFF0F0F0))),
                                  Row(
                                    children: <Widget>[
                                      const Icon(Icons.auto_awesome_outlined,
                                          size: 15, color: brand),
                                      const SizedBox(width: 6),
                                      Expanded(
                                          child: Text(
                                              '提醒内容 · ${rule.sourceLabel}',
                                              style: const TextStyle(
                                                  fontSize: 12, color: muted))),
                                      const Icon(Icons.chevron_right_rounded,
                                          size: 18, color: muted),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class CardsPage extends StatefulWidget {
  const CardsPage({required this.store, this.showBack = false, super.key});

  final HuanriStore store;

  /// 作为独立页面 push 进来时显示返回按钮。
  final bool showBack;

  @override
  State<CardsPage> createState() => _CardsPageState();
}

class _CardsPageState extends State<CardsPage> {
  final Set<int> selectedCardIds = <int>{};
  final TextEditingController searchController = TextEditingController();
  String searchQuery = '';
  String? activeTag;
  bool showFilters = false;

  HuanriStore get store => widget.store;

  List<String> get allTags => store.cards
      .map((StudyCard card) => card.tag)
      .where((String tag) => tag.isNotEmpty)
      .toSet()
      .toList()
    ..sort();

  List<StudyCard> get filteredCards {
    final String query = searchQuery.trim().toLowerCase();
    return store.cards.where((StudyCard card) {
      if (activeTag != null && card.tag != activeTag) return false;
      if (query.isEmpty) return true;
      return card.front.toLowerCase().contains(query) ||
          card.back.toLowerCase().contains(query) ||
          card.tag.toLowerCase().contains(query);
    }).toList();
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  Future<void> _deleteSelected() async {
    if (selectedCardIds.isEmpty) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('删除所选卡片？'),
        content: Text('将删除 ${selectedCardIds.length} 张卡片。受影响的固定卡片规则会改为随机抽取。'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await store.removeCards(selectedCardIds);
    if (mounted) setState(selectedCardIds.clear);
  }

  Future<void> _editCard(BuildContext context, [StudyCard? card]) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (BuildContext context) =>
          CardFormPage(store: store, original: card),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (BuildContext context, Widget? child) {
        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 16, 4),
              child: Row(
                children: <Widget>[
                  if (widget.showBack)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back_rounded, color: ink),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        iconSize: 22,
                      ),
                    ),
                  Expanded(
                      child: Text(
                          selectedCardIds.isEmpty
                              ? '资料库'
                              : '已选 ${selectedCardIds.length} 张',
                          style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              color: ink))),
                  if (selectedCardIds.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(selectedCardIds.clear),
                      child: const Text('取消'),
                    )
                  else ...<Widget>[
                    TextButton.icon(
                      onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                              builder: (BuildContext context) =>
                                  ContentPackPage(store: store))),
                      icon: const Icon(Icons.inventory_2_outlined, size: 18),
                      label: const Text('资料包'),
                      style: TextButton.styleFrom(foregroundColor: primary),
                    ),
                    TextButton.icon(
                      onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                              builder: (BuildContext context) =>
                                  BatchImportPage(store: store))),
                      icon: const Icon(Icons.upload_file_rounded, size: 18),
                      label: const Text('导入'),
                      style: TextButton.styleFrom(foregroundColor: primary),
                    ),
                    IconButton.filledTonal(
                      onPressed: () => _editCard(context),
                      icon: const Icon(Icons.add_rounded),
                      style: IconButton.styleFrom(
                          backgroundColor: softTeal, foregroundColor: primary),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: const BorderRadius.all(Radius.circular(38.0)),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                        color: Colors.grey.withValues(alpha: 0.2),
                        offset: const Offset(0, 2),
                        blurRadius: 8.0),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 8),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.search_rounded,
                          size: 22, color: muted),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: searchController,
                          onChanged: (String value) =>
                              setState(() => searchQuery = value),
                          style: const TextStyle(
                              fontFamily: 'WorkSans', fontSize: 16),
                          decoration: const InputDecoration(
                            hintText: '搜索内容或标签',
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            isDense: true,
                            contentPadding:
                                EdgeInsets.symmetric(vertical: 16),
                          ),
                        ),
                      ),
                      if (searchQuery.isNotEmpty)
                        IconButton(
                          icon: const Icon(Icons.close_rounded,
                              size: 20, color: muted),
                          onPressed: () {
                            searchController.clear();
                            setState(() => searchQuery = '');
                          },
                        )
                      else
                        Container(
                          decoration: BoxDecoration(
                            color: primary,
                            borderRadius: const BorderRadius.all(
                                Radius.circular(38.0)),
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                  color: Colors.grey.withValues(alpha: 0.4),
                                  offset: const Offset(0, 2),
                                  blurRadius: 8.0),
                            ],
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: const BorderRadius.all(
                                  Radius.circular(38.0)),
                              onTap: () => setState(
                                  () => showFilters = !showFilters),
                              child: const Padding(
                                padding: EdgeInsets.all(14.0),
                                child: Icon(Icons.search_rounded,
                                    size: 20, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // 模板筛选行：'N 条资料' + '筛选' + sort 图标（点按展开标签行）
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Text(
                        selectedCardIds.isEmpty
                            ? '${store.cards.length} 条资料 · 今日已复习 ${store.reviewedToday} 条'
                            : '${filteredCards.length} / ${store.cards.length} 条资料',
                        style: const TextStyle(fontWeight: FontWeight.w100, fontSize: 16, color: ink),
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius:
                          const BorderRadius.all(Radius.circular(4.0)),
                      onTap: () => setState(() => showFilters = !showFilters),
                      child: const Padding(
                        padding: EdgeInsets.only(left: 8),
                        child: Row(
                          children: <Widget>[
                            Text('筛选',
                                style: TextStyle(
                                    fontWeight: FontWeight.w100,
                                    fontSize: 16,
                                    color: ink)),
                            Padding(
                              padding: EdgeInsets.all(8.0),
                              child: Icon(Icons.sort,
                                  color: primary, size: 22),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (showFilters && allTags.isNotEmpty)
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: const Text('全部'),
                        selected: activeTag == null,
                        onSelected: (bool selected) =>
                            setState(() => activeTag = null),
                        labelStyle: TextStyle(
                            fontFamily: 'WorkSans',
                            fontSize: 12,
                            color:
                                activeTag == null ? Colors.white : muted),
                        selectedColor: primary,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    ...allTags.map<Widget>((String tag) {
                      final bool selected = activeTag == tag;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(tag),
                          selected: selected,
                          onSelected: (bool value) => setState(
                              () => activeTag = selected ? null : tag),
                          labelStyle: TextStyle(
                              fontFamily: 'WorkSans',
                              fontSize: 12,
                              color: selected ? Colors.white : muted),
                          selectedColor: primary,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                        ),
                      );
                    }),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            Expanded(
              child: store.cards.isEmpty
                  ? EmptyState(
                      icon: Icons.library_books_outlined,
                      title: '资料库还是空的',
                      subtitle: '先加一条资料试试，把碎片时间留给自己',
                      actionLabel: '新建资料',
                      onPressed: () => _editCard(context),
                    )
                  : Builder(builder: (BuildContext context) {
                      final List<StudyCard> cards = filteredCards;
                      if (cards.isEmpty) {
                        return const Center(
                          child: Padding(
                            padding: EdgeInsets.all(32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(Icons.search_off_rounded,
                                    size: 40, color: muted),
                                SizedBox(height: 12),
                                Text('没有匹配的资料',
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: ink)),
                                SizedBox(height: 6),
                                Text('换个关键词或标签试试',
                                    style: TextStyle(
                                        fontSize: 13, color: muted)),
                              ],
                            ),
                          ),
                        );
                      }
                      return ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                        itemCount: cards.length,
                        separatorBuilder: (BuildContext context, int index) =>
                            const SizedBox(height: 12),
                        itemBuilder: (BuildContext context, int index) {
                          final StudyCard card = cards[index];
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: const BorderRadius.all(
                                  Radius.circular(16.0)),
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                    color: Colors.grey.withValues(alpha: 0.2),
                                    offset: const Offset(0, 2),
                                    blurRadius: 8.0),
                              ],
                            ),
                            child: InkWell(
                              borderRadius: const BorderRadius.all(
                                  Radius.circular(16.0)),
                              onTap: () {
                                if (selectedCardIds.isNotEmpty) {
                                  setState(() {
                                    if (!selectedCardIds.add(card.id)) {
                                      selectedCardIds.remove(card.id);
                                    }
                                  });
                                } else {
                                  _editCard(context, card);
                                }
                              },
                              onLongPress: () => setState(() {
                                selectedCardIds.add(card.id);
                              }),
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    // 标签行：分类 pill + 类型 pill + 多选圈
                                    Row(children: <Widget>[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: softTeal,
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          card.tag.isEmpty
                                              ? '未分类'
                                              : card.tag,
                                          style: const TextStyle(
                                              fontFamily: 'WorkSans',
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                              color: brand),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Icon(
                                        card.type == StudyCardType.knowledge
                                            ? Icons.lightbulb_outline_rounded
                                            : card.type == StudyCardType.task
                                                ? Icons.checklist_rounded
                                                : Icons.flip_rounded,
                                        size: 16,
                                        color: muted,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(card.typeLabel,
                                          style: const TextStyle(
                                              fontSize: 12, color: muted)),
                                      const Spacer(),
                                      if (selectedCardIds.isNotEmpty)
                                        Icon(
                                          selectedCardIds.contains(card.id)
                                              ? Icons.check_circle_rounded
                                              : Icons.radio_button_unchecked,
                                          color: selectedCardIds
                                                  .contains(card.id)
                                              ? primary
                                              : muted,
                                          size: 22,
                                        ),
                                    ]),
                                    const SizedBox(height: 12),
                                    MarkdownView(card.front,
                                        fontSize: 16, maxLines: 3),
                                    if (card.type == StudyCardType.flip &&
                                        card.back.isNotEmpty) ...<Widget>[
                                      const SizedBox(height: 6),
                                      MarkdownView(card.back,
                                          fontSize: 14,
                                          color: muted,
                                          maxLines: 2),
                                    ],
                                    const SizedBox(height: 14),
                                    Row(children: <Widget>[
                                      Icon(Icons.link_rounded,
                                          size: 15,
                                          color: muted
                                              .withValues(alpha: 0.8)),
                                      const SizedBox(width: 5),
                                      Text(
                                          '被 ${store.referenceCountFor(card)} 条规则引用',
                                          style: TextStyle(
                                              fontSize: 13,
                                              color: muted.withValues(
                                                  alpha: 0.8))),
                                    ]),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    );
                    }),
            ),
            if (selectedCardIds.isNotEmpty)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(children: <Widget>[
                    TextButton(
                      onPressed: () => setState(() {
                        if (selectedCardIds.length == store.cards.length) {
                          selectedCardIds.clear();
                        } else {
                          selectedCardIds
                            ..clear()
                            ..addAll(
                                store.cards.map((StudyCard card) => card.id));
                        }
                      }),
                      child: Text(selectedCardIds.length == store.cards.length
                          ? '取消全选'
                          : '全选'),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: _deleteSelected,
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: Text('删除所选 (${selectedCardIds.length})'),
                    ),
                  ]),
                ),
              ),
          ],
        );
      },
    );
  }
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({required this.store, super.key});

  final HuanriStore store;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> with WidgetsBindingObserver {
  final AndroidBridge bridge = AndroidBridge();
  bool usageAccess = false;
  bool accessibilityFallback = false;
  bool overlayAccess = false;
  bool notificationAccess = false;
  bool batteryExemption = false;
  bool bootAutoStart = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    final List<bool> values = await Future.wait<bool>(<Future<bool>>[
      bridge.hasUsageAccess(),
      bridge.hasAccessibilityServiceEnabled(),
      bridge.hasOverlayPermission(),
      bridge.hasNotificationPermission(),
      bridge.isIgnoringBatteryOptimizations(),
      bridge.isBootAutoStart(),
    ]);
    if (!mounted) return;
    setState(() {
      usageAccess = values[0];
      accessibilityFallback = values[1];
      overlayAccess = values[2];
      notificationAccess = values[3];
      batteryExemption = values[4];
      bootAutoStart = values[5];
    });
  }

  Future<void> _openPermission(Future<void> Function() openSettings) async {
    await openSettings();
  }

  Future<void> _pickQuietHour({required bool isStart}) async {
    final int current = isStart
        ? widget.store.quietStartHour
        : widget.store.quietEndHour;
    final int? picked = await showDialog<int>(
      context: context,
      builder: (BuildContext context) => SimpleDialog(
        title: Text(isStart ? '免打扰开始时间' : '免打扰结束时间'),
        children: <Widget>[
          for (int hour = 0; hour < 24; hour++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, hour),
              child: Text('$hour:00',
                  style: TextStyle(
                      fontSize: 15,
                      color: hour == current ? primary : ink,
                      fontWeight:
                          hour == current ? FontWeight.w600 : FontWeight.w400)),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await widget.store.setQuietHours(
        startHour: isStart ? picked : null,
        endHour: isStart ? null : picked);
  }

  Future<void> _enableAccessibilityFallback() async {
    if (accessibilityFallback) {
      await bridge.openAccessibilitySettings();
      return;
    }
    final bool? consent = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('启用无障碍备用触发'),
        content: const Text(
          '启用后，广告学习法会接收 Android 的窗口切换事件，并只读取事件中的应用包名，用来判断是否打开了你配置的目标 App、计算其前台时长。不会读取屏幕文字或输入内容，也不会代你点击。信息只在本机处理，不会上传。你可以随时在系统设置中关闭此服务。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('同意并继续'),
          ),
        ],
      ),
    );
    if (consent == true) await bridge.openAccessibilitySettings();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (BuildContext context, Widget? child) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
          children: <Widget>[
            const Text('我的',
                style: TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w700, color: ink)),
            const SizedBox(height: 18),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: <Widget>[
                    Container(
                        width: 46,
                        height: 46,
                        decoration: const BoxDecoration(
                            color: softTeal, shape: BoxShape.circle),
                        child: const Icon(Icons.wb_sunny_outlined,
                            color: primary)),
                    const SizedBox(width: 14),
                    Expanded(
                        child: Text(
                            '今日已复习 ${widget.store.reviewedToday} 张\n连续 ${widget.store.streakDays} 天，保持轻松节奏',
                            style: const TextStyle(
                                fontSize: 14, height: 1.65, color: ink))),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            const SectionTitle('免打扰'),
            const SizedBox(height: 10),
            Card(
              child: Column(children: <Widget>[
                SwitchListTile(
                  value: widget.store.quietHoursEnabled,
                  onChanged: (bool value) =>
                      widget.store.setQuietHours(enabled: value),
                  title: const Text('开启免打扰时段',
                      style: TextStyle(fontSize: 14, color: ink)),
                  subtitle: const Text('该时段内不弹任何广告，也不推送通知',
                      style: TextStyle(fontSize: 12, color: muted)),
                  activeThumbColor: primary,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                ),
                const Divider(height: 1, indent: 16),
                ListTile(
                  dense: true,
                  enabled: widget.store.quietHoursEnabled,
                  title: const Text('开始时间',
                      style: TextStyle(fontSize: 14, color: ink)),
                  trailing: Text('${widget.store.quietStartHour}:00',
                      style: const TextStyle(fontSize: 14, color: primary)),
                  onTap: widget.store.quietHoursEnabled
                      ? () => _pickQuietHour(isStart: true)
                      : null,
                ),
                ListTile(
                  dense: true,
                  enabled: widget.store.quietHoursEnabled,
                  title: const Text('结束时间',
                      style: TextStyle(fontSize: 14, color: ink)),
                  trailing: Text('${widget.store.quietEndHour}:00',
                      style: const TextStyle(fontSize: 14, color: primary)),
                  onTap: widget.store.quietHoursEnabled
                      ? () => _pickQuietHour(isStart: false)
                      : null,
                ),
              ]),
            ),
            const SizedBox(height: 24),
            const SectionTitle('启动'),
            const SizedBox(height: 10),
            Card(
              child: SwitchListTile(
                value: bootAutoStart,
                onChanged: (bool value) async {
                  await bridge.setBootAutoStart(value);
                  if (mounted) setState(() => bootAutoStart = value);
                },
                title: const Text('开机自动启动',
                    style: TextStyle(fontSize: 14, color: ink)),
                subtitle: const Text('重启手机后自动恢复监控服务，无需再手动开启',
                    style: TextStyle(fontSize: 12, color: muted)),
                activeThumbColor: primary,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              ),
            ),
            const SizedBox(height: 24),
            const SectionTitle('权限状态'),
            const SizedBox(height: 10),
            Card(
              child: Column(children: <Widget>[
                PermissionRow(
                    icon: Icons.query_stats_rounded,
                    label: '使用情况访问权限',
                    enabled: usageAccess,
                    onPressed: () => _openPermission(bridge.openUsageSettings)),
                const Divider(height: 1, indent: 54),
                PermissionRow(
                    icon: Icons.accessibility_new_rounded,
                    label: '无障碍备用触发',
                    enabled: accessibilityFallback,
                    statusLabel: accessibilityFallback ? '已开启' : '去启用',
                    onPressed: _enableAccessibilityFallback),
                const Divider(height: 1, indent: 54),
                PermissionRow(
                    icon: Icons.layers_outlined,
                    label: '悬浮窗权限',
                    enabled: overlayAccess,
                    onPressed: () =>
                        _openPermission(bridge.openOverlaySettings)),
                const Divider(height: 1, indent: 54),
                PermissionRow(
                    icon: Icons.notifications_none_rounded,
                    label: '提醒通知权限',
                    enabled: notificationAccess,
                    onPressed: () => bridge.requestNotificationPermission()),
                const Divider(height: 1, indent: 54),
                PermissionRow(
                    icon: Icons.bolt_outlined,
                    label: '自启动权限',
                    enabled: false,
                    statusLabel: '查看说明',
                    onPressed: () => showInfo(context, '自启动权限',
                        '部分 Android 厂商会在电池或应用管理中提供自启动设置。请允许“广告学习法”在后台运行。')),
                const Divider(height: 1, indent: 54),
                PermissionRow(
                    icon: Icons.battery_saver_outlined,
                    label: '电池优化白名单',
                    enabled: batteryExemption,
                    onPressed: () =>
                        _openPermission(bridge.openBatterySettings)),
              ]),
            ),
            const SizedBox(height: 18),
            const SectionTitle('更多'),
            const SizedBox(height: 10),
            Card(
              child: Column(children: <Widget>[
                ListTile(
                    leading:
                        const Icon(Icons.info_outline_rounded, color: muted),
                    title: const Text('关于广告学习法'),
                    trailing:
                        const Icon(Icons.chevron_right_rounded, color: muted),
                    onTap: () => showInfo(context, '广告学习法',
                        '把广告抓注意力的手法用在学习上：你打开 App 的那一刻，就是学习的一刻。')),
                const Divider(height: 1, indent: 54),
                ListTile(
                    leading: const Icon(Icons.feedback_outlined, color: muted),
                    title: const Text('意见反馈'),
                    trailing:
                        const Icon(Icons.chevron_right_rounded, color: muted),
                    onTap: () => showInfo(context, '意见反馈', '反馈入口将在后续版本接入。')),
              ]),
            ),
          ],
        );
      },
    );
  }
}

class RuleFormPage extends StatefulWidget {
  const RuleFormPage({required this.store, this.original, super.key});

  final HuanriStore store;
  final StudyRule? original;

  @override
  State<RuleFormPage> createState() => _RuleFormPageState();
}

class _RuleFormPageState extends State<RuleFormPage> {
  final AndroidBridge bridge = AndroidBridge();
  List<InstalledApplication> installedApps = <InstalledApplication>[];
  String? appLoadError;
  bool loadingApps = false;
  List<String> get availableCollections {
    final List<String> tags = widget.store.cards
        .map<String>((StudyCard card) => card.tag)
        .where((String tag) => tag.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final bool hasUntagged =
        widget.store.cards.any((StudyCard card) => card.tag.isEmpty);
    return <String>[
      ...tags.map<String>((String tag) => '$tag集'),
      if (hasUntagged) '未分类',
      '全部卡片',
    ];
  }

  late String appName;
  late String appPackageName;
  late List<String> appPackageNames;
  late List<String> appDisplayNames;
  late List<RuleMode> modes;
  late ContentSource source;
  late CloseType closeType;
  late int seconds;
  late String collectionName;
  late List<String> selectedCollections;
  late int? fixedCardId;

  @override
  void initState() {
    super.initState();
    final StudyRule? rule = widget.original;
    appName = rule?.appName ?? '选择提醒 App';
    appPackageName = rule?.packageName ?? '';
    appPackageNames = rule?.effectivePackages ??
        (appPackageName.isEmpty ? <String>[] : <String>[appPackageName]);
    appDisplayNames = (rule?.appNames.isEmpty ?? true)
        ? <String>[appName]
        : List<String>.of(rule!.appNames);
    modes = rule == null
        ? <RuleMode>[RuleMode(type: TriggerType.onOpen)]
        : List<RuleMode>.of(rule.modes);
    source = rule?.source ?? ContentSource.random;
    closeType = rule?.closeType ?? CloseType.manual;
    seconds = rule?.seconds ?? 15;
    final String firstTag = widget.store.cards
        .map<String>((StudyCard card) => card.tag)
        .firstWhere((String tag) => tag.isNotEmpty, orElse: () => '');
    collectionName =
        rule?.collectionName ?? (firstTag.isEmpty ? '全部卡片' : '$firstTag集');
    selectedCollections = List<String>.of(rule?.effectiveCollections ??
        <String>[collectionName]);
    fixedCardId = rule?.fixedCardId;
    // 应用列表改为懒加载：进入编辑页不再预拉取（会卡顿），
    // 只在用户点「选择」时加载，并全局缓存供下次秒开。
  }

  void _toggleMode(TriggerType type) {
    setState(() {
      final int index =
          modes.indexWhere((RuleMode mode) => mode.type == type);
      if (index >= 0) {
        modes.removeAt(index);
      } else {
        modes.add(RuleMode(type: type));
      }
    });
  }

  /// 配置弹层打开时的刷新回调（让弹层里的改动即时反映）。
  VoidCallback? _sheetRefresh;

  void _updateMode(TriggerType type, Map<String, Object?> patch) {
    setState(() {
      final int index =
          modes.indexWhere((RuleMode mode) => mode.type == type);
      if (index < 0) return;
      modes[index] =
          modes[index].withConfig(<String, Object?>{...modes[index].config, ...patch});
    });
    _sheetRefresh?.call();
  }

  /// 模式卡片上的一行摘要（配置不再内联展开）。
  String _modeSummary(RuleMode mode) {
    switch (mode.type) {
      case TriggerType.onOpen:
        final int cooldown = mode.intOf('cooldownSeconds', 60);
        return '冷却 ${cooldown <= 0 ? '不限' : '$cooldown 秒'} · '
            '跳过 ${mode.intOf('skipSeconds', 5)} 秒';
      case TriggerType.afterMinutes:
        final bool continuous = mode.config['usageStyle'] == 'continuous';
        return '使用满 ${mode.intOf('minutes', 30)} 分钟 · '
            '${continuous ? '本次连续' : '今日累计'}';
      case TriggerType.notification:
        final int dailyLimit = mode.intOf('dailyLimit', 8);
        return '首推 ${mode.intOf('delayMinSeconds', 60) ~/ 60}-'
            '${mode.intOf('delayMaxSeconds', 300) ~/ 60} 分钟 · '
            '每 ${mode.intOf('intervalMinutes', 20)} 分钟 · '
            '每天 ${dailyLimit <= 0 ? '不限' : '$dailyLimit 条'}';
      case TriggerType.floating:
        final int dailyLimit = mode.intOf('dailyLimit', 8);
        return '首飘 ${mode.intOf('delayMinSeconds', 60) ~/ 60}-'
            '${mode.intOf('delayMaxSeconds', 300) ~/ 60} 分钟 · '
            '每 ${mode.intOf('intervalMinutes', 20)} 分钟 · '
            '每天 ${dailyLimit <= 0 ? '不限' : '$dailyLimit 个'}';
      case TriggerType.revive:
        return '连续用满 ${mode.intOf('minutes', 60)} 分钟 · '
            '锁定 ${mode.intOf('lockSeconds', 15)} 秒';
      case TriggerType.danmaku:
        final String position = '${mode.config['position'] ?? 'bottom'}';
        final String positionLabel =
            position == 'top' ? '顶部' : (position == 'full' ? '全屏' : '底部');
        return '弹幕 · $positionLabel · '
            '${(mode.config['fontSize'] as num?)?.toInt() ?? 18}sp · '
            '每 ${mode.intOf('intervalMinutes', 10)} 分钟';
    }
  }

  /// 点击模式卡片后弹出的配置面板。
  Future<void> _openModeConfigSheet(TriggerType type) async {
    if (!type.available) {
      showInfo(context, '即将支持', '「${type.label}」正在开发中，先看看其他模式吧。');
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: canvas,
      builder: (BuildContext sheetContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setSheetState) {
          _sheetRefresh = () => setSheetState(() {});
          final List<RuleMode> matched = modes
              .where((RuleMode mode) => mode.type == type)
              .toList(growable: false);
          final RuleMode? mode = matched.isEmpty ? null : matched.first;
          return SafeArea(
            child: ConstrainedBox(
              // 限制配置弹层最大高度，超出的内容在内部滚动
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.82,
              ),
              child: Padding(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).viewInsets.bottom),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                  child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE4E7EC),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(children: <Widget>[
                      Icon(type.icon, size: 22, color: primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(type.label,
                            style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: ink)),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.close_rounded,
                            size: 20, color: muted),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ]),
                    const SizedBox(height: 2),
                    Text(type.description,
                        style: const TextStyle(fontSize: 12, color: muted)),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: mode != null,
                      onChanged: (bool value) {
                        _toggleMode(type);
                        setSheetState(() {});
                      },
                      title: Text(mode != null ? '已启用' : '未启用',
                          style: const TextStyle(fontSize: 14, color: ink)),
                      subtitle: const Text('启用后该模式会参与提醒投放',
                          style: TextStyle(fontSize: 12, color: muted)),
                    ),
                    if (mode != null) ...<Widget>[
                      const Divider(height: 20, color: Color(0xFFE8ECF1)),
                      _buildModeConfig(type, mode),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: FilledButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: const Text('完成'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        },
      ),
    );
    _sheetRefresh = null;
  }

  Widget _buildModeCard(TriggerType type) {
    final List<RuleMode> matched = modes
        .where((RuleMode mode) => mode.type == type)
        .toList(growable: false);
    final RuleMode? mode = matched.isEmpty ? null : matched.first;
    final bool usable = type.available;
    final bool on = mode != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: !usable
              ? const Color(0xFFFAFAFA)
              : (on ? const Color(0xFFF3FAF9) : Colors.white),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: on
                  ? primary
                  : (usable ? const Color(0xFFE3E8F0) : const Color(0xFFEDEFF2)),
              width: on ? 1.4 : 1),
        ),
        child: Column(children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _openModeConfigSheet(type),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: <Widget>[
                Icon(type.icon,
                    size: 20, color: usable ? (on ? primary : muted) : muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(children: <Widget>[
                          Text(type.label,
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: usable
                                      ? (on ? primary : ink)
                                      : muted)),
                          if (!usable) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEDEFF2),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text('开发中',
                                  style: TextStyle(
                                      fontSize: 10, color: muted)),
                            ),
                          ],
                        ]),
                        const SizedBox(height: 2),
                        Text(type.description,
                            style: const TextStyle(
                                fontSize: 12, color: muted)),
                      ]),
                ),
                Icon(
                    on
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked,
                    size: 22,
                    color: on ? primary : muted),
              ]),
            ),
          ),
          if (on && usable)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(children: <Widget>[
                const Icon(Icons.tune_rounded, size: 14, color: muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(_modeSummary(mode),
                      style: const TextStyle(fontSize: 12, color: muted)),
                ),
                const Icon(Icons.chevron_right_rounded,
                    size: 16, color: muted),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _buildModeConfig(TriggerType type, RuleMode mode) {
    final Widget body = switch (type) {
      TriggerType.notification || TriggerType.floating =>
        _buildNotificationConfig(type, mode),
      TriggerType.revive => _buildReviveConfig(mode),
      TriggerType.danmaku => _buildDanmakuConfig(mode),
      _ => _buildBasicModeConfig(type, mode),
    };
    // 「立即测试」放在模式配置里，方便就地验证（绕过延迟与免打扰）
    if (type.available) {
      return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            body,
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _testAd(type.name, mode.config),
                icon: const Icon(Icons.play_circle_outline_rounded, size: 16),
                label: const Text('立即测试'),
                style: TextButton.styleFrom(
                  foregroundColor: primary,
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(fontSize: 13),
                ),
              ),
            ),
          ]);
    }
    return body;
  }

  /// 弹幕广告的配置：触发节奏 + 透明度/字号/速度/位置。
  Widget _buildDanmakuConfig(RuleMode mode) {
    final int opacity = (mode.config['opacity'] as num?)?.toInt() ?? 80;
    final int fontSize = (mode.config['fontSize'] as num?)?.toInt() ?? 18;
    final int speed = (mode.config['speed'] as num?)?.toInt() ?? 2;
    final int count = (mode.config['count'] as num?)?.toInt() ?? 1;
    final String position = '${mode.config['position'] ?? 'bottom'}';
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 2),
          child: Text(text, style: const TextStyle(fontSize: 12, color: muted)),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildNotificationConfig(TriggerType.danmaku, mode),
        const Divider(height: 26, color: Color(0xFFE8ECF1)),
        label('一次显示条数 $count 条'),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          for (final int option in <int>[1, 2, 3, 5, 6])
            ChoiceChip(
              label: Text('$option 条'),
              selected: count == option,
              onSelected: (_) => _updateMode(
                  TriggerType.danmaku, <String, Object?>{'count': option}),
              visualDensity: VisualDensity.compact,
            ),
        ]),
        label('不透明度 $opacity%'),
        Slider(
          value: opacity.toDouble(),
          min: 20,
          max: 100,
          divisions: 8,
          label: '$opacity%',
          onChanged: (double value) => _updateMode(
              TriggerType.danmaku, <String, Object?>{'opacity': value.round()}),
        ),
        label('字号 $fontSize sp'),
        Slider(
          value: fontSize.toDouble(),
          min: 12,
          max: 30,
          divisions: 9,
          label: '$fontSize sp',
          onChanged: (double value) => _updateMode(
              TriggerType.danmaku, <String, Object?>{'fontSize': value.round()}),
        ),
        label('弹幕速度'),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          for (final MapEntry<String, String> entry
              in <String, String>{'1': '慢', '2': '中', '3': '快'}.entries)
            ChoiceChip(
              label: Text(entry.value),
              selected: speed == int.tryParse(entry.key),
              onSelected: (_) => _updateMode(TriggerType.danmaku,
                  <String, Object?>{'speed': int.tryParse(entry.key)}),
              visualDensity: VisualDensity.compact,
            ),
        ]),
        label('显示位置'),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          for (final MapEntry<String, String> entry
              in <String, String>{'full': '全屏', 'top': '顶部', 'bottom': '底部'}
                  .entries)
            ChoiceChip(
              label: Text(entry.value),
              selected: position == entry.key,
              onSelected: (_) => _updateMode(TriggerType.danmaku,
                  <String, Object?>{'position': entry.key}),
              visualDensity: VisualDensity.compact,
            ),
        ]),
      ],
    );
  }

  Widget _buildBasicModeConfig(TriggerType type, RuleMode mode) {
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (type == TriggerType.afterMinutes) ...<Widget>[
            Row(children: <Widget>[
              const Text('使用满',
                  style: TextStyle(fontSize: 13, color: ink)),
              const SizedBox(width: 8),
              SizedBox(
                width: 72,
                child: TextFormField(
                  initialValue: '${mode.minutes}',
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14),
                  decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                          vertical: 8, horizontal: 8)),
                  onChanged: (String value) {
                    final int? parsed = int.tryParse(value.trim());
                    if (parsed != null && parsed > 0) {
                      _updateMode(
                          type, <String, Object?>{'minutes': parsed});
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              const Text('分钟', style: TextStyle(fontSize: 13, color: ink)),
            ]),
            const SizedBox(height: 10),
          ],
          const Text('再次触发间隔',
              style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final int seconds in _cooldownOptions(type))
              ChoiceChip(
                label: Text(_cooldownLabel(seconds, type)),
                selected: mode.cooldownSeconds == seconds,
                onSelected: (_) => _updateMode(
                    type, <String, Object?>{'cooldownSeconds': seconds}),
                visualDensity: VisualDensity.compact,
              ),
          ]),
          if (type == TriggerType.afterMinutes) ...<Widget>[
            const SizedBox(height: 10),
            _usageStylePicker(type, mode),
          ],
          if (type == TriggerType.onOpen) ...<Widget>[
            const SizedBox(height: 10),
            const Text('跳过倒计时',
                style: TextStyle(fontSize: 12, color: muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
              for (final int seconds in <int>[0, 3, 5, 10])
                ChoiceChip(
                  label: Text(seconds == 0 ? '可立即跳过' : '$seconds 秒'),
                  selected: mode.intOf('skipSeconds', 5) == seconds,
                  onSelected: (_) => _updateMode(
                      type, <String, Object?>{'skipSeconds': seconds}),
                  visualDensity: VisualDensity.compact,
                ),
            ]),
          ],
          if (type == TriggerType.afterMinutes)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: mode.config['showContent'] == true,
              onChanged: (bool value) => _updateMode(
                  type, <String, Object?>{'showContent': value}),
              title: const Text('直接显示资料',
                  style: TextStyle(fontSize: 13, color: ink)),
              subtitle: const Text(
                '关闭时红包里是「恭喜获得学习大礼包」，开启后红包不变、内容换成真实资料',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
        ]);
  }

  /// 使用时长统计方式选择：今日累计 / 本次连续。
  Widget _usageStylePicker(TriggerType type, RuleMode mode) {
    final String style = '${mode.config['usageStyle'] ?? 'cumulative'}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      const Text('统计方式', style: TextStyle(fontSize: 12, color: muted)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
        ChoiceChip(
          label: const Text('今日累计'),
          selected: style != 'continuous',
          onSelected: (_) => _updateMode(
              type, <String, Object?>{'usageStyle': 'cumulative'}),
          visualDensity: VisualDensity.compact,
        ),
        ChoiceChip(
          label: const Text('本次连续'),
          selected: style == 'continuous',
          onSelected: (_) => _updateMode(
              type, <String, Object?>{'usageStyle': 'continuous'}),
          visualDensity: VisualDensity.compact,
        ),
      ]),
      const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Text(
          '今日累计：一天内累计用满就提醒（每天一次）；本次连续：这次打开后连续用满才提醒，切走重算。',
          style: TextStyle(fontSize: 12, color: muted),
        ),
      ),
    ]);
  }

  /// 看广告复活：用满 X 分钟后锁定，必须看满 Y 秒才能继续用。
  Widget _buildReviveConfig(RuleMode mode) {
    final int lockSeconds = mode.intOf('lockSeconds', 15);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(children: <Widget>[
            const Text('连续使用满',
                style: TextStyle(fontSize: 13, color: ink)),
            const SizedBox(width: 8),
            SizedBox(
              width: 72,
              child: TextFormField(
                initialValue: '${mode.minutes}',
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14),
                decoration: const InputDecoration(
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(vertical: 8, horizontal: 8)),
                onChanged: (String value) {
                  final int? parsed = int.tryParse(value.trim());
                  if (parsed != null && parsed > 0) {
                    _updateMode(
                        TriggerType.revive, <String, Object?>{'minutes': parsed});
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            const Text('分钟后锁定', style: TextStyle(fontSize: 13, color: ink)),
          ]),
          const Padding(
            padding: EdgeInsets.only(top: 10, bottom: 6),
            child: Text('必须看知识点满多久才能关闭',
                style: TextStyle(fontSize: 12, color: muted)),
          ),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final int seconds in <int>[10, 15, 30, 60])
              ChoiceChip(
                label: Text('$seconds 秒'),
                selected: lockSeconds == seconds,
                onSelected: (_) => _updateMode(TriggerType.revive,
                    <String, Object?>{'lockSeconds': seconds}),
                visualDensity: VisualDensity.compact,
              ),
          ]),
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('倒计时期间不能关闭（右上角留了一个小 ×）。',
                style: TextStyle(fontSize: 12, color: muted)),
          ),
          const SizedBox(height: 10),
          _usageStylePicker(TriggerType.revive, mode),
        ]);
  }

  /// 通知栏广告 / 悬浮广告的推送规则（大厂式：进入后随机延迟 → 抖动间隔 → 每日上限）。
  Widget _buildNotificationConfig(TriggerType type, RuleMode mode) {
    final bool isFloating = type == TriggerType.floating;
    final int delayMin = mode.intOf('delayMinSeconds', 60);
    final int delayMax = mode.intOf('delayMaxSeconds', 300);
    final int interval = mode.intOf('intervalMinutes', 20);
    final int dailyLimit = mode.intOf('dailyLimit', 8);
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 6),
          child: Text(text, style: const TextStyle(fontSize: 12, color: muted)),
        );
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          label(isFloating
              ? '进入目标 App 后，先随机等一段时间再飘出红包'
              : '进入目标 App 后，先随机等一段时间再发第一条'),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final List<int> range in <List<int>>[
              <int>[60, 180],
              <int>[60, 300],
              <int>[180, 600],
            ])
              ChoiceChip(
                label: Text('${range[0] ~/ 60}-${range[1] ~/ 60} 分钟'),
                selected: delayMin == range[0] && delayMax == range[1],
                onSelected: (_) => _updateMode(type, <String, Object?>{
                  'delayMinSeconds': range[0],
                  'delayMaxSeconds': range[1],
                }),
                visualDensity: VisualDensity.compact,
              ),
          ]),
          label('之后每隔（会随机抖动 ±30%）'),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final int minutes in <int>[10, 20, 30, 60])
              ChoiceChip(
                label: Text('$minutes 分钟'),
                selected: interval == minutes,
                onSelected: (_) => _updateMode(
                    type, <String, Object?>{'intervalMinutes': minutes}),
                visualDensity: VisualDensity.compact,
              ),
          ]),
          label('每天最多'),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final int limit in <int>[4, 8, 12, 20, 0])
              ChoiceChip(
                label: Text(limit == 0 ? '不限' : '$limit 条'),
                selected: dailyLimit == limit,
                onSelected: (_) => _updateMode(
                    type, <String, Object?>{'dailyLimit': limit}),
                visualDensity: VisualDensity.compact,
              ),
          ]),
          // 通知/悬浮现在固定展示真实资料内容，不再需要「直接显示资料」开关
        ]);
  }

  List<int> _cooldownOptions(TriggerType type) => switch (type) {
        TriggerType.notification => <int>[300, 600, 1800, 3600, 7200],
        _ => <int>[0, 30, 60, 120, 300, 600],
      };

  String _cooldownLabel(int seconds, TriggerType type) {
    if (seconds == 0) return '不限制';
    if (type == TriggerType.notification) return '${seconds ~/ 60} 分钟';
    return '$seconds 秒';
  }

  /// 已安装应用列表缓存（跨规则编辑页共享）。
  static List<InstalledApplication>? _cachedApps;
  static String? _cachedAppsError;

  Future<void> _loadInstalledApps() async {
    if (installedApps.isEmpty && _cachedApps != null) {
      setState(() {
        installedApps = List<InstalledApplication>.of(_cachedApps!);
        loadingApps = false;
        appLoadError = null;
      });
      return;
    }
    setState(() {
      loadingApps = true;
      appLoadError = null;
    });
    try {
      final List<InstalledApplication> apps = await bridge.getInstalledApps();
      _cachedApps = List<InstalledApplication>.of(apps);
      _cachedAppsError = null;
      if (!mounted) return;
      setState(() {
        installedApps = apps;
        loadingApps = false;
      });
    } on PlatformException catch (error) {
      _cachedAppsError = error.message ?? error.code;
      if (!mounted) return;
      setState(() {
        appLoadError = error.message ?? error.code;
        loadingApps = false;
      });
    } catch (error) {
      _cachedAppsError = error.toString();
      if (!mounted) return;
      setState(() {
        appLoadError = error.toString();
        loadingApps = false;
      });
    }
  }

  /// 就地测试某个广告模式（用当前界面配置，绕过随机延迟与免打扰）。
  Future<void> _testAd(String mode, Map<String, Object?> config) async {
    final bool ok = await bridge.testAdMode(mode, config);
    if (!mounted) return;
    if (!ok) {
      showInfo(context, '测试失败', '请先在「学习」页开启提醒服务，并确认悬浮窗权限已开启。');
    }
  }

  Future<void> _chooseApp() async {    // 首次点击「选择」时才读取应用列表（懒加载），之后走缓存
    if (installedApps.isEmpty) {
      setState(() => loadingApps = true);
      await _loadInstalledApps();
      if (!mounted) return;
    }
    final List<InstalledApplication> apps =
        List<InstalledApplication>.of(installedApps);
    for (int i = 0; i < appPackageNames.length; i++) {
      final String pkg = appPackageNames[i];
      final String label = i < appDisplayNames.length
          ? appDisplayNames[i]
          : pkg;
      if (!apps.any((InstalledApplication app) => app.packageName == pkg)) {
        apps.insert(0, InstalledApplication(packageName: pkg, label: label));
      }
    }
    if (apps.isEmpty) {
      showInfo(context, '没有可选择的 App',
          _cachedAppsError ?? appLoadError ?? '设备上暂时没有可提醒的应用。');
      return;
    }
    final List<InstalledApplication>? selected =
        await showModalBottomSheet<List<InstalledApplication>>(
      context: context,
      backgroundColor: canvas,
      isScrollControlled: true,
      builder: (BuildContext context) => AppPickerSheet(
        apps: apps,
        selectedPackageNames: appPackageNames,
        multiSelect: true,
      ),
    );
    if (selected != null && selected.isNotEmpty) {
      setState(() {
        appPackageNames =
            selected.map((app) => app.packageName).toList();
        appDisplayNames = selected.map((app) => app.label).toList();
        appName = appDisplayNames.first;
        appPackageName = appPackageNames.first;
      });
    }
  }

  Future<void> _chooseCollection() async {
    final Set<String> options = <String>{...availableCollections};
    options.addAll(selectedCollections);
    final List<String> ordered = <String>[
      ...options.where((String name) => name != '全部卡片'),
      '全部卡片',
    ];
    final List<String>? selected = await showModalBottomSheet<List<String>>(
      context: context,
      backgroundColor: canvas,
      isScrollControlled: true,
      builder: (BuildContext context) =>
          _MultiSelectSheet(title: '选择卡片集（可多选）', options: ordered, initialSelected: selectedCollections),
    );
    if (selected != null && selected.isNotEmpty) {
      setState(() {
        selectedCollections = selected;
        collectionName = selected.first;
        source = ContentSource.collection;
      });
    }
  }

  Future<void> _chooseFixedCard() async {
    if (widget.store.cards.isEmpty) {
      showInfo(context, '资料库还是空的', '先创建一条资料，再把它设为固定提醒内容。');
      return;
    }
    final StudyCard? selected = await showModalBottomSheet<StudyCard>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.65,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('选择一张固定卡片',
                      style: TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w600))),
              for (final StudyCard card in widget.store.cards)
                ListTile(
                  title: Text(card.front,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(card.typeLabel),
                  trailing: card.id == fixedCardId
                      ? const Icon(Icons.check_circle_rounded, color: primary)
                      : null,
                  onTap: () => Navigator.pop(context, card),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected != null) {
      setState(() {
        fixedCardId = selected.id;
        source = ContentSource.fixed;
      });
    }
  }

  StudyCard? _cardById(int? id) {
    if (id == null) return null;
    for (final StudyCard card in widget.store.cards) {
      if (card.id == id) return card;
    }
    return null;
  }

  Future<void> _save() async {
    if (appPackageNames.isEmpty) {
      showInfo(context, '请选择目标 App', '选择至少一款已安装的 App 后再保存提醒规则。');
      return;
    }
    if (modes.isEmpty) {
      showInfo(context, '请选择触发模式', '至少选择一种触发模式。');
      return;
    }
    if (source == ContentSource.fixed && fixedCardId == null) {
      showInfo(context, '请选择固定卡片', '选择一张卡片后再保存这条规则。');
      return;
    }
    if (source == ContentSource.collection && selectedCollections.isEmpty) {
      showInfo(context, '请选择卡片集', '选择至少一个卡片集。');
      return;
    }
    final StudyRule updated = StudyRule(
      id: widget.original?.id ?? widget.store.nextId(),
      appName: appDisplayNames.first,
      packageName: appPackageNames.first,
      packageNames: appPackageNames,
      appNames: appDisplayNames,
      modes: modes,
      source: source,
      closeType: closeType,
      seconds: seconds,
      collectionName: source == ContentSource.collection &&
              selectedCollections.isNotEmpty
          ? selectedCollections.first
          : collectionName,
      collectionNames:
          source == ContentSource.collection ? selectedCollections : const <String>[],
      fixedCardId: fixedCardId,
    );
    await widget.store.saveRule(widget.original, updated);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.original == null ? '新建规则' : '编辑规则',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
        actions: <Widget>[
          TextButton(onPressed: _save, child: const Text('保存'))
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: <Widget>[
          FormSection(
            title: '目标 App',
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  InkWell(
                      onTap: _chooseApp,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(children: <Widget>[
                            InstalledApplicationIcon(
                              packageName: appPackageName,
                              fallbackIcon:
                                  StudyRule.iconForPackage(appPackageName),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                                child: Text(
                                    appPackageNames.length > 1
                                        ? '$appName 等 ${appPackageNames.length} 个应用'
                                        : appName,
                                    style: const TextStyle(fontSize: 15))),
                            const Text('选择',
                                style: TextStyle(color: primary, fontSize: 13)),
                            const SizedBox(width: 6),
                            const Icon(Icons.chevron_right_rounded,
                                color: muted)
                          ]))),
                  if (loadingApps)
                    const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(minHeight: 2)),
                  if (appLoadError != null)
                    Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text('无法读取已安装应用：$appLoadError',
                            style: const TextStyle(
                                color: Color(0xFF9A5743), fontSize: 12))),
                ]),
          ),
          FormSection(
            title: '触发模式（可多选）',
            child: Column(children: <Widget>[
              for (final TriggerType type in TriggerType.values)
                _buildModeCard(type),
              const SizedBox(height: 2),
              const Text('每种模式有自己的配置，可同时启用多种。',
                  style: TextStyle(fontSize: 12, color: muted)),
            ]),
          ),
          FormSection(
            title: '提醒内容',
            child: Column(children: <Widget>[
              SelectRow(
                  title: '从资料库随机抽取',
                  subtitle: '推荐，自动轮换',
                  selected: source == ContentSource.random,
                  onTap: () => setState(() => source = ContentSource.random)),
              const Divider(height: 1),
              SelectRow(
                  title: '指定卡片集轮播',
                  subtitle: source == ContentSource.collection &&
                          selectedCollections.isNotEmpty
                      ? selectedCollections.join('、')
                      : '可多选卡片集',
                  selected: source == ContentSource.collection,
                  onTap: _chooseCollection,
                  onSelected: () =>
                      setState(() => source = ContentSource.collection)),
              const Divider(height: 1),
              SelectRow(
                title: '固定一张卡片',
                subtitle: _cardById(fixedCardId)?.front ?? '每次弹出同一张重点卡片',
                selected: source == ContentSource.fixed,
                onTap: _chooseFixedCard,
              ),
            ]),
          ),
          FormSection(
            title: '关闭方式',
            child: Row(children: <Widget>[
              Expanded(
                  child: ChoiceTile(
                      title: '手动关闭',
                      subtitle: '需点击关闭按钮',
                      selected: closeType == CloseType.manual,
                      onTap: () =>
                          setState(() => closeType = CloseType.manual))),
              const SizedBox(width: 10),
              Expanded(
                  child: ChoiceTile(
                      title: '自动关闭',
                      subtitle: '$seconds 秒后消失',
                      selected: closeType == CloseType.automatic,
                      onTap: () async {
                        final int? value =
                            await showNumberPicker(context, '自动关闭秒数', seconds);
                        if (value != null) {
                          setState(() {
                            closeType = CloseType.automatic;
                            seconds = value;
                          });
                        }
                      })),
            ]),
          ),
          TextButton.icon(
              onPressed: () => showReminderPreview(context, widget.store,
                  card: _cardById(fixedCardId) ??
                      (widget.store.cards.isEmpty
                          ? null
                          : widget.store.cards.first)),
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('预览提醒效果'),
              style: TextButton.styleFrom(foregroundColor: primary)),
        ],
      ),
      bottomSheet: SafeArea(
          child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                      onPressed: _save, child: const Text('保存规则'))))),
    );
  }
}

class AppPickerSheet extends StatefulWidget {
  const AppPickerSheet({
    required this.apps,
    required this.selectedPackageNames,
    this.multiSelect = false,
    super.key,
  });

  final List<InstalledApplication> apps;
  final List<String> selectedPackageNames;
  final bool multiSelect;

  @override
  State<AppPickerSheet> createState() => _AppPickerSheetState();
}

class _AppPickerSheetState extends State<AppPickerSheet> {
  final TextEditingController searchController = TextEditingController();
  late final Set<String> selected = <String>{
    ...widget.selectedPackageNames
  };
  String query = '';

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String normalizedQuery = query.trim().toLowerCase();
    final List<InstalledApplication> filteredApps = widget.apps.where(
      (InstalledApplication app) {
        return normalizedQuery.isEmpty ||
            app.label.toLowerCase().contains(normalizedQuery) ||
            app.packageName.toLowerCase().contains(normalizedQuery);
      },
    ).toList(growable: false);

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.82,
        child: Column(children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, 12),
            child: Text('选择要提醒的 App',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: searchController,
              onChanged: (String value) => setState(() => query = value),
              decoration: InputDecoration(
                hintText: '搜索应用名称或包名',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          searchController.clear();
                          setState(() => query = '');
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
                filled: true,
                fillColor: const Color(0xFFF5F5F5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: filteredApps.isEmpty
                ? const Center(
                    child: Text('没有匹配的应用',
                        style: TextStyle(color: muted, fontSize: 13)),
                  )
                : ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: filteredApps.length,
                    itemBuilder: (BuildContext context, int index) {
                      final InstalledApplication app = filteredApps[index];
                      final bool isSelected =
                          selected.contains(app.packageName);
                      return ListTile(
                        leading: InstalledApplicationIcon(
                          packageName: app.packageName,
                          fallbackIcon:
                              StudyRule.iconForPackage(app.packageName),
                        ),
                        title: Text(app.label),
                        trailing: isSelected
                            ? const Icon(Icons.check_circle_rounded,
                                color: primary)
                            : null,
                        onTap: () {
                          if (widget.multiSelect) {
                            setState(() {
                              if (isSelected) {
                                selected.remove(app.packageName);
                              } else {
                                selected.add(app.packageName);
                              }
                            });
                          } else {
                            Navigator.pop(context, <InstalledApplication>[app]);
                          }
                        },
                      );
                    },
                  ),
          ),
          if (widget.multiSelect)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(
                        context,
                        widget.apps
                            .where((InstalledApplication app) =>
                                selected.contains(app.packageName))
                            .toList(growable: false)),
                    child: Text('完成（已选 ${selected.length} 个）'),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// 通用多选底部弹层：返回选中的选项列表。
class _MultiSelectSheet extends StatefulWidget {
  const _MultiSelectSheet({
    required this.title,
    required this.options,
    required this.initialSelected,
  });

  final String title;
  final List<String> options;
  final List<String> initialSelected;

  @override
  State<_MultiSelectSheet> createState() => _MultiSelectSheetState();
}

class _MultiSelectSheetState extends State<_MultiSelectSheet> {
  late final Set<String> selected = <String>{...widget.initialSelected};
  final TextEditingController queryController = TextEditingController();

  @override
  void dispose() {
    queryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String query = queryController.text.trim().toLowerCase();
    final List<String> visible = query.isEmpty
        ? widget.options
        : widget.options
            .where((String option) => option.toLowerCase().contains(query))
            .toList(growable: false);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Column(children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
            child: Text(widget.title,
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: TextField(
              controller: queryController,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '搜索卡片集',
                prefixIcon: Icon(Icons.search_rounded, size: 20),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: <Widget>[
                if (visible.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('没有匹配的卡片集',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: muted)),
                  ),
                for (final String option in visible)
                  ListTile(
                    title: Text(option),
                    trailing: selected.contains(option)
                        ? const Icon(Icons.check_circle_rounded,
                            color: primary)
                        : const Icon(Icons.radio_button_unchecked,
                            color: muted),
                    onTap: () => setState(() {
                      if (selected.contains(option)) {
                        selected.remove(option);
                      } else {
                        selected.add(option);
                      }
                    }),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: () =>
                      Navigator.pop(context, selected.toList(growable: false)),
                  child: Text('完成（已选 ${selected.length} 个）'),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class CardFormPage extends StatefulWidget {
  const CardFormPage({required this.store, this.original, super.key});

  final HuanriStore store;
  final StudyCard? original;

  @override
  State<CardFormPage> createState() => _CardFormPageState();
}

class _CardFormPageState extends State<CardFormPage> {
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  late StudyCardType type;
  late TextEditingController frontController;
  late TextEditingController backController;
  late TextEditingController tagController;

  @override
  void initState() {
    super.initState();
    type = widget.original?.type ?? StudyCardType.flip;
    frontController = TextEditingController(text: widget.original?.front ?? '');
    backController = TextEditingController(text: widget.original?.back ?? '');
    tagController = TextEditingController(text: widget.original?.tag ?? '');
  }

  @override
  void dispose() {
    frontController.dispose();
    backController.dispose();
    tagController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (frontController.text.trim().isEmpty) {
      showInfo(context, '内容不能为空', '请先填写卡片正面内容。');
      return;
    }
    if (type == StudyCardType.flip && backController.text.trim().isEmpty) {
      showInfo(context, '答案不能为空', '回忆卡需要填写背面答案。');
      return;
    }
    final StudyCard updated = StudyCard(
      id: widget.original?.id ?? widget.store.nextId(),
      type: type,
      front: frontController.text.trim(),
      back: type == StudyCardType.flip ? backController.text.trim() : '',
      tag: tagController.text.trim(),
      hits: widget.original?.hits ?? 0,
    );
    await widget.store.saveCard(widget.original, updated);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.original == null ? '新建卡片' : '编辑卡片',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
        actions: <Widget>[
          TextButton(onPressed: _save, child: const Text('保存'))
        ],
      ),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: <Widget>[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: SegmentedButton<StudyCardType>(
                  segments: const <ButtonSegment<StudyCardType>>[
                    ButtonSegment<StudyCardType>(
                        value: StudyCardType.flip, label: Text('回忆卡')),
                    ButtonSegment<StudyCardType>(
                        value: StudyCardType.knowledge, label: Text('知识点')),
                    ButtonSegment<StudyCardType>(
                        value: StudyCardType.task, label: Text('轻任务')),
                  ],
                  selected: <StudyCardType>{type},
                  showSelectedIcon: false,
                  onSelectionChanged: (Set<StudyCardType> values) =>
                      setState(() => type = values.first),
                ),
              ),
            ),
            const SizedBox(height: 16),
            FormSection(
              title: type == StudyCardType.flip
                  ? '正面（问题/单词）'
                  : type == StudyCardType.knowledge
                      ? '知识点内容'
                      : '任务短句',
              child: MarkdownField(
                controller: frontController,
                required: true,
                requiredMessage: '请填写卡片内容',
                hintText: type == StudyCardType.flip
                    ? '例如：abandon，或 **粗体** / - 列表 / ![](图片链接)'
                    : type == StudyCardType.knowledge
                        ? '支持 Markdown：标题、列表、代码块、图片'
                        : '例如：起来活动一下',
              ),
            ),
            if (type == StudyCardType.flip)
              FormSection(
                title: '背面（答案/释义）',
                child: MarkdownField(
                  controller: backController,
                  required: true,
                  requiredMessage: '请填写答案或释义',
                  hintText: '例如：v. 放弃；抛弃（支持 Markdown）',
                ),
              ),
            FormSection(
              title: '标签（可选）',
              child: TextFormField(
                  controller: tagController,
                  decoration: const InputDecoration(hintText: '例如：四级词汇')),
            ),
            const SizedBox(height: 4),
            SizedBox(
                height: 50,
                child:
                    FilledButton(onPressed: _save, child: const Text('保存卡片'))),
          ],
        ),
      ),
    );
  }
}

class BatchImportPage extends StatefulWidget {
  const BatchImportPage({required this.store, super.key});

  final HuanriStore store;

  @override
  State<BatchImportPage> createState() => _BatchImportPageState();
}

class _BatchImportPageState extends State<BatchImportPage> {
  final TextEditingController textController = TextEditingController();
  final TextEditingController tagController = TextEditingController();
  StudyCardType type = StudyCardType.flip;
  List<StudyCard> previewCards = <StudyCard>[];
  String? parseError;

  @override
  void dispose() {
    textController.dispose();
    tagController.dispose();
    super.dispose();
  }

  void _parseInput(String value) {
    final List<String> entries = switch (type) {
      StudyCardType.flip => value
          .split(RegExp(r'\r?\n'))
          .where((String line) => line.trim().isNotEmpty)
          .toList(growable: false),
      StudyCardType.knowledge => value.trim().isEmpty
          ? <String>[]
          : value.trim().split(RegExp(r'\r?\n[ \t]*\r?\n')),
      StudyCardType.task => value
          .split(RegExp(r'\r?\n'))
          .where((String line) => line.trim().isNotEmpty)
          .toList(growable: false),
    };
    final List<StudyCard> parsed = <StudyCard>[];
    for (int index = 0; index < entries.length; index++) {
      final String entry = entries[index].trim();
      if (type == StudyCardType.flip) {
        int separator = entry.indexOf('|');
        if (separator < 0) separator = entry.indexOf('\t');
        if (separator < 0) {
          setState(() {
            previewCards = <StudyCard>[];
            parseError = '第 ${index + 1} 行缺少“|”或 Tab 分隔符';
          });
          return;
        }
        final String front = entry.substring(0, separator).trim();
        final String back = entry.substring(separator + 1).trim();
        if (front.isEmpty || back.isEmpty) {
          setState(() {
            previewCards = <StudyCard>[];
            parseError = '第 ${index + 1} 行的正面和背面都不能为空';
          });
          return;
        }
        parsed.add(StudyCard(
            id: -1,
            type: type,
            front: front,
            back: back,
            tag: tagController.text.trim()));
      } else {
        parsed.add(StudyCard(
            id: -1, type: type, front: entry, tag: tagController.text.trim()));
      }
    }
    setState(() {
      previewCards = parsed;
      parseError = null;
    });
  }

  Future<void> _importCards() async {
    if (previewCards.isEmpty || parseError != null) {
      showInfo(context, '没有可导入的卡片', parseError ?? '先粘贴符合格式的卡片内容。');
      return;
    }
    final List<StudyCard> cards = previewCards
        .map<StudyCard>((StudyCard card) => StudyCard(
              id: widget.store.nextId(),
              type: card.type,
              front: card.front,
              back: card.back,
              tag: card.tag,
            ))
        .toList(growable: false);
    await widget.store.saveCards(cards);
    if (!mounted) return;
    Navigator.pop(context);
  }

  String get formatHint => switch (type) {
        StudyCardType.flip => '每行一张回忆卡，使用「|」分隔正面和背面，也可以用 Tab 分隔。',
        StudyCardType.knowledge => '每段内容作为一张知识点卡，段落之间空一行。',
        StudyCardType.task => '每行一句轻任务。',
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('批量导入',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
        actions: <Widget>[
          TextButton(
              onPressed: () => showInfo(context, '导入格式', formatHint),
              child: const Text('格式说明'))
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: <Widget>[
          FormSection(
            title: '卡片形态',
            child: SegmentedButton<StudyCardType>(
              segments: const <ButtonSegment<StudyCardType>>[
                ButtonSegment<StudyCardType>(
                    value: StudyCardType.flip, label: Text('回忆卡')),
                ButtonSegment<StudyCardType>(
                    value: StudyCardType.knowledge, label: Text('知识点')),
                ButtonSegment<StudyCardType>(
                    value: StudyCardType.task, label: Text('轻任务')),
              ],
              selected: <StudyCardType>{type},
              showSelectedIcon: false,
              onSelectionChanged: (Set<StudyCardType> values) {
                setState(() => type = values.first);
                _parseInput(textController.text);
              },
            ),
          ),
          FormSection(
            title: '粘贴文本内容',
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(formatHint,
                      style: const TextStyle(
                          fontSize: 12, height: 1.5, color: muted)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: textController,
                    minLines: 8,
                    maxLines: 14,
                    onChanged: _parseInput,
                    decoration: const InputDecoration(hintText: '在这里粘贴卡片内容'),
                  ),
                ]),
          ),
          FormSection(
            title: '标签（可选）',
            child: TextField(
                controller: tagController,
                onChanged: (String value) => _parseInput(textController.text),
                decoration: const InputDecoration(hintText: '例如：四级词汇')),
          ),
          FormSection(
            title: '导入预览',
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(parseError ?? '可导入 ${previewCards.length} 张卡片',
                      style: TextStyle(
                          fontSize: 13,
                          color: parseError == null
                              ? muted
                              : const Color(0xFF9A5743))),
                  if (previewCards.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(previewCards.first.front,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: ink)),
                    if (previewCards.first.back.isNotEmpty)
                      Text(previewCards.first.back,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: muted)),
                  ],
                ]),
          ),
          SizedBox(
              height: 50,
              child: FilledButton(
                  onPressed: previewCards.isEmpty || parseError != null
                      ? null
                      : _importCards,
                  child: Text('确认导入 ${previewCards.length} 张卡片'))),
        ],
      ),
    );
  }
}

/// 答案区域：内容直接展示，未揭晓时盖一层模糊遮罩，点击揭晓。
class _BlurredAnswer extends StatelessWidget {
  const _BlurredAnswer({
    required this.back,
    required this.revealed,
    required this.onReveal,
    this.fontSize = 21,
  });

  final String back;
  final bool revealed;
  final VoidCallback onReveal;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Stack(children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFFF3F7F6),
            borderRadius: BorderRadius.circular(16),
          ),
          child: MarkdownView(
            back,
            fontSize: fontSize,
            alignment: WrapAlignment.center,
          ),
        ),
        if (!revealed)
          Positioned.fill(
            child: GestureDetector(
              onTap: onReveal,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                child: Container(
                  alignment: Alignment.center,
                  color: Colors.white.withValues(alpha: 0.10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(Icons.touch_app_rounded,
                          size: 16, color: brand),
                      const SizedBox(width: 5),
                      Text('点击揭晓答案',
                          style: TextStyle(
                              fontSize: 13,
                              color: brand.withValues(alpha: 0.9))),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class ReminderDialog extends StatefulWidget {
  const ReminderDialog(
      {required this.store,
      required this.card,
      this.countTowardStats = false,
      super.key});

  final HuanriStore store;
  final StudyCard card;
  final bool countTowardStats;

  @override
  State<ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<ReminderDialog> {
  bool showingAnswer = false;
  bool completed = false;

  Future<void> _finish() async {
    if (widget.countTowardStats) await widget.store.markReviewed();
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final StudyCard card = widget.card;
    final Color panelColor = switch (card.type) {
      StudyCardType.flip => Colors.white,
      StudyCardType.knowledge => const Color(0xFFEFF6F5),
      StudyCardType.task => const Color(0xFFFFF5EC),
    };
    final IconData typeIcon = switch (card.type) {
      StudyCardType.flip => Icons.flip_rounded,
      StudyCardType.knowledge => Icons.lightbulb_outline_rounded,
      StudyCardType.task => Icons.checklist_rounded,
    };

    return Dialog.fullscreen(
      child: SafeArea(
        child: Column(children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
            child: Row(children: <Widget>[
              Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                      color: softTeal, borderRadius: BorderRadius.circular(8)),
                  child: const Icon(Icons.wb_sunny_rounded,
                      size: 15, color: primary)),
              const SizedBox(width: 9),
              const Text('学习提醒', style: TextStyle(fontSize: 13, color: muted)),
              const Spacer(),
              Icon(typeIcon, size: 18, color: primary),
              const SizedBox(width: 6),
              Pill(label: card.typeLabel),
            ]),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(26),
                decoration: BoxDecoration(
                  color: panelColor,
                  borderRadius: BorderRadius.circular(28),
                ),
                child: LayoutBuilder(
                  builder:
                      (BuildContext context, BoxConstraints constraints) {
                    return SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                            minHeight: constraints.maxHeight),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment:
                              card.type == StudyCardType.knowledge
                                  ? CrossAxisAlignment.start
                                  : CrossAxisAlignment.center,
                          children: <Widget>[
                    if (card.type == StudyCardType.knowledge) ...<Widget>[
                      Text(card.tag.isEmpty ? '知识点' : card.tag,
                          style: const TextStyle(
                              color: primary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 16),
                    ],
                    if (card.type == StudyCardType.flip)
                      Expanded(
                        // 直接显示全部内容，答案默认模糊遮住，点击揭晓
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              MarkdownView(
                                card.front,
                                fontSize: 26,
                                bold: true,
                                color: brand,
                                alignment: WrapAlignment.center,
                              ),
                              if (card.back.trim().isNotEmpty) ...<Widget>[
                                const SizedBox(height: 16),
                                _BlurredAnswer(
                                  back: card.back,
                                  revealed: showingAnswer,
                                  onReveal: () =>
                                      setState(() => showingAnswer = true),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    else ...<Widget>[
                      if (card.type == StudyCardType.task)
                        Icon(
                          completed
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 62,
                          color: completed ? primary : brand,
                        ),
                      if (card.type == StudyCardType.task)
                        const SizedBox(height: 22),
                      MarkdownView(card.front,
                          fontSize: card.type == StudyCardType.task ? 25 : 21),
                    ],
                    if (card.type == StudyCardType.flip)
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Text(showingAnswer ? '想一想：这张卡你记住了吗？' : '答案先遮住了，点击揭晓',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 13, color: muted)),
                      ),
                    if (card.type == StudyCardType.knowledge)
                      const Padding(
                        padding: EdgeInsets.only(top: 20),
                        child: Text('读完后，试着回想一个重点',
                            style: TextStyle(fontSize: 13, color: muted)),
                      ),
                    if (card.type == StudyCardType.task)
                      const Padding(
                        padding: EdgeInsets.only(top: 18),
                        child: Text('做完这件小事后，点下方完成',
                            style: TextStyle(fontSize: 13, color: muted)),
                      ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
            child: Row(children: <Widget>[
              if (card.type == StudyCardType.flip && showingAnswer) ...<Widget>[
                Expanded(
                    child: OutlinedButton(
                        onPressed: _finish, child: const Text('没记住'))),
                const SizedBox(width: 12),
                Expanded(
                    child: FilledButton(
                        onPressed: _finish, child: const Text('记住了'))),
              ] else ...<Widget>[
                Expanded(
                  child: FilledButton(
                    onPressed: card.type == StudyCardType.flip
                        ? () => setState(() => showingAnswer = true)
                        : card.type == StudyCardType.task && !completed
                            ? () => setState(() => completed = true)
                            : _finish,
                    child: Text(card.type == StudyCardType.flip
                        ? '揭晓答案'
                        : card.type == StudyCardType.task
                            ? completed
                                ? '完成'
                                : '完成了'
                            : '已掌握'),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                    onPressed: _finish,
                    child: const Text('跳过', style: TextStyle(color: muted))),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

/// 预览提醒效果：直接调用原生悬浮卡组件，与真实提醒使用同一套渲染，
/// 保证「预览所见 = 实际弹出」。预览不计入复习统计、手动关闭。
Future<void> showReminderPreview(BuildContext context, HuanriStore store,
    {StudyCard? card}) async {
  final StudyCard selected = card ??
      StudyCard(
          id: -1,
          type: StudyCardType.flip,
          front: '先添加一张学习卡片',
          back: '卡片会显示在这里');
  final bool ok = await AndroidBridge()
      .previewReminderCard(jsonEncode(selected.toJson()));
  if (ok || !context.mounted) return;
  showInfo(context, '预览失败', '无法显示提醒卡片，请确认已开启悬浮窗权限，且提醒服务未被系统限制。');
}

Future<int?> showNumberPicker(
    BuildContext context, String title, int initialValue) async {
  final TextEditingController controller =
      TextEditingController(text: '$initialValue');
  final int? result = await showDialog<int>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: Text(title),
      content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(suffixText: '分钟 / 秒')),
      actions: <Widget>[
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
            onPressed: () {
              final int? value = int.tryParse(controller.text.trim());
              if (value != null && value > 0) Navigator.pop(context, value);
            },
            child: const Text('确定')),
      ],
    ),
  );
  controller.dispose();
  return result;
}

void showInfo(BuildContext context, String title, String message) {
  showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
              title: Text(title),
              content: Text(message),
              actions: <Widget>[
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('知道了'))
              ]));
}

Future<void> showCardActions(
    BuildContext context, HuanriStore store, StudyCard card) async {
  final bool? remove = await showModalBottomSheet<bool>(
    context: context,
    builder: (BuildContext context) => SafeArea(
        child: ListTile(
            leading: const Icon(Icons.delete_outline_rounded,
                color: Color(0xFF9A5743)),
            title: const Text('删除卡片'),
            onTap: () => Navigator.pop(context, true))),
  );
  if (remove == true) await store.removeCard(card);
}

class FormSection extends StatelessWidget {
  const FormSection({required this.title, required this.child, super.key});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600, color: ink)),
                const SizedBox(height: 12),
                child
              ]),
        ),
      ),
    );
  }
}

class ChoiceTile extends StatelessWidget {
  const ChoiceTile(
      {required this.title,
      required this.subtitle,
      required this.selected,
      required this.onTap,
      super.key});

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: selected ? softTeal : const Color(0xFFF8F8F8),
            borderRadius: BorderRadius.circular(12),
            border:
                Border.all(color: selected ? brand : const Color(0xFFF0F0F0))),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(children: <Widget>[
                Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: ink))),
                Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 17,
                    color: selected ? primary : muted)
              ]),
              const SizedBox(height: 6),
              Text(subtitle,
                  style:
                      const TextStyle(fontSize: 11, height: 1.4, color: muted)),
            ]),
      ),
    );
  }
}

class SelectRow extends StatelessWidget {
  const SelectRow(
      {required this.title,
      required this.subtitle,
      required this.selected,
      required this.onTap,
      this.onSelected,
      super.key});

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        onSelected?.call();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(children: <Widget>[
          Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 20,
              color: selected ? primary : muted),
          const SizedBox(width: 10),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                Text(title,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500, color: ink)),
                const SizedBox(height: 3),
                Text(subtitle,
                    style: const TextStyle(fontSize: 11, color: muted))
              ])),
          if (title != '从资料库随机抽取')
            const Icon(Icons.chevron_right_rounded, size: 18, color: muted),
        ]),
      ),
    );
  }
}

class InstalledApplicationIcon extends StatefulWidget {
  const InstalledApplicationIcon({
    required this.packageName,
    required this.fallbackIcon,
    super.key,
  });

  final String packageName;
  final IconData fallbackIcon;

  @override
  State<InstalledApplicationIcon> createState() =>
      _InstalledApplicationIconState();
}

class _InstalledApplicationIconState extends State<InstalledApplicationIcon> {
  late Future<Uint8List> iconFuture;
  final AndroidBridge bridge = AndroidBridge();

  @override
  void initState() {
    super.initState();
    iconFuture = bridge.getAppIcon(widget.packageName);
  }

  @override
  void didUpdateWidget(covariant InstalledApplicationIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packageName != widget.packageName) {
      iconFuture = bridge.getAppIcon(widget.packageName);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: iconFuture,
      builder: (BuildContext context, AsyncSnapshot<Uint8List> snapshot) {
        if (!snapshot.hasData) return AppIcon(icon: widget.fallbackIcon);
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.memory(
            snapshot.data!,
            width: 42,
            height: 42,
            fit: BoxFit.cover,
            errorBuilder:
                (BuildContext context, Object error, StackTrace? stackTrace) =>
                    AppIcon(icon: widget.fallbackIcon),
          ),
        );
      },
    );
  }
}

class AppIcon extends StatelessWidget {
  const AppIcon({required this.icon, super.key});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
            color: softTeal, borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, size: 22, color: primary));
  }
}

class Pill extends StatelessWidget {
  const Pill({required this.label, super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
            color: softTeal, borderRadius: BorderRadius.circular(999)),
        child: Text(label,
            style: const TextStyle(
                fontSize: 11, color: primary, fontWeight: FontWeight.w500)));
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.actionLabel,
      required this.onPressed,
      super.key});

  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Center(
        child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Container(
                  width: 72,
                  height: 72,
                  decoration: const BoxDecoration(
                      color: softTeal, shape: BoxShape.circle),
                  child: Icon(icon, size: 32, color: primary)),
              const SizedBox(height: 18),
              Text(title,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w600, color: ink)),
              const SizedBox(height: 8),
              Text(subtitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: muted)),
              const SizedBox(height: 20),
              FilledButton(onPressed: onPressed, child: Text(actionLabel)),
            ])));
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Text(title,
      style: const TextStyle(
          fontSize: 14, fontWeight: FontWeight.w600, color: ink));
}

class PermissionRow extends StatelessWidget {
  const PermissionRow(
      {required this.icon,
      required this.label,
      required this.enabled,
      required this.onPressed,
      this.statusLabel,
      super.key});

  final IconData icon;
  final String label;
  final bool enabled;
  final String? statusLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: muted),
      title: Text(label, style: const TextStyle(fontSize: 13, color: ink)),
      trailing: TextButton(
        onPressed: enabled ? null : onPressed,
        child: Text(statusLabel ?? (enabled ? '已开启' : '去开启'),
            style:
                TextStyle(color: enabled ? const Color(0xFF1F6346) : primary)),
      ),
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
    );
  }
}
