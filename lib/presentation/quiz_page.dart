import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../data/huanri_store.dart';
import '../domain/models.dart';

/// 手动刷题：按标签筛选（或全部/随机），横滑切换上一题/下一题，点击卡片翻面。
class QuizPage extends StatefulWidget {
  const QuizPage({required this.store, this.initialTag, super.key});

  final HuanriStore store;
  final String? initialTag;

  @override
  State<QuizPage> createState() => _QuizPageState();
}

class _QuizPageState extends State<QuizPage> {
  late PageController controller;
  final math.Random random = math.Random();

  String? tag;
  bool shuffle = true;
  late List<StudyCard> queue;
  int current = 0;
  bool showingAnswer = false;
  int reviewedCount = 0;

  HuanriStore get store => widget.store;

  List<String> get tags => store.cards
      .map((StudyCard card) => card.tag)
      .where((String value) => value.isNotEmpty)
      .toSet()
      .toList()
    ..sort();

  @override
  void initState() {
    super.initState();
    tag = widget.initialTag;
    controller = PageController();
    _buildQueue();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _buildQueue() {
    final List<StudyCard> pool = store.cards
        .where((StudyCard card) => tag == null || card.tag == tag)
        .toList();
    if (shuffle) pool.shuffle(random);
    queue = pool;
    current = 0;
    showingAnswer = false;
    if (controller.hasClients) {
      controller.jumpToPage(0);
    }
  }

  Future<void> _next() async {
    if (current >= queue.length - 1) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已经是最后一题了，点击右上角可换范围重来')),
      );
      return;
    }
    await controller.nextPage(
        duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
  }

  Future<void> _previous() async {
    if (current <= 0) return;
    await controller.previousPage(
        duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
  }

  Future<void> _markReviewed() async {
    await store.markReviewed();
    reviewedCount++;
    if (mounted) setState(() {});
    if (current < queue.length - 1) {
      await _next();
    } else if (mounted) {
      _showFinish();
    }
  }

  void _showFinish() {
    showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('刷完一轮'),
        content: Text('本轮记忆了 $reviewedCount 条资料，今日累计复习 ${store.reviewedToday} 条。'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('关闭')),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              setState(() {
                _buildQueue();
                reviewedCount = 0;
              });
            },
            child: const Text('再刷一轮'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickTag() async {
    final String? selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: canvas,
      builder: (BuildContext context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          const Padding(
            padding: EdgeInsets.all(18),
            child: Text('选择刷题范围',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          ListTile(
            leading: const Icon(Icons.shuffle_rounded, color: primary),
            title: const Text('全部资料（随机）'),
            trailing: tag == null
                ? const Icon(Icons.check_circle_rounded, color: primary)
                : null,
            onTap: () => Navigator.pop(context, ''),
          ),
          for (final String value in tags)
            ListTile(
              title: Text(value),
              trailing: tag == value
                  ? const Icon(Icons.check_circle_rounded, color: primary)
                  : null,
              onTap: () => Navigator.pop(context, value),
            ),
        ]),
      ),
    );
    if (selected == null) return;
    setState(() {
      tag = selected.isEmpty ? null : selected;
      reviewedCount = 0;
      _buildQueue();
    });
  }

  void _toggleShuffle() {
    setState(() {
      shuffle = !shuffle;
      _buildQueue();
    });
  }

  @override
  Widget build(BuildContext context) {
    final String rangeLabel = tag ?? '全部资料';
    return Scaffold(
      backgroundColor: canvas,
      appBar: AppBar(
        title: const Text('刷题',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
        actions: <Widget>[
          IconButton(
            tooltip: shuffle ? '随机顺序（点按改顺序）' : '顺序浏览（点按改随机）',
            icon: Icon(shuffle
                ? Icons.shuffle_rounded
                : Icons.sort_rounded),
            color: primary,
            onPressed: _toggleShuffle,
          ),
          IconButton(
            tooltip: '选择范围',
            icon: const Icon(Icons.filter_list_rounded),
            color: primary,
            onPressed: _pickTag,
          ),
        ],
      ),
      body: queue.isEmpty
          ? _emptyState()
          : Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Row(children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: softTeal,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(rangeLabel,
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: brand)),
                    ),
                    const Spacer(),
                    Text(
                      '${current + 1} / ${queue.length}'
                      '${reviewedCount > 0 ? ' · 已记 $reviewedCount' : ''}',
                      style: const TextStyle(fontSize: 13, color: muted),
                    ),
                  ]),
                ),
                LinearProgressIndicator(
                  value: queue.isEmpty ? 0 : (current + 1) / queue.length,
                  minHeight: 3,
                  backgroundColor: softTeal,
                  color: primary,
                ),
                Expanded(
                  child: PageView.builder(
                    controller: controller,
                    itemCount: queue.length,
                    onPageChanged: (int index) => setState(() {
                      current = index;
                      showingAnswer = false;
                    }),
                    itemBuilder: (BuildContext context, int index) {
                      final StudyCard card = queue[index];
                      return _buildCard(card, index == current);
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  child: Row(children: <Widget>[
                    IconButton.filledTonal(
                      onPressed: current > 0 ? _previous : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                      style: IconButton.styleFrom(
                          backgroundColor: softTeal,
                          foregroundColor: primary,
                          minimumSize: const Size(52, 52)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 52,
                        child: FilledButton(
                          onPressed: () {
                            if (!showingAnswer) {
                              setState(() => showingAnswer = true);
                            } else {
                              _markReviewed();
                            }
                          },
                          child: Text(showingAnswer ? '记住了' : '显示答案'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    IconButton.filledTonal(
                      onPressed: current < queue.length - 1 ? _next : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                      style: IconButton.styleFrom(
                          backgroundColor: softTeal,
                          foregroundColor: primary,
                          minimumSize: const Size(52, 52)),
                    ),
                  ]),
                ),
              ],
            ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          const Icon(Icons.style_outlined, size: 44, color: muted),
          const SizedBox(height: 14),
          Text(tag == null ? '资料库还是空的' : '「$tag」下还没有资料',
              style: const TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w600, color: ink)),
          const SizedBox(height: 8),
          const Text('先去资料库导入资料包或新建资料，再回来刷题',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: muted)),
        ]),
      ),
    );
  }

  Widget _buildCard(StudyCard card, bool isActive) {
    final bool flipped = isActive && showingAnswer;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: GestureDetector(
        onTap: () {
          if (!isActive) return;
          setState(() => showingAnswer = !showingAnswer);
        },
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: <BoxShadow>[
              BoxShadow(
                  color: Colors.grey.withValues(alpha: 0.18),
                  offset: const Offset(0, 6),
                  blurRadius: 18.0),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Row(children: <Widget>[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: softTeal,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(card.tag.isEmpty ? '未分类' : card.tag,
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: brand)),
                  ),
                  const SizedBox(width: 8),
                  Text(card.typeLabel,
                      style: const TextStyle(fontSize: 12, color: muted)),
                  const Spacer(),
                  Icon(
                    flipped ? Icons.flip_rounded : Icons.flip_camera_android_rounded,
                    size: 16,
                    color: muted.withValues(alpha: 0.6),
                  ),
                ]),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(minHeight: constraints.maxHeight - 24),
                        child: Center(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 320),
                            transitionBuilder: (Widget child,
                                Animation<double> animation) {
                              final double angle =
                                  (1 - animation.value) * math.pi / 2;
                              return Transform(
                                alignment: Alignment.center,
                                transform: Matrix4.identity()
                                  ..setEntry(3, 2, 0.001)
                                  ..rotateY(angle),
                                child: child,
                              );
                            },
                            child: Text(
                              flipped ? card.back : card.front,
                              key: ValueKey<bool>(flipped),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: flipped ? 20 : 26,
                                height: 1.6,
                                fontWeight: FontWeight.w600,
                                color: ink,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Center(
                  child: Text(
                    flipped
                        ? (card.type == StudyCardType.flip
                            ? '记住了就进入下一题'
                            : '读完了就进入下一题')
                        : '点击卡片查看答案，左右滑动切换',
                    style: TextStyle(
                        fontSize: 12, color: muted.withValues(alpha: 0.8)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
