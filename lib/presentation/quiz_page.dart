import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/huanri_store.dart';
import '../domain/models.dart';
import 'markdown_view.dart';
import 'orca_input.dart';

/// 短视频式刷题：竖向信息流，一屏一题。
///
/// 手势与按钮都照短视频 App 的手感来：
/// - 上滑 / 下滑切换下一题、上一题，滑到底自动续一轮（永远刷不完）；
/// - 答案区默认模糊遮住，点答案区切换显示/隐藏；长按等于点了个赞；
/// - 右侧竖排是头像（点了收藏）、点赞（= 记住了）、评论（= 本地笔记）、分享。
/// 作为「资料」页里的全屏入口 push 进入，带返回按钮，正常返回资料页。
class QuizPage extends StatefulWidget {
  const QuizPage({
    required this.store,
    this.initialTag,
    this.showBack = false,
    super.key,
  });

  final HuanriStore store;
  final String? initialTag;

  /// 从资料页 push 进来时显示返回按钮。
  final bool showBack;

  @override
  State<QuizPage> createState() => _QuizPageState();
}

/// 短视频页面的底色：比 canvas 深得多的墨绿黑，避免整屏发灰。
const Color _reelBlack = Color(0xFF070C0C);
const Color _reelAccent = Color(0xFF54D3C2);
const Color _reelBrand = Color(0xFF34877F);
const Color _likeRed = Color(0xFFFF2D55);
const Color _sheetBg = Color(0xFF1C2020);
const Color _sheetInput = Color(0xFF262C2C);
const Color _onDark = Color(0xFFE6E8E8);

/// 每题一套「封面」渐变，上下滑时像换了条片子。
const List<List<Color>> _reelGradients = <List<Color>>[
  <Color>[Color(0xFF0E211E), Color(0xFF14463F), Color(0xFF060B0B)],
  <Color>[Color(0xFF101C28), Color(0xFF173543), Color(0xFF070B0F)],
  <Color>[Color(0xFF1B1530), Color(0xFF2B2244), Color(0xFF0B0810)],
  <Color>[Color(0xFF231A13), Color(0xFF3B2B1B), Color(0xFF0D0906)],
  <Color>[Color(0xFF0F1B12), Color(0xFF1D3521), Color(0xFF070C08)],
];

class _QuizPageState extends State<QuizPage> {
  late final PageController controller = PageController();
  final math.Random random = math.Random();

  String? tag;
  bool shuffle = true;
  bool favoritesOnly = false;
  List<StudyCard> queue = <StudyCard>[];
  int current = 0;

  /// 3 万张卡时按版本号缓存标签与抽卡池，避免每次切页/刷新都全量过滤。
  List<String>? _cachedTags;
  int _cachedTagsRevision = -1;

  /// 正在播放心跳动画的卡片 id。
  final Set<int> bursting = <int>{};

  HuanriStore get store => widget.store;

  List<String> get tags {
    final int revision = store.cardRevision;
    final List<String>? cached = _cachedTags;
    if (cached != null && _cachedTagsRevision == revision) return cached;
    final List<String> result = store.tags;
    _cachedTags = result;
    _cachedTagsRevision = revision;
    return result;
  }

  @override
  void initState() {
    super.initState();
    tag = widget.initialTag;
    _buildQueue();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  int _queueRequest = 0;
  int _sequentialOffset = 0;
  bool _fetching = false;
  Future<List<StudyCard>> _fetchWindow() async {
    final request = _queueRequest;
    final selectedTag = tag;
    final selectedFavorites = favoritesOnly;
    var offset = _sequentialOffset;
    if (shuffle) {
      return store.randomCards(
          tag: selectedTag, favoritesOnly: selectedFavorites);
    }
    var rows = await store.page(
        tag: selectedTag,
        favoritesOnly: selectedFavorites,
        offset: offset,
        limit: 20);
    if (rows.isEmpty && offset > 0) {
      offset = 0;
      rows = await store.page(
          tag: selectedTag, favoritesOnly: selectedFavorites, limit: 20);
    }
    if (request == _queueRequest) _sequentialOffset = offset + rows.length;
    return rows;
  }

  Future<void> _buildQueue() async {
    final request = ++_queueRequest;
    _sequentialOffset = 0;
    final pool = await _fetchWindow();
    if (!mounted || request != _queueRequest) return;
    setState(() {
      queue = pool;
      current = 0;
    });
    if (controller.hasClients) controller.jumpToPage(0);
  }

  Future<void> _appendMore() async {
    if (_fetching) return;
    _fetching = true;
    final request = _queueRequest;
    try {
      final pool = await _fetchWindow();
      if (!mounted || request != _queueRequest) return;
      setState(() {
        // Retain at most the current window and one following window.
        if (current > 20) {
          final remove = current - 5;
          queue.removeRange(0, remove);
          current -= remove;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && controller.hasClients) {
              controller.jumpToPage(current);
            }
          });
        }
        queue.addAll(pool);
      });
    } finally {
      _fetching = false;
    }
  }

  /// 点赞 = 记住这张卡：计入今日复习，并推进「砍一刀」进度。
  Future<void> _like(StudyCard card) async {
    if (bursting.contains(card.id)) return;
    HapticFeedback.lightImpact();
    setState(() => bursting.add(card.id));
    await store.markReviewed(cardId: card.id);
    if (!mounted) return;
    final live = await store.cardById(card.id);
    if (!mounted) return;
    setState(() {
      if (live != null) {
        for (var i = 0; i < queue.length; i++) {
          if (queue[i].id == card.id) queue[i] = live;
        }
      }
    });
    Timer(const Duration(milliseconds: 620), () {
      if (!mounted) return;
      setState(() => bursting.remove(card.id));
    });
  }

  void _setFavoritesOnly(bool value) {
    if (favoritesOnly == value) return;
    setState(() {
      favoritesOnly = value;
      _buildQueue();
    });
  }

  void _toggleShuffle() {
    setState(() {
      shuffle = !shuffle;
      _buildQueue();
    });
  }

  Future<void> _pickRange() async {
    final String? selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) => _RangeSheet(tags: tags, selected: tag),
    );
    if (selected == null || !mounted) return;
    setState(() {
      tag = selected.isEmpty ? null : selected;
      _buildQueue();
    });
  }

  Future<void> _openNotes(StudyCard card) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (BuildContext context) => _NoteSheet(store: store, card: card),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openShare(StudyCard card) async {
    final String? action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) => const _ShareSheet(),
    );
    if (action == null || !mounted) return;
    final String question = stripAnswerBlocks(card.front);
    final String answer = extractAnswerBlocksText(card.front);
    final String text = switch (action) {
      'front' => question.isEmpty ? card.front : question,
      'back' => answer.isEmpty ? '（这份资料没有答案）' : answer,
      _ => card.front,
    };
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    final String what = switch (action) {
      'front' => '题目',
      'back' => '答案',
      _ => '整份资料',
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制$what，去粘贴给同学吧'),
        duration: const Duration(milliseconds: 1600),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _reelBlack,
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (queue.isEmpty)
              _emptyState()
            else
              PageView.builder(
                controller: controller,
                scrollDirection: Axis.vertical,
                itemCount: queue.length,
                onPageChanged: (int index) {
                  setState(() => current = index);
                  if (index >= queue.length - 2) {
                    setState(_appendMore);
                  }
                },
                itemBuilder: (BuildContext context, int index) {
                  return _buildReel(queue[index], index);
                },
              ),
            if (queue.isNotEmpty) _progressBar(),
            _topBar(),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 顶部栏

  Widget _topBar() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              Row(
                children: <Widget>[
                  if (widget.showBack)
                    _glassButton(
                      Icons.arrow_back_rounded,
                      () => Navigator.of(context).maybePop(),
                      tip: '返回',
                    )
                  else
                    const SizedBox(width: 36),
                  const Spacer(),
                  _glassButton(Icons.tune_rounded, _pickRange, tip: '选择范围'),
                  const SizedBox(width: 8),
                  _glassButton(
                    shuffle ? Icons.shuffle_rounded : Icons.sort_rounded,
                    _toggleShuffle,
                    tip: shuffle ? '随机顺序' : '按顺序',
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _tab('推荐', !favoritesOnly, () => _setFavoritesOnly(false)),
                  const SizedBox(width: 24),
                  _tab('收藏', favoritesOnly, () => _setFavoritesOnly(true)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _glassButton(IconData icon, VoidCallback onTap, {String? tip}) {
    final Widget button = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.26),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Icon(icon, size: 18, color: Colors.white),
      ),
    );
    if (tip == null) return button;
    return Tooltip(message: tip, child: button);
  }

  Widget _tab(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              fontSize: active ? 17 : 16,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color:
                  active ? Colors.white : Colors.white.withValues(alpha: 0.55),
              shadows: const <Shadow>[
                Shadow(color: Color(0x80000000), blurRadius: 10),
              ],
            ),
          ),
          const SizedBox(height: 4),
          AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: active ? 18 : 0,
            height: 3,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 单页

  Widget _buildReel(StudyCard card, int index) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        _backdrop(card),
        _content(card),
        _scrims(),
        _caption(card, index),
        _rail(card),
        _likeBurst(card),
      ],
    );
  }

  Widget _backdrop(StudyCard card) {
    final List<Color> colors = _reelGradients[card.id % _reelGradients.length];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.18),
                radius: 0.95,
                colors: <Color>[
                  Colors.white.withValues(alpha: 0.07),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          Positioned(
            top: 64,
            right: -34,
            child: Icon(
              Icons.format_quote_rounded,
              size: 240,
              color: Colors.white.withValues(alpha: 0.035),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(StudyCard card) {
    return Positioned(
      top: 116,
      left: 26,
      right: 26,
      bottom: 214,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: () => _like(card),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: constraints.maxHeight),
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          _pill(card.hasAnswers ? '含答案' : '资料', _reelAccent),
                          const SizedBox(width: 6),
                          _pill(
                            '第 ${current + 1} 题',
                            Colors.white.withValues(alpha: 0.42),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      MarkdownView(
                        card.front,
                        fontSize: 21,
                        color: _onDark,
                        alignment: WrapAlignment.center,
                        dark: true,
                      ),
                      const SizedBox(height: 16),
                      if (card.hasAnswers)
                        Icon(Icons.visibility_off_rounded,
                            size: 15,
                            color: Colors.white.withValues(alpha: 0.4))
                      else
                        Icon(Icons.check_circle_outline_rounded,
                            size: 15,
                            color: Colors.white.withValues(alpha: 0.4)),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _pill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.42)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _scrims() {
    return Positioned.fill(
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: const Alignment(0, 0.32),
                  colors: <Color>[
                    Colors.black.withValues(alpha: 0.55),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: const Alignment(0, 0.3),
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.88),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _caption(StudyCard card, int index) {
    final String tagLabel = card.tag.isEmpty ? '未分类' : card.tag;
    return Positioned(
      left: 16,
      right: 92,
      bottom: 86,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Flexible(
                child: Text(
                  '@$tagLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    shadows: <Shadow>[
                      Shadow(color: Color(0x99000000), blurRadius: 10),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '#${tagLabel.replaceAll(' ', '')} · 第 ${index + 1} 题',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: Colors.white.withValues(alpha: 0.86),
              shadows: const <Shadow>[
                Shadow(color: Color(0x99000000), blurRadius: 8),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: <Color>[_reelAccent, _reelBrand],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  border: Border.all(
                      color: Colors.white.withValues(alpha: 0.35), width: 1.2),
                ),
                child: const Icon(Icons.music_note_rounded,
                    size: 14, color: Colors.white),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '今日已记 ${store.reviewedToday} 条'
                  ' · ${card.hasAnswers ? '轻点切换显示/隐藏' : '上滑看下一题'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.72),
                    shadows: const <Shadow>[
                      Shadow(color: Color(0x99000000), blurRadius: 8),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rail(StudyCard card) {
    // queue 里存的是快照，点赞后会生成新的卡片对象，这里取实时数据。
    final StudyCard live = card;
    final bool favorite = store.isFavorite(card.id);
    final int likes = live.hits;
    final int noteCount = store.noteCountOf(card.id);
    final String tagLabel = card.tag.isEmpty ? '换' : card.tag;
    return Positioned(
      right: 8,
      bottom: 116,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              HapticFeedback.selectionClick();
              await store.toggleFavorite(card.id);
              if (mounted) setState(() {});
            },
            child: SizedBox(
              width: 56,
              height: 64,
              child: Stack(
                alignment: Alignment.topCenter,
                children: <Widget>[
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        colors: <Color>[_reelAccent, _reelBrand],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      border: Border.all(color: Colors.white, width: 1.6),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      tagLabel.characters.first,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: favorite ? _reelAccent : _likeRed,
                        border: Border.all(color: Colors.white, width: 1.6),
                      ),
                      child: Icon(
                        favorite ? Icons.check_rounded : Icons.add_rounded,
                        size: 13,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _railAction(
            icon: likes > 0
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            color: likes > 0 ? _likeRed : Colors.white,
            label: likes > 0 ? '$likes' : '点赞',
            onTap: () => _like(card),
          ),
          const SizedBox(height: 14),
          _railAction(
            icon: Icons.mode_comment_rounded,
            label: noteCount > 0 ? '$noteCount' : '评论',
            onTap: () => _openNotes(card),
          ),
          const SizedBox(height: 14),
          _railAction(
            icon: Icons.reply_rounded,
            label: '分享',
            flipIcon: true,
            onTap: () => _openShare(card),
          ),
        ],
      ),
    );
  }

  Widget _railAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color color = Colors.white,
    bool flipIcon = false,
  }) {
    Widget iconWidget = Icon(
      icon,
      size: 33,
      color: color,
      shadows: const <Shadow>[Shadow(color: Color(0x8A000000), blurRadius: 12)],
    );
    if (flipIcon) {
      iconWidget = Transform.flip(flipX: true, child: iconWidget);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 56,
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            iconWidget,
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Colors.white,
                shadows: <Shadow>[
                  Shadow(color: Color(0x8A000000), blurRadius: 8),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _likeBurst(StudyCard card) {
    if (!bursting.contains(card.id)) return const SizedBox.shrink();
    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: const Duration(milliseconds: 620),
            curve: Curves.easeOutCubic,
            builder: (BuildContext context, double value, Widget? child) {
              return Opacity(
                opacity: (1 - value).clamp(0.0, 1.0).toDouble(),
                child: Transform.scale(
                  scale: 0.7 + value * 0.95,
                  child: child,
                ),
              );
            },
            child: const Icon(
              Icons.favorite_rounded,
              size: 128,
              color: _likeRed,
              shadows: <Shadow>[
                Shadow(color: Color(0x99000000), blurRadius: 26)
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _progressBar() {
    final int total = math.max(
        favoritesOnly
            ? store.favoritesCount
            : (tag == null ? store.cardCount : store.tagCounts[tag] ?? 0),
        1);
    final double value =
        (((current % total) + 1) / total).clamp(0.04, 1.0).toDouble();
    return Positioned(
      left: 0,
      right: 0,
      bottom: MediaQuery.paddingOf(context).bottom + 6,
      child: IgnorePointer(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 2,
              backgroundColor: Colors.white.withValues(alpha: 0.16),
              color: Colors.white.withValues(alpha: 0.78),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState() {
    final String title;
    final String subtitle;
    if (favoritesOnly) {
      title = '还没有收藏的题';
      subtitle = '刷题时点右侧头像上的 ＋，把题收进收藏';
    } else if (tag != null) {
      title = '「$tag」下还没有资料';
      subtitle = '先去资料库导入资料包或新建资料，再回来刷题';
    } else {
      title = '资料库还是空的';
      subtitle = '先去资料库导入资料包或新建资料，再回来刷题';
    }
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF0E1A19), _reelBlack],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.smart_display_outlined,
                  size: 52, color: Colors.white.withValues(alpha: 0.4)),
              const SizedBox(height: 16),
              Text(title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Colors.white)),
              const SizedBox(height: 8),
              Text(subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: Colors.white.withValues(alpha: 0.62))),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 评论区

/// 评论区 = 本地笔记：写下的每一条都只存在这台手机上。
class _NoteSheet extends StatefulWidget {
  const _NoteSheet({required this.store, required this.card});

  final HuanriStore store;
  final StudyCard card;

  @override
  State<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends State<_NoteSheet> {
  final TextEditingController input = TextEditingController();
  bool canSend = false;
  int notesOffset = 0;

  @override
  void initState() {
    super.initState();
    input.addListener(_onInputChanged);
  }

  @override
  void dispose() {
    input.removeListener(_onInputChanged);
    input.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    final bool next = input.text.trim().isNotEmpty;
    if (next != canSend) setState(() => canSend = next);
  }

  Future<void> _submit() async {
    if (!canSend) return;
    final String text = input.text;
    input.clear();
    FocusScope.of(context).unfocus();
    await widget.store.addNote(widget.card.id, text);
    if (mounted) setState(() => notesOffset = 0);
  }

  @override
  Widget build(BuildContext context) {
    final double inset = MediaQuery.viewInsetsOf(context).bottom;
    final double screenHeight = MediaQuery.sizeOf(context).height;
    final double sheetHeight = math.max(
      240.0,
      math.min(screenHeight * 0.68, screenHeight - inset - 72),
    );
    return AnimatedPadding(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: inset),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 6),
        child: Container(
          height: sheetHeight,
          decoration: const BoxDecoration(
            color: _sheetBg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
          ),
          child: FutureBuilder<List<CardNote>>(
            future: widget.store.notesOf(widget.card.id, offset: notesOffset),
            builder: (context, snapshot) {
              final notes = snapshot.data ?? const <CardNote>[];
              return Column(
                children: <Widget>[
                  _header(notes.length),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    IconButton(
                        onPressed: notesOffset > 0
                            ? () => setState(() => notesOffset -= 30)
                            : null,
                        icon: const Icon(Icons.chevron_left)),
                    Text('第 ${notesOffset ~/ 30 + 1} 页',
                        style: const TextStyle(color: Colors.white)),
                    IconButton(
                        onPressed: notes.length == 30
                            ? () => setState(() => notesOffset += 30)
                            : null,
                        icon: const Icon(Icons.chevron_right)),
                  ]),
                  const Divider(height: 1, color: Color(0xFF2C3333)),
                  Expanded(
                    child: notes.isEmpty
                        ? _emptyNotes()
                        : ListView.builder(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            itemCount: notes.length,
                            itemBuilder: (BuildContext context, int index) {
                              return _noteTile(notes[index]);
                            },
                          ),
                  ),
                  _inputBar(),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _header(int count) {
    return SizedBox(
      height: 54,
      child: Row(
        children: <Widget>[
          const SizedBox(width: 52),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(
                  '$count 条笔记',
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _onDark),
                ),
                const SizedBox(height: 2),
                Text(
                  '评论 = 笔记，只保存在本机',
                  style: TextStyle(
                      fontSize: 11,
                      color: Colors.white.withValues(alpha: 0.38)),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: Icon(Icons.close_rounded,
                size: 22, color: Colors.white.withValues(alpha: 0.7)),
            tooltip: '关闭',
          ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }

  Widget _emptyNotes() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.edit_note_rounded,
              size: 44, color: Colors.white.withValues(alpha: 0.28)),
          const SizedBox(height: 12),
          Text(
            '还没有笔记',
            style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.75)),
          ),
          const SizedBox(height: 6),
          Text(
            '边刷边记，比只看一遍记得牢',
            style: TextStyle(
                fontSize: 12, color: Colors.white.withValues(alpha: 0.45)),
          ),
        ],
      ),
    );
  }

  Widget _noteTile(CardNote note) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _accent(note.id),
            ),
            alignment: Alignment.center,
            child: const Text('我',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.white)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '我 · ${_relativeTime(note.createdAt)}',
                  style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.42)),
                ),
                const SizedBox(height: 5),
                Text(
                  note.text,
                  style: const TextStyle(
                      fontSize: 14.5, height: 1.45, color: _onDark),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () async {
              await widget.store.removeNote(note.id);
              if (mounted) setState(() {});
            },
            icon: Icon(Icons.delete_outline_rounded,
                size: 18, color: Colors.white.withValues(alpha: 0.32)),
            tooltip: '删除笔记',
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _inputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: const BoxDecoration(
        color: _sheetBg,
        border: Border(top: BorderSide(color: Color(0xFF2C3333))),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: <Color>[_reelAccent, _reelBrand],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            alignment: Alignment.center,
            child: const Text('我',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.white)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OrcaInput(
              controller: input,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submit(),
              hintText: '写下这道题的笔记…',
              cursorColor: _reelAccent,
              style: const TextStyle(fontSize: 14, color: _onDark),
              hintStyle: TextStyle(
                  fontSize: 14, color: Colors.white.withValues(alpha: 0.34)),
              radius: 20,
              backgroundColor: _sheetInput,
              borderColor: const Color(0xFF2C3333),
              focusedBorderColor: _reelAccent,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: canSend ? _submit : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color:
                    canSend ? _likeRed : Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                '发送',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: canSend
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.35),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Color _accent(int id) {
    const List<Color> accents = <Color>[
      Color(0xFF2F6F6A),
      Color(0xFF4C6395),
      Color(0xFF8B5E3C),
      Color(0xFF6B4C8B),
      Color(0xFF3F6B3A),
    ];
    return accents[id % accents.length];
  }

  String _relativeTime(DateTime time) {
    final Duration diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    return '${time.month} 月 ${time.day} 日';
  }
}

// ------------------------------------------------------------------ 分享

class _ShareSheet extends StatelessWidget {
  const _ShareSheet();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 14, 6, 8),
        decoration: const BoxDecoration(
          color: _sheetBg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text('分享这道题',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _onDark)),
            ),
            _row(context, Icons.content_copy_rounded, '复制题目', 'front'),
            _row(context, Icons.notes_rounded, '复制答案', 'back'),
            _row(context, Icons.style_rounded, '复制整份资料', 'all'),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, IconData icon, String label, String value) {
    return InkWell(
      onTap: () => Navigator.pop(context, value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 20, color: _reelAccent),
            const SizedBox(width: 12),
            Text(label, style: const TextStyle(fontSize: 14, color: _onDark)),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 范围

class _RangeSheet extends StatelessWidget {
  const _RangeSheet({required this.tags, required this.selected});

  final List<String> tags;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.only(top: 8, bottom: 10),
        decoration: const BoxDecoration(
          color: _sheetBg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(2)),
            ),
            const Text('刷题范围',
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w600, color: _onDark)),
            const SizedBox(height: 2),
            Text('只影响「推荐」里抽到的题',
                style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.4))),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  _row(context, '全部资料（随机）', selected == null, ''),
                  for (final String value in tags)
                    _row(context, value, selected == value, value),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String label, bool active, String value) {
    return InkWell(
      onTap: () => Navigator.pop(context, value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: active ? _reelAccent : _onDark,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (active)
              const Icon(Icons.check_rounded, size: 18, color: _reelAccent),
          ],
        ),
      ),
    );
  }
}
