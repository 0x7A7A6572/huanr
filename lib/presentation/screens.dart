import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app_theme.dart';
import '../data/huanri_store.dart';
import '../domain/models.dart';
import '../services/android_bridge.dart';
import '../services/media_store.dart';
import '../services/url_opener.dart';

import 'assistant_page.dart';
import 'content_pack_page.dart';
import 'link_import_page.dart';
import 'markdown_view.dart';
import 'orca_input.dart';
import 'permission_guide.dart';
import 'quiz_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({required this.store, super.key});

  final HuanriStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int selectedTab = 0;

  @override
  void initState() {
    super.initState();
    // 首次进 App 且关键权限没给时弹一次引导；标记落本地，之后启动不再弹。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      maybeShowFirstRunPermissionGuide(context, bridge: AndroidBridge());
    });
  }

  @override
  Widget build(BuildContext context) {
    // 4 个 tab：规则 / 资料 / 助手 / 我的。视频刷题入口收进「资料」页，全屏 push。
    final List<Widget> pages = <Widget>[
      StudyPage(store: widget.store),
      CardsPage(store: widget.store),
      AssistantPage(store: widget.store),
      ProfilePage(store: widget.store),
    ];
    // 首页是根路由：系统返回不应把根路由 pop 掉（会黑屏）。
    // 在非首页 tab 时先回到规则页；在规则页时再交给系统退出 App。
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        if (selectedTab != 0) {
          setState(() => selectedTab = 0);
        } else {
          SystemNavigator.pop();
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: orcaBackground,
        ),
        child: Scaffold(
          backgroundColor: orcaBackground,
          body: SafeArea(bottom: false, child: pages[selectedTab]),
          bottomNavigationBar: _buildOrcaTabBar(),
        ),
      ),
    );
  }

  /// 底部导航：规则 / 资料 / 助手 / 我的（Orca 风格：白底 + 1px 顶部分隔线）。
  Widget _buildOrcaTabBar() {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: orcaBackground,
        border: Border(top: BorderSide(color: orcaBorder, width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(children: <Widget>[
            _tabItem(
                0, Icons.fact_check_outlined, Icons.fact_check_rounded, '规则'),
            _tabItem(1, Icons.library_books_outlined,
                Icons.library_books_rounded, '资料'),
            _tabItem(
                2, Icons.smart_toy_outlined, Icons.smart_toy_rounded, '助手'),
            _tabItem(
                3, Icons.person_outline_rounded, Icons.person_rounded, '我的'),
          ]),
        ),
      ),
    );
  }

  Widget _tabItem(int index, IconData icon, IconData activeIcon, String label) {
    final bool active = selectedTab == index;
    return Expanded(
      child: InkResponse(
        radius: 28,
        onTap: () => setState(() => selectedTab = index),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(active ? activeIcon : icon,
                size: 22, color: active ? orcaForeground : orcaMutedForeground),
            const SizedBox(height: 3),
            Text(label,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active ? orcaForeground : orcaMutedForeground)),
          ],
        ),
      ),
    );
  }
}

/// 学习主页：开始/暂停提醒服务为主入口，下方保留规则管理列表。
class StudyPage extends StatefulWidget {
  const StudyPage({required this.store, super.key});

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
  bool _storeReadyChecked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(_onStoreChanged);
    _refreshStatus();
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 首屏先渲染，store 后台加载完成后再刷新一次权限/服务状态（含自动拉起服务）。
  void _onStoreChanged() {
    if (_storeReadyChecked || !widget.store.loaded) return;
    _storeReadyChecked = true;
    _refreshStatus();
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

  /// 开始 / 暂停提醒服务：权限不全时先引导补权限。
  Future<void> _toggleMonitoring() async {
    if (monitoring) {
      await bridge.stopMonitoring();
      await _refreshStatus();
      return;
    }
    // 权限不全时先弹一页式引导，讲清「为什么需要 / 不开会怎样」，不再直接跳系统设置。
    final PermissionSnapshot snapshot = PermissionSnapshot(
      usageAccess: usageAccess,
      accessibility: accessibilityFallback,
      overlay: overlayAccess,
      notification: notificationAccess,
    );
    if (snapshot.hasMissing) {
      await showPermissionGuide(context, bridge: bridge, snapshot: snapshot);
      await _refreshStatus();
      return;
    }
    final String? readinessIssue = widget.store.monitorReadinessIssue;
    if (readinessIssue != null) {
      showInfo(context, '还差一点准备', readinessIssue);
      return;
    }
    await widget.store.startMonitoring();
    await _refreshStatus();
  }

  Future<void> _editRule(BuildContext context, [StudyRule? rule]) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (BuildContext context) =>
          RuleFormPage(store: widget.store, original: rule),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (BuildContext context, Widget? child) {
        final HuanriStore store = widget.store;
        final int total = store.cardCount;
        final int mastered = store.masteredCount;
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          children: <Widget>[
            const Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(
                  child: Text('规则',
                      style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          color: ink,
                          letterSpacing: -0.3)),
                ),
                Text('广告学习法', style: TextStyle(fontSize: 12, color: muted)),
              ],
            ),
            const SizedBox(height: 16),
            // 提醒服务状态卡：开始 / 暂停放在这里
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: monitoring ? orcaPrimary : orcaSecondary,
                            borderRadius: BorderRadius.circular(orcaRadiusSm),
                          ),
                          child: Icon(
                            monitoring
                                ? Icons.notifications_active_rounded
                                : Icons.notifications_off_outlined,
                            size: 19,
                            color: monitoring ? Colors.white : muted,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(monitoring ? '提醒服务运行中' : '提醒服务未开启',
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: ink)),
                              const SizedBox(height: 2),
                              Text(
                                  monitoring
                                      ? '打开目标 App 或达到时长时会弹出学习卡片'
                                      : '开启后，会在后台按你设置的规则弹出学习卡片',
                                  style: const TextStyle(
                                      fontSize: 12, height: 1.4, color: muted)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: monitoring
                                ? const Color(0xFFEDF7EF)
                                : orcaSecondary,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: monitoring ? orcaSuccess : orcaRing,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(monitoring ? '运行中' : '未开启',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: monitoring
                                          ? const Color(0xFF15803D)
                                          : muted)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: FilledButton.icon(
                        onPressed: loaded ? _toggleMonitoring : null,
                        icon: Icon(
                            monitoring
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 18),
                        label: Text(monitoring ? '暂停学习' : '开始学习'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (total > 0) ...<Widget>[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const Icon(Icons.local_fire_department_outlined,
                              size: 16, color: ink),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '已掌握 $mastered / $total 条 · 今日已复习 ${store.reviewedToday} 条'
                              ' · 连续 ${store.streakDays} 天',
                              style: const TextStyle(fontSize: 12, color: ink),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: total == 0 ? 0 : mastered / total,
                          minHeight: 4,
                          backgroundColor: orcaSecondary,
                          color: orcaPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text('提醒规则',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ink)),
                ),
                if (store.rules.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text('${store.rules.length} 条',
                        style: const TextStyle(fontSize: 12, color: muted)),
                  ),
                IconButton(
                  onPressed: () => _editRule(context),
                  tooltip: '新建规则',
                  icon: const Icon(Icons.add_rounded, size: 20),
                  style: IconButton.styleFrom(
                    backgroundColor: orcaPrimary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(34, 34),
                    maximumSize: const Size(34, 34),
                    padding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(orcaRadiusSm)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (store.rules.isEmpty)
              EmptyState(
                icon: Icons.notifications_none_rounded,
                title: '还没有规则',
                subtitle: '给常用 App 加一条轻提醒吧',
                actionLabel: '新建规则',
                onPressed: () => _editRule(context),
              )
            else ...<Widget>[
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('让打开 App 的瞬间，多一次轻松回忆。',
                    style: TextStyle(color: muted, fontSize: 12)),
              ),
              for (final StudyRule rule in store.rules)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _buildRuleCard(context, rule),
                ),
            ],
          ],
        );
      },
    );
  }

  Future<bool> _confirmDeleteRule(BuildContext context, StudyRule rule) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('删除这条规则？'),
        content: Text('「${rule.appName}」的提醒规则将被删除。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    if (!mounted) return false;
    await widget.store.removeRule(rule);
    return true;
  }

  Widget _buildRuleCard(BuildContext context, StudyRule rule) {
    return _SwipeRevealCard(
      key: ValueKey<int>(rule.id),
      onTap: () => _editRule(context, rule),
      onDelete: () => _confirmDeleteRule(context, rule),
      builder: (BuildContext context, VoidCallback onTap) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(orcaRadiusLg),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    InstalledApplicationIcons(
                      packageNames: rule.effectivePackages,
                      fallbackIcon: rule.appIcon,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            rule.effectivePackages.length > 1
                                ? '${rule.appName} 等${rule.effectivePackages.length}个应用'
                                : rule.appName,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: ink),
                          ),
                          const SizedBox(height: 3),
                          Text(rule.triggerLabel,
                              style:
                                  const TextStyle(fontSize: 12, color: muted)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Pill(label: rule.closeLabel),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Divider(height: 1, color: orcaBorder),
                ),
                Row(
                  children: <Widget>[
                    const Icon(Icons.auto_awesome_outlined,
                        size: 14, color: muted),
                    const SizedBox(width: 6),
                    Expanded(
                        child: Text('提醒内容 · ${rule.sourceLabel}',
                            style:
                                const TextStyle(fontSize: 12, color: muted))),
                    const Icon(Icons.chevron_right_rounded,
                        size: 18, color: muted),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 左滑只露出「删除」按钮的规则卡片：滑开后停住、不自动回弹也不自动弹确认；
/// 点按钮才回调删除，取消时卡片自动滑回原位。
class _SwipeRevealCard extends StatefulWidget {
  const _SwipeRevealCard({
    required this.builder,
    required this.onTap,
    required this.onDelete,
    super.key,
  });

  final Widget Function(BuildContext context, VoidCallback onTap) builder;
  final VoidCallback onTap;

  /// 返回 true 表示已删除（卡片会被列表移除），false 表示取消并滑回原位。
  final Future<bool> Function() onDelete;

  @override
  State<_SwipeRevealCard> createState() => _SwipeRevealCardState();
}

class _SwipeRevealCardState extends State<_SwipeRevealCard>
    with SingleTickerProviderStateMixin {
  static const double _actionWidth = 88;
  static const Duration _animDuration = Duration(milliseconds: 180);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _animDuration,
  );

  bool get _isOpen => _controller.value > 0.001;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleTap() {
    if (_isOpen) {
      _controller.animateTo(0,
          duration: _animDuration, curve: Curves.easeOutCubic);
      return;
    }
    widget.onTap();
  }

  Future<void> _handleDelete() async {
    final bool deleted = await widget.onDelete();
    if (!mounted || deleted) return;
    _controller.animateTo(0,
        duration: _animDuration, curve: Curves.easeOutCubic);
  }

  void _onDragStart(DragStartDetails details) {
    // 拖动时先停掉回弹动画，避免和手势抢位置
    _controller.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _controller.value =
        (_controller.value - details.delta.dx / _actionWidth).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    final double velocity = details.primaryVelocity ?? 0;
    final double target;
    if (velocity < -250) {
      target = 1;
    } else if (velocity > 250) {
      target = 0;
    } else {
      target = _controller.value > 0.45 ? 1 : 0;
    }
    _controller.animateTo(target,
        duration: _animDuration, curve: Curves.easeOutCubic);
  }

  void _onDragCancel() {
    final double target = _controller.value > 0.45 ? 1 : 0;
    _controller.animateTo(target,
        duration: _animDuration, curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final Widget card = widget.builder(context, _handleTap);
    return ClipRRect(
      borderRadius: BorderRadius.circular(orcaRadiusLg),
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: Container(
              alignment: Alignment.centerRight,
              color: const Color(0xFFFDECEC),
              child: SizedBox(
                width: _actionWidth,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: _handleDelete,
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Icon(Icons.delete_outline_rounded,
                            color: orcaDestructive, size: 22),
                        SizedBox(height: 4),
                        Text('删除',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: orcaDestructive)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _controller,
            builder: (BuildContext context, Widget? child) =>
                Transform.translate(
              offset: Offset(-_controller.value * _actionWidth, 0),
              child: child,
            ),
            // 手势层放进 Transform 内部，卡片滑开后右侧露出的按钮区域才能点到
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: _onDragStart,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              onHorizontalDragCancel: _onDragCancel,
              child: card,
            ),
          ),
        ],
      ),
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
  bool _selectAllMatching = false;
  final TextEditingController searchController = TextEditingController();
  Map<String, Map<String, Object?>> _reviewRecords =
      <String, Map<String, Object?>>{};
  int _lastReviewedToday = -1;
  String searchQuery = '';
  String? activeTag;

  /// 3 万张卡时避免每次 rebuild 都全量扫描/排序：按版本号缓存筛选结果与标签。
  List<StudyCard>? _cachedFiltered;
  List<String>? _cachedTags;
  int _cachedCardRevision = -1;
  String _cachedQuery = '';
  String? _cachedTag;
  int _pageOffset = 0;
  int _matchedCount = 0;
  bool _loadingPage = false;
  String? _pageError;
  int _requestId = 0;
  final ScrollController _cardsScroll = ScrollController();
  final Map<int, List<StudyCard>> _scrollPages = {};
  final Set<int> _pendingPages = {};
  int _visibleRows = 0;
  int _queryGeneration = 0;
  bool _hasMore = true;
  @override
  void initState() {
    super.initState();
    _cardsScroll.addListener(() {
      if (_cardsScroll.position.extentAfter < 600 &&
          !_loadingPage &&
          _hasMore) {
        _pageOffset = _visibleRows;
        _loadPage(append: true);
      }
    });
  }

  Future<void> _loadPage({bool append = false}) async {
    final request = ++_requestId;
    final generation = _queryGeneration;
    final query = searchQuery.trim();
    final tag = activeTag;
    final offset = append ? _pageOffset : 0;
    setState(() {
      _loadingPage = true;
      _pageError = null;
    });
    try {
      final rows = await store.page(search: query, tag: tag, offset: offset);
      final count = await store.repository.count(search: query, tag: tag);
      if (!mounted || request != _requestId || generation != _queryGeneration) {
        return;
      }
      setState(() {
        if (!append) _scrollPages.clear();
        _scrollPages[offset ~/ 30] = rows;
        while (_scrollPages.length > 3) {
          _scrollPages.remove(_scrollPages.keys.first);
        }
        _cachedFiltered = rows;
        _matchedCount = count;
        _visibleRows = offset + rows.length;
        _hasMore = _visibleRows < count;
        _loadingPage = false;
      });
      await _loadReviewRecords();
    } catch (error) {
      if (mounted && request == _requestId) {
        setState(() {
          _loadingPage = false;
          _cachedFiltered = const <StudyCard>[];
          _pageError = '读取资料失败：$error';
        });
      }
    }
  }

  Future<void> _reloadScrollPage(int page) async {
    if (!_pendingPages.add(page)) return;
    final generation = _queryGeneration;
    final query = searchQuery.trim();
    final tag = activeTag;
    try {
      final rows = await store.page(search: query, tag: tag, offset: page * 30);
      if (!mounted || generation != _queryGeneration) return;
      setState(() {
        _scrollPages[page] = rows;
        while (_scrollPages.length > 3) {
          final victim = _scrollPages.keys.firstWhere((key) => key != page);
          _scrollPages.remove(victim);
        }
      });
    } catch (error) {
      if (mounted && generation == _queryGeneration) {
        setState(() => _pageError = '读取资料失败：$error');
      }
    } finally {
      if (generation == _queryGeneration) _pendingPages.remove(page);
    }
  }

  Widget _scrollCard(BuildContext context, int index) {
    if (index == _visibleRows) {
      return Center(
          child: Text(_loadingPage
              ? '正在加载…'
              : _hasMore
                  ? '继续滑动加载更多'
                  : '没有更多资料'));
    }
    final page = index ~/ 30;
    final rows = _scrollPages[page];
    final item = index % 30;
    if (rows != null && item < rows.length) {
      return _buildCardItem(context, rows[item]);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_scrollPages.containsKey(page)) _reloadScrollPage(page);
    });
    return const SizedBox(
        height: 180, child: Center(child: CircularProgressIndicator()));
  }

  HuanriStore get store => widget.store;

  /// 读取原生侧各卡片「已记住」后的 nextVisibleAt，用于卡片库展示下次出现时间。
  Future<void> _loadReviewRecords() async {
    final request = _requestId;
    try {
      final rows = await store.repository.db.query('review_records',
          limit: 60,
          where: (_cachedFiltered?.isNotEmpty ?? false)
              ? 'card_id IN (${List.filled(_cachedFiltered!.length, '?').join(',')})'
              : '0',
          whereArgs: _cachedFiltered?.map((c) => c.id).toList() ?? []);
      final Map<String, Object?> raw = {
        for (final row in rows)
          '${row['card_id']}': <String, Object?>{
            'reviewCount': row['review_count'],
            'lastRememberedAt': row['last_remembered_at'],
            'intervalMs': row['interval_ms'],
            'nextVisibleAt': row['next_visible_at']
          }
      };
      final Map<String, Map<String, Object?>> parsed =
          <String, Map<String, Object?>>{};
      raw.forEach((String key, Object? value) {
        if (value is Map<Object?, Object?>) {
          parsed[key] = <String, Object?>{
            for (final MapEntry<Object?, Object?> entry in value.entries)
              '${entry.key}': entry.value,
          };
        }
      });
      if (!mounted || request != _requestId) return;
      setState(() => _reviewRecords = parsed);
    } catch (_) {
      // 非 Android 环境或原生通道不可用时忽略，不影响卡片列表。
    }
  }

  /// 卡片「下次约多久再出现」提示；没有记录或已到期时返回 null。
  String? _nextReviewLabel(int cardId) {
    final Map<String, Object?>? record = _reviewRecords['$cardId'];
    if (record == null) return null;
    final Object? rawNext = record['nextVisibleAt'];
    if (rawNext is! num) return null;
    final int remainMs =
        rawNext.toInt() - DateTime.now().millisecondsSinceEpoch;
    if (remainMs <= 0) return null;
    final Object? rawCount = record['reviewCount'];
    final int reviewCount = rawCount is num ? rawCount.toInt() : 1;
    return '第 $reviewCount 次记住 · 下次约 ${_formatRemain(remainMs)}后出现';
  }

  String _formatRemain(int remainMs) {
    if (remainMs < 60000) return '${(remainMs / 1000).ceil()} 秒';
    final int minutes = (remainMs / 60000).ceil();
    if (minutes < 60) return '$minutes 分钟';
    final int hours = (minutes / 60).ceil();
    if (hours < 24) return '$hours 小时';
    return '${(hours / 24).ceil()} 天';
  }

  List<String> get allTags {
    final int revision = store.cardRevision;
    final List<String>? cached = _cachedTags;
    if (cached != null && _cachedCardRevision == revision) return cached;
    final List<String> tags = [
      ...store.tags,
      if (store.tagCounts.containsKey('')) ''
    ];
    _cachedTags = tags;
    return tags;
  }

  List<StudyCard> get filteredCards {
    final String query = searchQuery.trim().toLowerCase();
    final int revision = store.cardRevision;
    final List<StudyCard>? cached = _cachedFiltered;
    if (_loadingPage &&
        _cachedQuery == query &&
        _cachedTag == activeTag &&
        _cachedCardRevision == revision) {
      return cached ?? const <StudyCard>[];
    }
    if (cached != null &&
        _cachedCardRevision == revision &&
        _cachedQuery == query &&
        _cachedTag == activeTag) {
      return cached;
    }
    if (_cachedQuery != query || _cachedTag != activeTag) {
      _pageOffset = 0;
      _selectAllMatching = false;
      selectedCardIds.clear();
    }
    _cachedCardRevision = revision;
    _cachedQuery = query;
    _cachedTag = activeTag;
    _queryGeneration++;
    _pendingPages.clear();
    _scrollPages.clear();
    _visibleRows = 0;
    _hasMore = true;
    _cachedFiltered = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadPage();
    });
    return const <StudyCard>[];
  }

  @override
  void dispose() {
    _cardsScroll.dispose();
    searchController.dispose();
    super.dispose();
  }

  Future<void> _deleteCategory() async {
    final tag = activeTag;
    if (tag == null) return;
    final count = await store.repository.count(tag: tag);
    if (!mounted) return;
    final String deletedCollection = tag.isEmpty ? '未分类' : '$tag集';
    final List<String> remainingTags = store.tagCounts.keys
        .where((String value) => value != tag)
        .toList(growable: false);
    final List<StudyRule> rulesToReassign = store.rules.where((StudyRule rule) {
      if (rule.source != ContentSource.collection ||
          rule.effectiveCollections.contains('全部卡片')) {
        return false;
      }
      final List<String> surviving = rule.effectiveCollections
          .where((String name) => remainingTags.any((String value) =>
              name == '未分类'
                  ? value.isEmpty
                  : value.isNotEmpty &&
                      (name.contains(value) || value.contains(name))))
          .toList();
      return surviving.isEmpty &&
          rule.effectiveCollections.contains(deletedCollection);
    }).toList();
    final int referencedRules = rulesToReassign.length;
    final int fixedReferences = await Future.wait<StudyCard?>(
      store.rules
          .where((StudyRule rule) => rule.source == ContentSource.fixed)
          .map((StudyRule rule) => store.cardById(rule.fixedCardId ?? -1)),
    ).then((List<StudyCard?> cards) =>
        cards.where((StudyCard? card) => card?.tag == tag).length);
    if (!mounted) return;
    final label = tag.isEmpty ? '未分类' : tag;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: Text('删除整个分类“$label”？'),
                content: Text(
                    '将永久删除此分类的全部 $count 条资料及其收藏、笔记和学习记录，包含尚未加载的资料。每条资料只有一个分类，名称中的分隔符不拆成多个分类；$referencedRules 条引用此分类且没有其他存续分类的规则将改为随机取卡；$fixedReferences 条固定卡引用也将改为随机取卡。此操作不能撤销。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text('确认删除 $count 条'))
                ]));
    if (confirmed != true || !mounted) return;
    await store.deleteMatching(tag: tag);
    if (mounted) {
      setState(() {
        activeTag = null;
        selectedCardIds.clear();
        _selectAllMatching = false;
      });
    }
  }

  Future<void> _deleteSelected() async {
    if (selectedCardIds.isEmpty && !_selectAllMatching) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('删除所选卡片？'),
        content: Text(
            '将删除 ${_selectAllMatching ? _matchedCount : selectedCardIds.length} 张卡片。受影响的固定卡片规则会改为随机抽取。'),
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
    if (_selectAllMatching) {
      await store.deleteMatching(search: searchQuery.trim(), tag: activeTag);
    } else {
      await store.removeCards(selectedCardIds);
    }
    if (mounted) {
      setState(() {
        selectedCardIds.clear();
        _selectAllMatching = false;
      });
    }
  }

  Future<void> _editCard(BuildContext context, [StudyCard? card]) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (BuildContext context) =>
          CardFormPage(store: store, original: card),
    ));
  }

  /// 视频刷题入口：全屏沉浸式刷资料，正常返回资料页。
  Future<void> _openVideoFeed() async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (BuildContext context) => QuizPage(store: store, showBack: true),
    ));
  }

  Widget _toolbarButton(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(orcaRadiusSm),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: orcaSecondary,
          borderRadius: BorderRadius.circular(orcaRadiusSm),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 15, color: ink),
            const SizedBox(width: 4),
            Text(label,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w500, color: ink)),
          ],
        ),
      ),
    );
  }

  Widget _buildCardItem(BuildContext context, StudyCard card) {
    final bool selected =
        _selectAllMatching || selectedCardIds.contains(card.id);
    final bool selecting = _selectAllMatching || selectedCardIds.isNotEmpty;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(orcaRadiusLg),
        onTap: () {
          if (selecting) {
            setState(() {
              if (_selectAllMatching) {
                _selectAllMatching = false;
                selectedCardIds
                  ..clear()
                  ..addAll((_cachedFiltered ?? []).map((c) => c.id));
              }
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
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 标签行：分类 pill + 类型 + 多选圈
              Row(
                children: <Widget>[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: orcaSecondary,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      card.tag.isEmpty ? '未分类' : card.tag,
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: ink),
                    ),
                  ),
                  const Spacer(),
                  if (selecting)
                    Icon(
                      selected
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked,
                      color: selected ? ink : muted,
                      size: 20,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Builder(builder: (BuildContext context) {
                // 列表预览直接显示整条内容（含答案区，不再 strip），超出由 maxLines 裁剪
                final String preview = card.front;
                return MarkdownView(
                  preview.trim().isEmpty ? '（正文为空）' : preview,
                  fontSize: 15,
                  maxLines: 4,
                );
              }),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  const Icon(Icons.link_rounded, size: 14, color: muted),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text('被 ${store.referenceCountFor(card)} 条规则引用',
                        style: const TextStyle(fontSize: 12, color: muted)),
                  ),
                ],
              ),
              if (_nextReviewLabel(card.id) case final String reviewLabel) ...[
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    const Icon(Icons.schedule_rounded, size: 13, color: muted),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(reviewLabel,
                          style: const TextStyle(fontSize: 12, color: muted)),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (BuildContext context, Widget? child) {
        if (store.reviewedToday != _lastReviewedToday) {
          _lastReviewedToday = store.reviewedToday;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _loadReviewRecords();
          });
        }
        final List<StudyCard> cards = filteredCards;
        final int total = store.cardCount;
        return Column(
          children: <Widget>[
            // 顶部栏
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                children: <Widget>[
                  if (widget.showBack)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back_rounded, size: 21),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                            minWidth: 34,
                            minHeight: 34,
                            maxWidth: 34,
                            maxHeight: 34),
                        style: IconButton.styleFrom(
                          foregroundColor: ink,
                          shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(orcaRadiusSm)),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                            selectedCardIds.isEmpty
                                ? '资料'
                                : '已选 ${selectedCardIds.length} 张',
                            style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                                color: ink,
                                letterSpacing: -0.2)),
                        const SizedBox(height: 2),
                        Text('$total 条资料 · 今日已复习 ${store.reviewedToday} 条',
                            style: const TextStyle(fontSize: 12, color: muted)),
                      ],
                    ),
                  ),
                  if (selectedCardIds.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() {
                        selectedCardIds.clear();
                        _selectAllMatching = false;
                      }),
                      child: const Text('取消'),
                    )
                  else ...<Widget>[
                    _toolbarButton(
                      Icons.inventory_2_outlined,
                      '资料包',
                      () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                              builder: (BuildContext context) =>
                                  ContentPackPage(store: store))),
                    ),
                    const SizedBox(width: 6),
                    _toolbarButton(
                      Icons.upload_file_rounded,
                      '导入',
                      () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                              builder: (BuildContext context) =>
                                  BatchImportPage(store: store))),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      onPressed: () => _editCard(context),
                      tooltip: '新建资料',
                      icon: const Icon(Icons.add_rounded, size: 20),
                      style: IconButton.styleFrom(
                        backgroundColor: orcaPrimary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(34, 34),
                        maximumSize: const Size(34, 34),
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(orcaRadiusSm)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // 视频入口：点进全屏刷题页（原「视频」tab 收进资料页）
            if (selectedCardIds.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Material(
                  color: orcaForeground,
                  borderRadius: BorderRadius.circular(orcaRadiusLg),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(orcaRadiusLg),
                    onTap: _openVideoFeed,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                      child: Row(children: <Widget>[
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(orcaRadiusSm),
                          ),
                          child: const Icon(Icons.play_arrow_rounded,
                              color: Colors.white, size: 21),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text('视频刷题',
                                  style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white)),
                              SizedBox(height: 2),
                              Text('全屏沉浸式刷资料 · 上滑切换 · 收藏 / 笔记',
                                  style: TextStyle(
                                      fontSize: 11, color: Colors.white70)),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded,
                            color: Colors.white70, size: 20),
                      ]),
                    ),
                  ),
                ),
              ),
            // 搜索框
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: OrcaInput(
                controller: searchController,
                onChanged: (String value) =>
                    setState(() => searchQuery = value),
                hintText: '搜索资料内容或标签',
                prefixIcon: const Icon(Icons.search_rounded, size: 19),
                suffixIcon: searchQuery.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          searchController.clear();
                          setState(() => searchQuery = '');
                        },
                      ),
              ),
            ),
            if (allTags.isNotEmpty)
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: orcaChip('全部 ($total)',
                          selected: activeTag == null,
                          onSelected: () => setState(() => activeTag = null)),
                    ),
                    for (final String tag in allTags)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => activeTag = tag),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              orcaChip(
                                '${tag.isEmpty ? '未分类' : tag} (${store.tagCounts[tag] ?? 0})',
                                selected: activeTag == tag,
                                onSelected: () =>
                                    setState(() => activeTag = tag),
                              ),
                              if (activeTag == tag)
                                IconButton(
                                  tooltip:
                                      '删除整个分类（${store.tagCounts[tag] ?? 0} 条）',
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints(
                                      minWidth: 30, minHeight: 30),
                                  onPressed: _deleteCategory,
                                  icon: const Icon(Icons.delete_outline_rounded,
                                      size: 16),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            if (_loadingPage) const LinearProgressIndicator(),
            if (_pageError != null)
              TextButton(
                  onPressed: _loadPage, child: Text('$_pageError · 点击重试')),
            Expanded(
              child: total == 0
                  ? EmptyState(
                      icon: Icons.library_books_outlined,
                      title: '资料库还是空的',
                      subtitle: '先加一条资料试试，把碎片时间留给自己',
                      actionLabel: '新建资料',
                      onPressed: () => _editCard(context),
                    )
                  : cards.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(Icons.search_off_rounded,
                                    size: 36, color: muted),
                                SizedBox(height: 12),
                                Text('没有匹配的资料',
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: ink)),
                                SizedBox(height: 4),
                                Text('换个关键词或标签试试',
                                    style:
                                        TextStyle(fontSize: 12, color: muted)),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: _cardsScroll,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                          itemCount: _visibleRows + 1,
                          separatorBuilder: (BuildContext context, int index) =>
                              const SizedBox(height: 10),
                          itemBuilder: _scrollCard,
                        ),
            ),
            if (selectedCardIds.isNotEmpty)
              Container(
                decoration: const BoxDecoration(
                  color: orcaBackground,
                  border: Border(top: BorderSide(color: orcaBorder)),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Row(children: <Widget>[
                      TextButton(
                        onPressed: () => setState(() {
                          if (_selectAllMatching) {
                            selectedCardIds.clear();
                            _selectAllMatching = false;
                          } else {
                            _selectAllMatching = true;
                            selectedCardIds
                              ..clear()
                              ..addAll(cards.map((StudyCard card) => card.id));
                          }
                        }),
                        child: Text(_selectAllMatching ? '取消全选' : '全选筛选结果'),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: _deleteSelected,
                        icon:
                            const Icon(Icons.delete_outline_rounded, size: 18),
                        label: Text(
                            '删除所选 (${_selectAllMatching ? _matchedCount : selectedCardIds.length})'),
                      ),
                    ]),
                  ),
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

  /// 用系统浏览器打开 GitHub 仓库（确认后通过 url_launcher 的 externalApplication 模式离开 App）。
  Future<void> _openGitHub() async {
    final bool opened = await confirmAndOpenUrl(context, huanriGitHubUrl);
    if (!opened && mounted) {
      showInfo(context, '无法打开浏览器', '请手动在浏览器访问：\n$huanriGitHubUrl');
    }
  }

  Future<void> _pickQuietHour({required bool isStart}) async {
    final int current =
        isStart ? widget.store.quietStartHour : widget.store.quietEndHour;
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
                      fontSize: 14,
                      color: hour == current ? ink : ink,
                      fontWeight:
                          hour == current ? FontWeight.w600 : FontWeight.w400)),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await widget.store.setQuietHours(
        startHour: isStart ? picked : null, endHour: isStart ? null : picked);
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
        final int total = widget.store.cardCount;
        final int mastered = widget.store.masteredCount;
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
          children: <Widget>[
            const Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(
                  child: Text('我的',
                      style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          color: ink,
                          letterSpacing: -0.3)),
                ),
                Text('设置与权限', style: TextStyle(fontSize: 12, color: muted)),
              ],
            ),
            const SizedBox(height: 16),
            // 学习概览
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: orcaSecondary,
                            borderRadius: BorderRadius.circular(orcaRadiusSm),
                          ),
                          child: const Icon(Icons.wb_sunny_outlined,
                              color: ink, size: 19),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text('学习概览',
                                  style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: ink)),
                              SizedBox(height: 2),
                              Text('保持轻松节奏，每天记一点',
                                  style: TextStyle(fontSize: 12, color: muted)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: <Widget>[
                        _statItem('${widget.store.reviewedToday}', '今日复习'),
                        _statDivider(),
                        _statItem('${widget.store.streakDays}', '连续天数'),
                        _statDivider(),
                        _statItem(
                            total == 0
                                ? '0%'
                                : '${(mastered * 100 / total).round()}%',
                            '已掌握'),
                      ],
                    ),
                    const SizedBox(height: 14),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: total == 0 ? 0 : mastered / total,
                        minHeight: 4,
                        backgroundColor: orcaSecondary,
                        color: orcaPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('已掌握 $mastered / $total 条资料',
                        style: const TextStyle(fontSize: 12, color: muted)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            const SectionTitle('免打扰'),
            const SizedBox(height: 8),
            Card(
              child: Column(children: <Widget>[
                SwitchListTile(
                  value: widget.store.quietHoursEnabled,
                  onChanged: (bool value) =>
                      widget.store.setQuietHours(enabled: value),
                  title: const Text('开启免打扰时段',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: ink)),
                  subtitle: const Text('该时段内不弹任何广告，也不推送通知',
                      style: TextStyle(fontSize: 12, color: muted)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                ),
                const Divider(height: 1, color: orcaBorder),
                _settingRow(
                  title: '开始时间',
                  trailing: '${widget.store.quietStartHour}:00',
                  enabled: widget.store.quietHoursEnabled,
                  onTap: () => _pickQuietHour(isStart: true),
                ),
                const Divider(height: 1, indent: 16, color: orcaBorder),
                _settingRow(
                  title: '结束时间',
                  trailing: '${widget.store.quietEndHour}:00',
                  enabled: widget.store.quietHoursEnabled,
                  onTap: () => _pickQuietHour(isStart: false),
                ),
              ]),
            ),
            const SizedBox(height: 24),
            const SectionTitle('启动'),
            const SizedBox(height: 8),
            Card(
              child: SwitchListTile(
                value: bootAutoStart,
                onChanged: (bool value) async {
                  await bridge.setBootAutoStart(value);
                  if (mounted) setState(() => bootAutoStart = value);
                },
                title: const Text('开机自动启动',
                    style: TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500, color: ink)),
                subtitle: const Text('重启手机后自动恢复监控服务，无需再手动开启',
                    style: TextStyle(fontSize: 12, color: muted)),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              ),
            ),
            const SizedBox(height: 24),
            const SectionTitle('权限状态'),
            const SizedBox(height: 8),
            Card(
              child: Column(children: <Widget>[
                ListTile(
                    leading:
                        const Icon(Icons.tune_rounded, color: muted, size: 20),
                    title: const Text('为什么要这些权限 / 开启步骤',
                        style: TextStyle(fontSize: 14, color: ink)),
                    subtitle: const Text('外部安装的应用要先「允许受限设置」，按步骤来',
                        style: TextStyle(fontSize: 12, color: muted)),
                    trailing: const Icon(Icons.chevron_right_rounded,
                        color: muted, size: 18),
                    onTap: () async {
                      final PermissionSnapshot snapshot =
                          await PermissionSnapshot.read(bridge);
                      if (!context.mounted) return;
                      await showPermissionGuide(context,
                          bridge: bridge, snapshot: snapshot);
                      await _refreshStatus();
                    }),
                const Divider(height: 1, indent: 50, color: orcaBorder),
                PermissionRow(
                    icon: Icons.query_stats_rounded,
                    label: '使用情况访问权限',
                    enabled: usageAccess,
                    onPressed: () => _openPermission(bridge.openUsageSettings)),
                const Divider(height: 1, indent: 50, color: orcaBorder),
                PermissionRow(
                    icon: Icons.accessibility_new_rounded,
                    label: '无障碍备用触发',
                    enabled: accessibilityFallback,
                    statusLabel: accessibilityFallback ? '已开启' : '去启用',
                    onPressed: _enableAccessibilityFallback),
                const Divider(height: 1, indent: 50, color: orcaBorder),
                PermissionRow(
                    icon: Icons.layers_outlined,
                    label: '悬浮窗权限',
                    enabled: overlayAccess,
                    onPressed: () =>
                        _openPermission(bridge.openOverlaySettings)),
                const Divider(height: 1, indent: 50, color: orcaBorder),
                PermissionRow(
                    icon: Icons.notifications_none_rounded,
                    label: '提醒通知权限',
                    enabled: notificationAccess,
                    onPressed: () => bridge.requestNotificationPermission()),
                const Divider(height: 1, indent: 50, color: orcaBorder),
                PermissionRow(
                    icon: Icons.bolt_outlined,
                    label: '自启动权限',
                    enabled: false,
                    statusLabel: '查看说明',
                    onPressed: () => showInfo(context, '自启动权限',
                        '部分 Android 厂商会在电池或应用管理中提供自启动设置。请允许“广告学习法”在后台运行。')),
                const Divider(height: 1, indent: 50, color: orcaBorder),
                PermissionRow(
                    icon: Icons.battery_saver_outlined,
                    label: '电池优化白名单',
                    enabled: batteryExemption,
                    onPressed: () =>
                        _openPermission(bridge.openBatterySettings)),
              ]),
            ),
            const SizedBox(height: 24),
            const SectionTitle('更多'),
            const SizedBox(height: 8),
            Card(
              child: Column(children: <Widget>[
                ListTile(
                    leading: const Icon(Icons.info_outline_rounded,
                        color: muted, size: 20),
                    title: const Text('关于广告学习法',
                        style: TextStyle(fontSize: 14, color: ink)),
                    trailing: const Icon(Icons.chevron_right_rounded,
                        color: muted, size: 18),
                    onTap: () => showInfo(context, '广告学习法',
                        '把广告抓注意力的手法用在学习上：你打开 App 的那一刻，就是学习的一刻。')),
                const Divider(height: 1, indent: 50, color: orcaBorder),
                ListTile(
                  leading:
                      const Icon(Icons.code_rounded, color: muted, size: 20),
                  title: const Text('GitHub 开源仓库',
                      style: TextStyle(fontSize: 14, color: ink)),
                  subtitle: const Text('查看源码与更新日志，用浏览器打开',
                      style: TextStyle(fontSize: 12, color: muted)),
                  trailing: const Icon(Icons.open_in_new_rounded,
                      color: muted, size: 18),
                  onTap: _openGitHub,
                ),
                const Divider(height: 1, indent: 50, color: orcaBorder),
                ListTile(
                    leading: const Icon(Icons.feedback_outlined,
                        color: muted, size: 20),
                    title: const Text('意见反馈',
                        style: TextStyle(fontSize: 14, color: ink)),
                    trailing: const Icon(Icons.chevron_right_rounded,
                        color: muted, size: 18),
                    onTap: () => showInfo(context, '意见反馈', '反馈入口将在后续版本接入。')),
              ]),
            ),
          ],
        );
      },
    );
  }

  Widget _statItem(String value, String label) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(value,
              style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: ink,
                  letterSpacing: -0.2)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 12, color: muted)),
        ],
      ),
    );
  }

  Widget _statDivider() {
    return Container(
      width: 1,
      height: 30,
      margin: const EdgeInsets.symmetric(horizontal: 12),
      color: orcaBorder,
    );
  }

  Widget _settingRow({
    required String title,
    required String trailing,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return ListTile(
      dense: true,
      enabled: enabled,
      title: Text(title,
          style: TextStyle(fontSize: 14, color: enabled ? ink : muted)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(trailing,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: enabled ? muted : muted.withValues(alpha: 0.6))),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded,
              size: 18, color: enabled ? muted : muted.withValues(alpha: 0.4)),
        ],
      ),
      onTap: enabled ? onTap : null,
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
  List<String>? _cachedCollections;
  int _cachedCollectionsRevision = -1;
  List<String> get availableCollections {
    final int revision = widget.store.cardRevision;
    final List<String>? cached = _cachedCollections;
    if (cached != null && _cachedCollectionsRevision == revision) return cached;
    final List<String> tags = widget.store.tags;
    final bool hasUntagged = widget.store.tagCounts.containsKey('');
    final List<String> result = <String>[
      ...tags.map<String>((String tag) => '$tag集'),
      if (hasUntagged) '未分类',
      '全部卡片',
    ];
    _cachedCollections = result;
    _cachedCollectionsRevision = revision;
    return result;
  }

  late String appName;
  late String appPackageName;
  late List<String> appPackageNames;
  late List<String> appDisplayNames;
  late List<RuleMode> modes;
  late ContentSource source;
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
    final String firstTag = widget.store.tags.firstOrNull ?? '';
    collectionName =
        rule?.collectionName ?? (firstTag.isEmpty ? '全部卡片' : '$firstTag集');
    selectedCollections =
        List<String>.of(rule?.effectiveCollections ?? <String>[collectionName]);
    fixedCardId = rule?.fixedCardId;
    if (fixedCardId != null) {
      widget.store.cardById(fixedCardId!).then((card) {
        if (mounted) setState(() => _selectedFixedCard = card);
      });
    }
    // 应用列表改为懒加载：进入编辑页不再预拉取（会卡顿），
    // 只在用户点「选择」时加载，并全局缓存供下次秒开。
  }

  void _toggleMode(TriggerType type) {
    setState(() {
      final int index = modes.indexWhere((RuleMode mode) => mode.type == type);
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
      final int index = modes.indexWhere((RuleMode mode) => mode.type == type);
      if (index < 0) return;
      modes[index] = modes[index]
          .withConfig(<String, Object?>{...modes[index].config, ...patch});
    });
    _sheetRefresh?.call();
  }

  /// 模式卡片上的一行摘要（配置不再内联展开）。
  String _modeSummary(RuleMode mode) {
    switch (mode.type) {
      case TriggerType.onOpen:
        final int cooldown = mode.intOf('cooldownSeconds', 60);
        return '冷却 ${cooldown <= 0 ? '不限' : '$cooldown 秒'} · '
            '${mode.closeSummary}';
      case TriggerType.afterMinutes:
        final bool continuous = mode.config['usageStyle'] == 'continuous';
        return '使用满 ${mode.intOf('minutes', 30)} 分钟 · '
            '${continuous ? '本次连续' : '今日累计'} · ${mode.closeSummary}';
      case TriggerType.notification:
        final int dailyLimit = mode.intOf('dailyLimit', 8);
        return '首推 ${mode.intOf('delayMinSeconds', 60) ~/ 60}-'
            '${mode.intOf('delayMaxSeconds', 300) ~/ 60} 分钟 · '
            '每 ${mode.intOf('intervalMinutes', 20)} 分钟 · '
            '每天 ${dailyLimit <= 0 ? '不限' : '$dailyLimit 条'} · '
            '${mode.closeSummary}';
      case TriggerType.floating:
        final int dailyLimit = mode.intOf('dailyLimit', 8);
        return '首飘 ${mode.intOf('delayMinSeconds', 60) ~/ 60}-'
            '${mode.intOf('delayMaxSeconds', 300) ~/ 60} 分钟 · '
            '每 ${mode.intOf('intervalMinutes', 20)} 分钟 · '
            '每天 ${dailyLimit <= 0 ? '不限' : '$dailyLimit 个'} · '
            '${_bubbleStyleLabel(_bubbleStyle(mode))}';
      case TriggerType.revive:
        return '连续用满 ${mode.intOf('minutes', 60)} 分钟 · '
            '${mode.closeSummary}';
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
      backgroundColor: orcaBackground,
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
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: orcaBorder,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(children: <Widget>[
                        Icon(type.icon, size: 20, color: ink),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(type.label,
                              style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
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
                        if (type == TriggerType.notification ||
                            type == TriggerType.floating)
                          _modePermissionStatus(type),
                        const Divider(height: 20, color: orcaBorder),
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

  Widget _modePermissionStatus(TriggerType type) {
    final bool notificationMode = type == TriggerType.notification;
    return FutureBuilder<List<bool>>(
      future: Future.wait<bool>(<Future<bool>>[
        if (notificationMode) bridge.hasNotificationPermission(),
        if (!notificationMode) bridge.hasOverlayPermission(),
        if (notificationMode) bridge.hasNotificationChannelEnabled(),
      ]),
      builder: (BuildContext context, AsyncSnapshot<List<bool>> snapshot) {
        final bool runtimeGranted = snapshot.data?.firstOrNull ?? false;
        final bool channelGranted = notificationMode &&
                snapshot.data != null &&
                snapshot.data!.length > 1
            ? snapshot.data![1]
            : false;
        final bool granted =
            runtimeGranted && (!notificationMode || channelGranted);
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(children: <Widget>[
                  Icon(
                      granted ? Icons.check_circle_outline : Icons.info_outline,
                      size: 17,
                      color: granted ? orcaPrimary : muted),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(
                    '${notificationMode ? '广告通知权限' : '悬浮窗权限'}：${snapshot.connectionState != ConnectionState.done ? '检测中' : granted ? '已开启' : '未开启'}',
                    style: const TextStyle(fontSize: 13, color: ink),
                  )),
                  TextButton(
                    onPressed: () async {
                      if (notificationMode) {
                        if (!runtimeGranted) {
                          await bridge.requestNotificationPermission();
                        } else {
                          await bridge.openAdNotificationSettings();
                        }
                      } else {
                        await bridge.openOverlaySettings();
                      }
                      _sheetRefresh?.call();
                    },
                    child: Text(
                        notificationMode && runtimeGranted ? '检查广告渠道' : '去开启'),
                  ),
                ]),
                if (notificationMode && runtimeGranted && !channelGranted)
                  const Text('部分厂商无法精确读取渠道状态，请手动确认；按钮会打开广告渠道设置，无法直达时回退到应用通知页。',
                      style: TextStyle(fontSize: 12, color: muted)),
              ]),
        );
      },
    );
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
          color: on ? orcaBackground : orcaSidebar,
          borderRadius: BorderRadius.circular(orcaRadius),
          border: Border.all(
              color: on
                  ? orcaForeground
                  : (usable ? orcaBorder : const Color(0xFFEDEDED)),
              width: on ? 1.4 : 1),
        ),
        child: Column(children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(orcaRadius),
            onTap: () => _openModeConfigSheet(type),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: <Widget>[
                Icon(type.icon,
                    size: 18, color: usable ? (on ? ink : muted) : muted),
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
                                  color: usable ? ink : muted)),
                          if (!usable) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: orcaSecondary,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text('开发中',
                                  style: TextStyle(fontSize: 10, color: muted)),
                            ),
                          ],
                        ]),
                        const SizedBox(height: 2),
                        Text(type.description,
                            style: const TextStyle(fontSize: 12, color: muted)),
                      ]),
                ),
                Icon(
                    on
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked,
                    size: 20,
                    color: on ? ink : muted),
              ]),
            ),
          ),
          if (on && usable)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(children: <Widget>[
                const Icon(Icons.tune_rounded, size: 13, color: muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(_modeSummary(mode),
                      style: const TextStyle(fontSize: 12, color: muted)),
                ),
                const Icon(Icons.chevron_right_rounded, size: 16, color: muted),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _buildModeConfig(TriggerType type, RuleMode mode) {
    final Widget body = switch (type) {
      TriggerType.notification ||
      TriggerType.floating =>
        _buildNotificationConfig(type, mode),
      TriggerType.revive => _buildReviveConfig(mode),
      TriggerType.danmaku => _buildDanmakuConfig(mode),
      _ => _buildBasicModeConfig(type, mode),
    };
    final Widget closeSection = type.supportsCloseMethod
        ? _buildCloseConfig(type, mode)
        : const SizedBox.shrink();
    // 「立即测试」放在模式配置里，方便就地验证（绕过延迟与免打扰）
    if (type.available) {
      return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            body,
            if (type.supportsCloseMethod) ...<Widget>[
              const Divider(height: 26, color: orcaBorder),
              closeSection,
            ],
            if (type == TriggerType.floating)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  // 直接展开知识卡（等价悬浮气泡点击后 expandRedPacket），
                  // 用来和「立即测试」配合验证三挂件的点击行为
                  onPressed: () => bridge.expandFloatingCard(),
                  icon: const Icon(Icons.article_outlined, size: 16),
                  label: const Text('直接看知识卡'),
                  style: TextButton.styleFrom(
                    foregroundColor: ink,
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _testAd(type.name, <String, Object?>{
                  ...mode.config,
                  if (type.supportsCloseMethod) ...<String, Object?>{
                    'closeMethod': mode.closeMethod.name,
                    'closeSeconds': mode.closeSeconds,
                  },
                }),
                icon: const Icon(Icons.play_circle_outline_rounded, size: 16),
                label: const Text('立即测试'),
                style: TextButton.styleFrom(
                  foregroundColor: ink,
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
        const Divider(height: 26, color: orcaBorder),
        label('一次显示条数 $count 条'),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          for (final int option in <int>[1, 2, 3, 5, 6])
            orcaChip(
              '$option 条',
              selected: count == option,
              onSelected: () => _updateMode(
                  TriggerType.danmaku, <String, Object?>{'count': option}),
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
          onChanged: (double value) => _updateMode(TriggerType.danmaku,
              <String, Object?>{'fontSize': value.round()}),
        ),
        label('弹幕速度'),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          for (final MapEntry<String, String> entry
              in <String, String>{'1': '慢', '2': '中', '3': '快'}.entries)
            orcaChip(
              entry.value,
              selected: speed == int.tryParse(entry.key),
              onSelected: () => _updateMode(TriggerType.danmaku,
                  <String, Object?>{'speed': int.tryParse(entry.key)}),
            ),
        ]),
        label('显示位置'),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          for (final MapEntry<String, String> entry in <String, String>{
            'full': '全屏',
            'top': '顶部',
            'bottom': '底部'
          }.entries)
            orcaChip(
              entry.value,
              selected: position == entry.key,
              onSelected: () => _updateMode(TriggerType.danmaku,
                  <String, Object?>{'position': entry.key}),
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
              const Text('使用满', style: TextStyle(fontSize: 13, color: ink)),
              const SizedBox(width: 8),
              SizedBox(
                width: 72,
                child: OrcaInput(
                  initialValue: '${mode.minutes}',
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  contentPadding:
                      const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                  onChanged: (String value) {
                    final int? parsed = int.tryParse(value.trim());
                    if (parsed != null && parsed > 0) {
                      _updateMode(type, <String, Object?>{'minutes': parsed});
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              const Text('分钟', style: TextStyle(fontSize: 13, color: ink)),
            ]),
            const SizedBox(height: 10),
          ],
          const Text('再次触发间隔', style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final int seconds in _cooldownOptions(type))
              orcaChip(
                _cooldownLabel(seconds, type),
                selected: mode.cooldownSeconds == seconds,
                onSelected: () => _updateMode(
                    type, <String, Object?>{'cooldownSeconds': seconds}),
              ),
          ]),
          if (type == TriggerType.afterMinutes) ...<Widget>[
            const SizedBox(height: 10),
            _usageStylePicker(type, mode),
          ],
          if (type == TriggerType.afterMinutes)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: mode.config['showContent'] == true,
              onChanged: (bool value) =>
                  _updateMode(type, <String, Object?>{'showContent': value}),
              title: const Text('直接显示资料',
                  style: TextStyle(fontSize: 13, color: ink)),
              subtitle: const Text(
                '关闭时红包里是「恭喜获得学习大礼包」，开启后红包不变、内容换成真实资料',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
          if (type == TriggerType.onOpen ||
              type == TriggerType.afterMinutes) ...[
            const SizedBox(height: 4),
            _buildRestoreAnswerSwitch(type, mode),
          ],
        ]);
  }

  /// 「还原答案区」开关（仅开屏/插屏/全屏模式）：
  /// 关闭时答案区默认模糊遮住、点击切换；开启后答案区按普通正文直接展示。
  Widget _buildRestoreAnswerSwitch(TriggerType type, RuleMode mode) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: mode.restoreAnswerArea,
      onChanged: (bool value) =>
          _updateMode(type, <String, Object?>{'restoreAnswerArea': value}),
      title: const Text('还原答案区', style: TextStyle(fontSize: 13, color: ink)),
      subtitle: const Text(
        '关闭时答案区默认模糊遮住、点击查看；开启后答案区按普通正文直接展示，不模糊、无遮罩、无切换',
        style: TextStyle(fontSize: 12, color: muted),
      ),
    );
  }

  /// 使用时长统计方式选择：今日累计 / 本次连续。
  Widget _usageStylePicker(TriggerType type, RuleMode mode) {
    final String style = '${mode.config['usageStyle'] ?? 'cumulative'}';
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('统计方式', style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            orcaChip(
              '今日累计',
              selected: style != 'continuous',
              onSelected: () => _updateMode(
                  type, <String, Object?>{'usageStyle': 'cumulative'}),
            ),
            orcaChip(
              '本次连续',
              selected: style == 'continuous',
              onSelected: () => _updateMode(
                  type, <String, Object?>{'usageStyle': 'continuous'}),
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

  /// 全屏广告：用满 X 分钟后锁定，再按该模式的关闭方式解锁。
  Widget _buildReviveConfig(RuleMode mode) {
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(children: <Widget>[
            const Text('连续使用满', style: TextStyle(fontSize: 13, color: ink)),
            const SizedBox(width: 8),
            SizedBox(
              width: 72,
              child: OrcaInput(
                initialValue: '${mode.minutes}',
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                onChanged: (String value) {
                  final int? parsed = int.tryParse(value.trim());
                  if (parsed != null && parsed > 0) {
                    _updateMode(TriggerType.revive,
                        <String, Object?>{'minutes': parsed});
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            const Text('分钟后弹出全屏广告', style: TextStyle(fontSize: 13, color: ink)),
          ]),
          const SizedBox(height: 10),
          _usageStylePicker(TriggerType.revive, mode),
          const SizedBox(height: 4),
          _buildRestoreAnswerSwitch(TriggerType.revive, mode),
        ]);
  }

  /// 各模式自己的「关闭方式」：手动 / 倒计时后自动 / 倒计时后可手动。
  Widget _buildCloseConfig(TriggerType type, RuleMode mode) {
    final CloseMethod method = mode.closeMethod;
    final int seconds = mode.closeSeconds;
    final List<int> options = <int>[3, 5, 10, 15, 30, 60];
    if (!options.contains(seconds)) options.add(seconds);
    options.sort();
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 6),
          child: Text(text, style: const TextStyle(fontSize: 12, color: muted)),
        );
    final String hint = switch (method) {
      CloseMethod.manual => '展示后关闭按钮立即可用，点按钮关闭。',
      CloseMethod.automatic => '展示后倒计时 $seconds 秒，倒计时结束自动关闭。',
      CloseMethod.countdownManual => '展示后倒计时 $seconds 秒，期间关闭按钮不可用，结束后可手动关闭。',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        label('关闭方式'),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          for (final CloseMethod option in CloseMethod.values)
            orcaChip(
              option.label,
              selected: method == option,
              onSelected: () => _updateMode(type, <String, Object?>{
                'closeMethod': option.name,
                'closeSeconds': seconds,
              }),
            ),
        ]),
        if (method != CloseMethod.manual) ...<Widget>[
          label('倒计时 $seconds 秒'),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final int option in options)
              orcaChip(
                '$option 秒',
                selected: seconds == option,
                onSelected: () => _updateMode(
                    type, <String, Object?>{'closeSeconds': option}),
              ),
          ]),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(hint,
              style: const TextStyle(fontSize: 12, height: 1.45, color: muted)),
        ),
      ],
    );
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
              orcaChip(
                '${range[0] ~/ 60}-${range[1] ~/ 60} 分钟',
                selected: delayMin == range[0] && delayMax == range[1],
                onSelected: () => _updateMode(type, <String, Object?>{
                  'delayMinSeconds': range[0],
                  'delayMaxSeconds': range[1],
                }),
              ),
          ]),
          label('之后每隔（会随机抖动 ±30%）'),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final int minutes in <int>[10, 20, 30, 60])
              orcaChip(
                '$minutes 分钟',
                selected: interval == minutes,
                onSelected: () => _updateMode(
                    type, <String, Object?>{'intervalMinutes': minutes}),
              ),
          ]),
          label('每天最多'),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final int limit in <int>[4, 8, 12, 20, 0])
              orcaChip(
                limit == 0 ? '不限' : '$limit 条',
                selected: dailyLimit == limit,
                onSelected: () =>
                    _updateMode(type, <String, Object?>{'dailyLimit': limit}),
              ),
          ]),
          // 通知/悬浮现在固定展示真实资料内容，不再需要「直接显示资料」开关
          if (isFloating) ...<Widget>[
            label('气泡样式（收起时长什么样）'),
            Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
              for (final MapEntry<String, String> entry in <String, String>{
                'green': '绿色气泡',
                'pill': '余额胶囊',
                'orangeRound': '橙色计时球',
                'redPacket': '独立红包',
              }.entries)
                orcaChip(
                  entry.value,
                  selected: (_bubbleStyle(mode) == entry.key),
                  onSelected: () => _updateMode(TriggerType.floating,
                      <String, Object?>{'bubbleStyle': entry.key}),
                ),
            ]),
            const SizedBox(height: 4),
            Text(
              _bubbleStyleHint(_bubbleStyle(mode)),
              style: const TextStyle(fontSize: 11, color: muted),
            ),
          ],
        ]);
  }

  /// floating 模式收起态样式：green（默认）/ pill / orangeRound / redPacket。
  String _bubbleStyle(RuleMode mode) {
    final String value = '${mode.config['bubbleStyle'] ?? 'green'}';
    return <String>{'green', 'pill', 'orangeRound', 'redPacket'}.contains(value)
        ? value
        : 'green';
  }

  String _bubbleStyleLabel(String style) => switch (style) {
        'pill' => '余额胶囊',
        'orangeRound' => '橙色计时球',
        _ => '绿色气泡',
      };

  String _bubbleStyleHint(String style) => switch (style) {
        'green' => '「滑1次 得余额」+「滑5次得」按钮，点气泡展开知识卡，点 ✕ 关闭',
        'pill' => '「余额0.11元 >」浅黄胶囊，点胶囊展开知识卡',
        'orangeRound' => '「看02:29 得8000」橙色圆，点圆展开知识卡',
        'redPacket' => '独立显示仓库红包资源，点红包展开知识卡',
        _ => '绿色气泡',
      };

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
    try {
      await widget.store.startMonitoring();
      final testRule = StudyRule(
          id: widget.original?.id ?? -1,
          appName: appName,
          packageName: appPackageName,
          packageNames: appPackageNames,
          appNames: appDisplayNames,
          modes: modes,
          source: source,
          collectionName: collectionName,
          collectionNames: selectedCollections,
          fixedCardId: fixedCardId);
      final bool ok = await bridge
          .testAdMode(mode, {...config, '_testRule': testRule.toJson()});
      if (!mounted) return;
      if (!ok) {
        showInfo(context, '测试失败', '请先在「学习」页开启提醒服务，并确认悬浮窗权限已开启。');
      }
    } catch (error) {
      if (mounted) showInfo(context, '测试失败', '$error');
    }
  }

  Future<void> _chooseApp() async {
    // 首次点击「选择」时才读取应用列表（懒加载），之后走缓存
    if (installedApps.isEmpty) {
      setState(() => loadingApps = true);
      await _loadInstalledApps();
      if (!mounted) return;
    }
    final List<InstalledApplication> apps =
        List<InstalledApplication>.of(installedApps);
    for (int i = 0; i < appPackageNames.length; i++) {
      final String pkg = appPackageNames[i];
      final String label =
          i < appDisplayNames.length ? appDisplayNames[i] : pkg;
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
      backgroundColor: orcaBackground,
      isScrollControlled: true,
      builder: (BuildContext context) => AppPickerSheet(
        apps: apps,
        selectedPackageNames: appPackageNames,
        multiSelect: true,
      ),
    );
    if (selected != null && selected.isNotEmpty) {
      setState(() {
        appPackageNames = selected.map((app) => app.packageName).toList();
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
      backgroundColor: orcaBackground,
      isScrollControlled: true,
      builder: (BuildContext context) => _MultiSelectSheet(
          title: '选择卡片集（可多选）',
          options: ordered,
          initialSelected: selectedCollections),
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
    if (widget.store.cardCount == 0) {
      showInfo(context, '资料库还是空的', '先创建一条资料，再把它设为固定提醒内容。');
      return;
    }
    final StudyCard? selected = await showModalBottomSheet<StudyCard>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext context) => _FixedCardPickerSheet(
        store: widget.store,
        selectedId: fixedCardId,
      ),
    );
    if (selected != null) {
      setState(() {
        fixedCardId = selected.id;
        _selectedFixedCard = selected;
        source = ContentSource.fixed;
      });
    }
  }

  StudyCard? _selectedFixedCard;
  StudyCard? _cardById(int? id) =>
      _selectedFixedCard?.id == id ? _selectedFixedCard : null;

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
      collectionName:
          source == ContentSource.collection && selectedCollections.isNotEmpty
              ? selectedCollections.first
              : collectionName,
      collectionNames: source == ContentSource.collection
          ? selectedCollections
          : const <String>[],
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
        title: Text(widget.original == null ? '新建规则' : '编辑规则'),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
        actions: <Widget>[
          TextButton(onPressed: _save, child: const Text('保存'))
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
        children: <Widget>[
          FormSection(
            title: '目标 App',
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  InkWell(
                      onTap: _chooseApp,
                      borderRadius: BorderRadius.circular(orcaRadius),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(children: <Widget>[
                            InstalledApplicationIcons(
                              packageNames: appPackageNames,
                              fallbackIcon:
                                  StudyRule.iconForPackage(appPackageName),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                                child: Text(
                                    appPackageNames.length > 1
                                        ? '$appName 等 ${appPackageNames.length} 个应用'
                                        : appName,
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500))),
                            const Text('选择',
                                style: TextStyle(color: muted, fontSize: 12)),
                            const SizedBox(width: 2),
                            const Icon(Icons.chevron_right_rounded,
                                size: 18, color: muted)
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
                                color: orcaDestructive, fontSize: 12))),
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
        ],
      ),
      bottomSheet: Container(
        decoration: const BoxDecoration(
          color: orcaBackground,
          border: Border(top: BorderSide(color: orcaBorder)),
        ),
        child: SafeArea(
            child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton(
                        onPressed: _save, child: const Text('保存规则'))))),
      ),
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
  late final Set<String> selected = <String>{...widget.selectedPackageNames};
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
            padding: EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Text('选择要提醒的 App',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OrcaInput(
              controller: searchController,
              onChanged: (String value) => setState(() => query = value),
              hintText: '搜索应用名称或包名',
              prefixIcon: const Icon(Icons.search_rounded, size: 19),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        searchController.clear();
                        setState(() => query = '');
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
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
                        title: Text(app.label,
                            style: const TextStyle(fontSize: 14)),
                        trailing: isSelected
                            ? const Icon(Icons.check_circle_rounded,
                                color: ink, size: 20)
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

/// 「选择一张固定卡片」底部弹层：带搜索框，按正文 / 标签实时过滤可选卡片。
class _FixedCardPickerSheet extends StatefulWidget {
  const _FixedCardPickerSheet({required this.store, this.selectedId});

  final HuanriStore store;
  final int? selectedId;

  @override
  State<_FixedCardPickerSheet> createState() => _FixedCardPickerSheetState();
}

class _FixedCardPickerSheetState extends State<_FixedCardPickerSheet> {
  final TextEditingController queryController = TextEditingController();
  List<StudyCard> visible = [];
  int offset = 0;
  int total = 0;
  int request = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = ++request;
    final query = queryController.text.trim();
    final rows = await widget.store.page(search: query, offset: offset);
    final count = await widget.store.repository.count(search: query);
    if (mounted && id == request) {
      setState(() {
        visible = rows;
        total = count;
      });
    }
  }

  @override
  void dispose() {
    queryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String query = queryController.text.trim().toLowerCase();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.65,
        child: Column(
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('选择一张固定卡片',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: OrcaInput(
                controller: queryController,
                onChanged: (_) {
                  offset = 0;
                  _load();
                },
                hintText: '搜索资料内容或标签',
                prefixIcon: const Icon(Icons.search_rounded, size: 19),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          queryController.clear();
                          offset = 0;
                          _load();
                        },
                      ),
              ),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                  onPressed: offset > 0
                      ? () {
                          offset -= 30;
                          _load();
                        }
                      : null,
                  icon: const Icon(Icons.chevron_left)),
              Text('共 $total 条 · 第 ${offset ~/ 30 + 1} 页'),
              IconButton(
                  onPressed: offset + 30 < total
                      ? () {
                          offset += 30;
                          _load();
                        }
                      : null,
                  icon: const Icon(Icons.chevron_right)),
            ]),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                children: <Widget>[
                  if (visible.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('没有匹配的资料',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: muted)),
                    ),
                  for (final StudyCard card in visible)
                    ListTile(
                      title: Text(card.front,
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(card.tag.isEmpty ? '未分类' : card.tag),
                      trailing: card.id == widget.selectedId
                          ? const Icon(Icons.check_circle_rounded, color: ink)
                          : null,
                      onTap: () => Navigator.pop(context, card),
                    ),
                ],
              ),
            ),
          ],
        ),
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
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: OrcaInput(
              controller: queryController,
              onChanged: (_) => setState(() {}),
              hintText: '搜索卡片集',
              prefixIcon: const Icon(Icons.search_rounded, size: 19),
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
                    title: Text(option, style: const TextStyle(fontSize: 14)),
                    trailing: selected.contains(option)
                        ? const Icon(Icons.check_circle_rounded,
                            color: ink, size: 20)
                        : const Icon(Icons.radio_button_unchecked,
                            color: muted, size: 20),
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

/// 资料编辑页：小米笔记风格的标题行 + 连续单栏正文 + 底部工具栏。
/// 正文始终是 Markdown 源文，答案区用 `::: answer ... :::` 围栏插入。
class _CardFormPageState extends State<CardFormPage> {
  late final TextEditingController contentController;
  late final FocusNode contentFocusNode;
  String tag = '';

  /// 打开已有资料默认先看渲染效果；新建资料仍直接进入编辑。
  bool previewing = false;

  @override
  void initState() {
    super.initState();
    contentController =
        TextEditingController(text: widget.original?.front ?? '');
    contentFocusNode = FocusNode();
    tag = widget.original?.tag ?? '';
    previewing = widget.original != null;
  }

  @override
  void dispose() {
    contentController.dispose();
    contentFocusNode.dispose();
    super.dispose();
  }

  String get _dateLabel {
    final DateTime now = DateTime.now();
    return '${now.month} 月 ${now.day} 日';
  }

  String _deriveTitle(String text) {
    for (final String line in text.split('\n')) {
      String value = line.trim();
      if (value.isEmpty) continue;
      value = value.replaceFirst(RegExp(r'^#{1,6}\s+'), '');
      value = value.replaceFirst(RegExp(r'^[>\-*+]+\s*'), '');
      if (value.isNotEmpty) return value;
    }
    return widget.original == null ? '新建资料' : '未命名资料';
  }

  Future<void> _save() async {
    final String content = contentController.text.trim();
    if (content.isEmpty) {
      showInfo(context, '内容不能为空', '先写点正文，或用底部工具栏插入内容。');
      return;
    }
    final StudyCard updated = StudyCard(
      id: widget.original?.id ?? widget.store.nextId(),
      front: content,
      tag: tag.trim(),
      hits: widget.original?.hits ?? 0,
    );
    await widget.store.saveCard(widget.original, updated);
    if (!mounted) return;
    Navigator.pop(context);
  }

  Future<void> _editTag() async {
    String nextTag = tag;
    final String? result = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('标签'),
        content: OrcaInput(
          initialValue: tag,
          autofocus: true,
          hintText: '例如：英语词汇',
          textInputAction: TextInputAction.done,
          onChanged: (String value) => nextTag = value,
          onSubmitted: (String value) =>
              Navigator.pop(dialogContext, value.trim()),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, nextTag.trim()),
              child: const Text('确定')),
        ],
      ),
    );
    if (result != null) setState(() => tag = result);
  }

  // ------------------------- 正文插入 -------------------------

  void _replaceSelection(
      String insertion, int selectionStart, int selectionEnd) {
    final String value = contentController.text;
    final TextSelection selection = contentController.selection;
    final int start = selection.start < 0 ? value.length : selection.start;
    final int end = selection.end < 0 ? value.length : selection.end;
    final String updated = value.replaceRange(start, end, insertion);
    contentController.value = TextEditingValue(
      text: updated,
      selection: TextSelection(
        baseOffset: (start + selectionStart).clamp(0, updated.length),
        extentOffset: (start + selectionEnd).clamp(0, updated.length),
      ),
    );
    if (previewing) setState(() => previewing = false);
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (mounted && !previewing) contentFocusNode.requestFocus();
    });
  }

  void _wrap(String before, String after, String placeholder) {
    final String value = contentController.text;
    final TextSelection selection = contentController.selection;
    final int start = selection.start < 0 ? value.length : selection.start;
    final int end = selection.end < 0 ? value.length : selection.end;
    final String selected = value.substring(start, end).isEmpty
        ? placeholder
        : value.substring(start, end);
    final String insertion = '$before$selected$after';
    _replaceSelection(
      insertion,
      before.length,
      before.length + selected.length,
    );
  }

  void _insertLinePrefix(String prefix) {
    final String value = contentController.text;
    final TextSelection selection = contentController.selection;
    final int start = selection.start < 0 ? value.length : selection.start;
    final int lineStart = value.lastIndexOf('\n', start > 0 ? start - 1 : 0);
    final int insertAt = lineStart < 0 ? 0 : lineStart + 1;
    final String updated = value.replaceRange(insertAt, insertAt, prefix);
    contentController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: insertAt + prefix.length),
    );
    if (previewing) setState(() => previewing = false);
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (mounted && !previewing) contentFocusNode.requestFocus();
    });
  }

  /// 在光标处插入一个独立块，自动补齐前后换行，并把光标/选区放进块内。
  void _insertBlock(String body, {int? caretStart, int? caretEnd}) {
    final String value = contentController.text;
    final TextSelection selection = contentController.selection;
    final int start = selection.start < 0 ? value.length : selection.start;
    final int end = selection.end < 0 ? value.length : selection.end;
    final String prefix = start > 0 && value[start - 1] != '\n' ? '\n' : '';
    final String suffix = end < value.length && value[end] != '\n' ? '\n' : '';
    final String insertion = '$prefix$body$suffix';
    final int cs = prefix.length + (caretStart ?? body.length);
    final int ce = prefix.length + (caretEnd ?? caretStart ?? body.length);
    _replaceSelection(insertion, cs, ce);
  }

  void _insertTask() {
    _insertBlock('- [ ] 待办事项', caretStart: 6, caretEnd: 10);
  }

  void _insertDivider() {
    _insertBlock('---');
  }

  void _insertAnswerBlock() {
    _insertBlock(
      '$answerFenceOpen\n\n$answerFenceClose',
      caretStart: answerFenceOpen.length + 1,
      caretEnd: answerFenceOpen.length + 1,
    );
  }

  Future<void> _openFormatSheet() async {
    final Map<String, String> formats = <String, String>{
      'h1': '标题 1',
      'h2': '标题 2',
      'h3': '标题 3',
      'bold': '粗体',
      'italic': '斜体',
      'ul': '无序列表',
      'ol': '有序列表',
      'quote': '引用',
      'code': '行内代码',
      'link': '链接',
    };
    final String? action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: orcaBackground,
      builder: (BuildContext sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final MapEntry<String, String> entry in formats.entries)
                orcaChip(
                  entry.value,
                  selected: false,
                  onSelected: () => Navigator.pop(sheetContext, entry.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'h1':
        _insertLinePrefix('# ');
        break;
      case 'h2':
        _insertLinePrefix('## ');
        break;
      case 'h3':
        _insertLinePrefix('### ');
        break;
      case 'bold':
        _wrap('**', '**', '加粗文字');
        break;
      case 'italic':
        _wrap('*', '*', '斜体文字');
        break;
      case 'ul':
        _insertLinePrefix('- ');
        break;
      case 'ol':
        _insertLinePrefix('1. ');
        break;
      case 'quote':
        _insertLinePrefix('> ');
        break;
      case 'code':
        _wrap('`', '`', '代码');
        break;
      case 'link':
        _wrap('[', '](https://)', '链接文字');
        break;
    }
  }

  Future<void> _pickImage() async {
    final String? choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: orcaBackground,
      builder: (BuildContext sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          ListTile(
            leading: const Icon(Icons.link_rounded, color: ink),
            title: const Text('网络图片链接'),
            subtitle: const Text('插入 https:// 开头的图片地址'),
            onTap: () => Navigator.pop(sheetContext, 'link'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined, color: ink),
            title: const Text('从相册选择'),
            subtitle: const Text('图片会复制到 App 内，离线也能看'),
            onTap: () => Navigator.pop(sheetContext, 'album'),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    if (choice == 'link') {
      _wrap('![', '](https://)', '图片描述');
      return;
    }
    if (choice != 'album') return;
    final String? uri = await MediaStore.pickImage();
    if (uri == null || !mounted) return;
    _insertBlock('![]($uri)');
  }

  Future<void> _pickVideo() async {
    final String? choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: orcaBackground,
      builder: (BuildContext sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          ListTile(
            leading: const Icon(Icons.video_library_outlined, color: ink),
            title: const Text('从相册选择视频'),
            subtitle: const Text('最长 3 分钟，会复制到 App 内'),
            onTap: () => Navigator.pop(sheetContext, 'album'),
          ),
          ListTile(
            leading: const Icon(Icons.link_rounded, color: ink),
            title: const Text('视频链接'),
            subtitle: const Text('插入 https:// 开头的视频地址'),
            onTap: () => Navigator.pop(sheetContext, 'link'),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    if (choice == 'link') {
      _wrap('@[video](', ')', 'https://');
      return;
    }
    if (choice != 'album') return;
    final String? uri = await MediaStore.pickVideo();
    if (uri == null || !mounted) return;
    _insertBlock('@[video]($uri)');
  }

  Future<void> _pickAudio() async {
    final String? choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: orcaBackground,
      builder: (BuildContext sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          ListTile(
            leading: const Icon(Icons.audiotrack_rounded, color: ink),
            title: const Text('从本地选择音频'),
            subtitle: const Text('mp3 / m4a / wav 等，会复制到 App 内'),
            onTap: () => Navigator.pop(sheetContext, 'local'),
          ),
          ListTile(
            leading: const Icon(Icons.link_rounded, color: ink),
            title: const Text('音频链接'),
            subtitle: const Text('插入 https:// 开头的音频地址'),
            onTap: () => Navigator.pop(sheetContext, 'link'),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    if (choice == 'link') {
      _wrap('@[audio](', ')', 'https://');
      return;
    }
    if (choice != 'local') return;
    final String? uri = await MediaStore.pickAudio();
    if (uri == null || !mounted) return;
    _insertBlock('@[audio]($uri)');
  }

  // ------------------------- UI -------------------------

  Widget _buildEditor() {
    return OrcaInput(
      controller: contentController,
      focusNode: contentFocusNode,
      hintText: '开始写资料…\n支持 Markdown；点底部「隐藏答案」插入默认隐藏的答案',
      minLines: 14,
      maxLines: null,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      contentPadding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      radius: orcaRadiusLg,
      // 老板要求：编辑资料时正文输入区不要那个可见外框（普通/聚焦都不画），
      // 内边距、编辑/预览切换、保存与底部工具条都保持原样。
      showBorder: false,
      style: const TextStyle(fontSize: 15, height: 1.6, color: ink),
      hintStyle: const TextStyle(fontSize: 14, height: 1.6, color: orcaRing),
    );
  }

  Widget _buildPreview() {
    final String text = contentController.text;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 320),
      padding: const EdgeInsets.all(14),
      child: text.trim().isEmpty
          ? const Text('还没有正文内容',
              style: TextStyle(fontSize: 14, color: orcaRing))
          : MarkdownView(text, fontSize: 15),
    );
  }

  Widget _toolButton(IconData icon, String label, VoidCallback onTap,
      {bool active = false}) {
    return InkWell(
      borderRadius: BorderRadius.circular(orcaRadiusSm),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon,
                size: 20, color: active ? orcaForeground : orcaMutedForeground),
            const SizedBox(height: 3),
            Text(label,
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active ? orcaForeground : orcaMutedForeground)),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    return Container(
      decoration: const BoxDecoration(
        color: orcaBackground,
        border: Border(top: BorderSide(color: orcaBorder)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _toolButton(Icons.image_outlined, '图片', _pickImage),
              _toolButton(Icons.checklist_rounded, '清单', _insertTask),
              _toolButton(Icons.text_fields_rounded, '格式', _openFormatSheet),
              _toolButton(Icons.horizontal_rule_rounded, '分割线', _insertDivider),
              _toolButton(
                  Icons.visibility_off_outlined, '隐藏答案', _insertAnswerBlock),
              _toolButton(Icons.videocam_outlined, '视频', _pickVideo),
              _toolButton(Icons.audiotrack_rounded, '音频', _pickAudio),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: orcaBackground,
      appBar: AppBar(
        title: Text(widget.original == null ? '新建资料' : '编辑资料',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
        actions: <Widget>[
          TextButton.icon(
            onPressed: () => setState(() => previewing = !previewing),
            icon: Icon(
              previewing ? Icons.edit_outlined : Icons.visibility_outlined,
              size: 17,
            ),
            label: Text(previewing ? '编辑' : '预览'),
          ),
          TextButton(onPressed: _save, child: const Text('保存'))
        ],
      ),
      body: Column(
        children: <Widget>[
          // 顶部标题行：标题 + 日期 / 标签
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: contentController,
                  builder: (BuildContext context, TextEditingValue value,
                          Widget? child) =>
                      Text(
                    _deriveTitle(value.text),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w600,
                        color: ink,
                        letterSpacing: -0.2),
                  ),
                ),
                const SizedBox(height: 8),
                Row(children: <Widget>[
                  const Icon(Icons.calendar_today_outlined,
                      size: 12, color: muted),
                  const SizedBox(width: 4),
                  Text(_dateLabel,
                      style: const TextStyle(fontSize: 12, color: muted)),
                  const SizedBox(width: 10),
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: _editTag,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: orcaSecondary,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(Icons.label_outline_rounded,
                              size: 12, color: muted),
                          const SizedBox(width: 4),
                          Text(tag.isEmpty ? '添加标签' : tag,
                              style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: ink)),
                        ],
                      ),
                    ),
                  ),
                ]),
              ],
            ),
          ),
          const Divider(height: 1, color: orcaBorder),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: previewing ? _buildPreview() : _buildEditor(),
            ),
          ),
          if (!previewing) _buildToolbar(),
        ],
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
  List<StudyCard> previewCards = <StudyCard>[];
  String? parseError;
  bool skipExisting = true;

  @override
  void dispose() {
    textController.dispose();
    tagController.dispose();
    super.dispose();
  }

  /// 去掉与资料库已有卡片重复的条目（按去掉答案区后的正文比较，忽略大小写）。
  List<StudyCard> get _pendingCards {
    return previewCards;
  }

  void _parseInput(String value) {
    final List<String> entries = value
        .split(RegExp(r'\r?\n'))
        .where((String line) => line.trim().isNotEmpty)
        .toList(growable: false);
    final List<StudyCard> parsed = <StudyCard>[];
    for (int index = 0; index < entries.length; index++) {
      final String entry = entries[index];
      final String front = entry.trim();
      if (front.isEmpty) {
        setState(() {
          previewCards = <StudyCard>[];
          parseError = '第 ${index + 1} 行正文不能为空';
        });
        return;
      }
      parsed.add(StudyCard(
        id: -1,
        front: front,
        tag: tagController.text.trim(),
      ));
    }
    setState(() {
      previewCards = parsed;
      parseError = null;
    });
  }

  Future<void> _importCards() async {
    final List<StudyCard> pending = _pendingCards;
    if (pending.isEmpty || parseError != null) {
      showInfo(
          context,
          '没有可导入的卡片',
          parseError ??
              (previewCards.isEmpty ? '先粘贴符合格式的卡片内容。' : '这些卡片都已存在于资料库中。'));
      return;
    }
    final List<StudyCard> cards = [];
    for (final card in pending) {
      if (skipExisting && await widget.store.containsFront(card.front)) {
        continue;
      }
      cards.add(StudyCard(
          id: widget.store.nextId(), front: card.front, tag: card.tag));
      if (cards.length == 100) {
        await widget.store.saveCards(cards);
        cards.clear();
      }
    }
    if (cards.isNotEmpty) await widget.store.saveCards(cards);
    if (!mounted) return;
    Navigator.pop(context);
  }

  static const String formatHint = '每行一张资料，每行原样作为正文导入。';

  @override
  Widget build(BuildContext context) {
    final List<StudyCard> pending = _pendingCards;
    final int skipped = previewCards.length - pending.length;
    final StudyCard? previewCard = pending.isNotEmpty
        ? pending.first
        : (previewCards.isNotEmpty ? previewCards.first : null);
    return Scaffold(
      appBar: AppBar(
        title: const Text('批量导入',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                      builder: (BuildContext context) =>
                          LinkImportPage(store: widget.store))),
              child: const Text('从链接导入')),
          TextButton(
              onPressed: () => showInfo(context, '导入格式', formatHint),
              child: const Text('格式说明'))
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: <Widget>[
          FormSection(
            title: '粘贴文本内容',
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(formatHint,
                      style:
                          TextStyle(fontSize: 12, height: 1.5, color: muted)),
                  const SizedBox(height: 12),
                  OrcaInput(
                    controller: textController,
                    minLines: 8,
                    maxLines: 14,
                    onChanged: _parseInput,
                    hintText: '在这里粘贴资料内容',
                  ),
                ]),
          ),
          FormSection(
            title: '标签（可选）',
            child: OrcaInput(
                controller: tagController,
                onChanged: (String value) => _parseInput(textController.text),
                hintText: '例如：四级词汇'),
          ),
          FormSection(
            title: '导入预览',
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: skipExisting,
                    onChanged: (bool value) =>
                        setState(() => skipExisting = value),
                    title: const Text('跳过资料库中已存在的条目',
                        style: TextStyle(fontSize: 13, color: ink)),
                    subtitle: const Text('按正文比对（忽略大小写与首尾空白）',
                        style: TextStyle(fontSize: 12, color: muted)),
                  ),
                  Text(
                      parseError ??
                          '可导入 ${pending.length} 张资料'
                              '${skipped > 0 ? '（跳过 $skipped 张已存在）' : ''}',
                      style: TextStyle(
                          fontSize: 13,
                          color: parseError == null ? muted : orcaDestructive)),
                  if (previewCard != null) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(stripAnswerBlocks(previewCard.front),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: ink)),
                    if (previewCard.hasAnswers) ...<Widget>[
                      const SizedBox(height: 4),
                      const Row(children: <Widget>[
                        Icon(Icons.visibility_off_outlined,
                            size: 12, color: muted),
                        SizedBox(width: 4),
                        Text('答案已默认隐藏',
                            style: TextStyle(fontSize: 12, color: muted)),
                      ]),
                    ],
                  ],
                ]),
          ),
          SizedBox(
              height: 50,
              child: FilledButton(
                  onPressed: pending.isEmpty || parseError != null
                      ? null
                      : _importCards,
                  child: Text('确认导入 ${pending.length} 张卡片'))),
        ],
      ),
    );
  }
}

Future<int?> showNumberPicker(
    BuildContext context, String title, int initialValue) async {
  final TextEditingController controller =
      TextEditingController(text: '$initialValue');
  final int? result = await showDialog<int>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: Text(title),
      content: OrcaInput(
        controller: controller,
        keyboardType: TextInputType.number,
        autofocus: true,
        hintText: '分钟 / 秒',
      ),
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
                color: orcaDestructive),
            title: const Text('删除卡片'),
            onTap: () => Navigator.pop(context, true))),
  );
  if (remove == true) await store.removeCard(card);
}

/// Orca 风格筛选/选项 chip：未选中浅灰底深色字，选中近黑底白字。
Widget orcaChip(String label,
    {required bool selected, required VoidCallback onSelected}) {
  return ChoiceChip(
    label: Text(label),
    selected: selected,
    onSelected: (_) => onSelected(),
    labelStyle: TextStyle(
      fontSize: 12,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      color: selected ? Colors.white : ink,
    ),
    selectedColor: orcaPrimary,
    backgroundColor: orcaSecondary,
    side: BorderSide.none,
    showCheckmark: false,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
  );
}

class FormSection extends StatelessWidget {
  const FormSection({required this.title, required this.child, super.key});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600, color: ink)),
                const SizedBox(height: 10),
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
      borderRadius: BorderRadius.circular(orcaRadius),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: selected ? orcaBackground : orcaSidebar,
            borderRadius: BorderRadius.circular(orcaRadius),
            border: Border.all(color: selected ? orcaForeground : orcaBorder)),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(children: <Widget>[
                Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: ink))),
                Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 16,
                    color: selected ? ink : muted)
              ]),
              const SizedBox(height: 4),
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
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: <Widget>[
          Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 19,
              color: selected ? ink : muted),
          const SizedBox(width: 10),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                Text(title,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500, color: ink)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: const TextStyle(fontSize: 12, color: muted))
              ])),
          if (title != '从资料库随机抽取')
            const Icon(Icons.chevron_right_rounded, size: 18, color: muted),
        ]),
      ),
    );
  }
}

/// 规则生效应用图标：单应用保持原图标；多应用最多并排展示前 2 个 logo，
/// 其余应用用「+N」圆形徽标展示（N = 总数 - 2）。
class InstalledApplicationIcons extends StatelessWidget {
  const InstalledApplicationIcons({
    required this.packageNames,
    required this.fallbackIcon,
    super.key,
  });

  final List<String> packageNames;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final List<String> packages = packageNames
        .where((String pkg) => pkg.trim().isNotEmpty)
        .toList(growable: false);
    if (packages.length <= 1) {
      return InstalledApplicationIcon(
        packageName: packages.isEmpty ? '' : packages.first,
        fallbackIcon: fallbackIcon,
      );
    }
    const double iconSize = 36;
    const double step = 26;
    final List<String> shown = packages.take(2).toList(growable: false);
    final int hidden = packages.length - shown.length;
    final int slots = shown.length + (hidden > 0 ? 1 : 0);
    return SizedBox(
      width: iconSize + (slots - 1) * step,
      height: iconSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          for (int i = 0; i < shown.length; i++)
            Positioned(
              left: i * step,
              child: _AppIconBadge(
                child: InstalledApplicationIcon(
                  key: ValueKey<String>(shown[i]),
                  packageName: shown[i],
                  fallbackIcon: StudyRule.iconForPackage(shown[i]),
                ),
              ),
            ),
          if (hidden > 0)
            Positioned(
              left: shown.length * step,
              child: _AppIconBadge(
                filled: true,
                child: Center(
                  child: Text(
                    '+$hidden',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ink,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 多图标叠放时给每个图标加的白色描边徽章，保证相邻图标有清晰边界。
class _AppIconBadge extends StatelessWidget {
  const _AppIconBadge({required this.child, this.filled = false});

  final Widget child;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: filled ? orcaSecondary : orcaCard,
        borderRadius: BorderRadius.circular(11),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: orcaCard, width: 2),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: child,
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
          borderRadius: BorderRadius.circular(9),
          child: Image.memory(
            snapshot.data!,
            width: 36,
            height: 36,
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
        width: 36,
        height: 36,
        decoration: BoxDecoration(
            color: orcaSecondary, borderRadius: BorderRadius.circular(9)),
        child: Icon(icon, size: 18, color: ink));
  }
}

class Pill extends StatelessWidget {
  const Pill({required this.label, super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
            color: orcaSecondary, borderRadius: BorderRadius.circular(6)),
        child: Text(label,
            style: const TextStyle(
                fontSize: 11, color: ink, fontWeight: FontWeight.w500)));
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
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: orcaSecondary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, size: 26, color: ink)),
              const SizedBox(height: 16),
              Text(title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600, color: ink)),
              const SizedBox(height: 6),
              Text(subtitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: muted)),
              const SizedBox(height: 18),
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
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: muted,
          letterSpacing: 0.2));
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
      leading: Icon(icon, color: muted, size: 20),
      title: Text(label, style: const TextStyle(fontSize: 14, color: ink)),
      trailing: TextButton(
        onPressed: enabled ? null : onPressed,
        style: TextButton.styleFrom(
          foregroundColor: ink,
          disabledForegroundColor: orcaSuccess,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
        child: Text(statusLabel ?? (enabled ? '已开启' : '去开启'),
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: enabled ? orcaSuccess : ink)),
      ),
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
    );
  }
}
