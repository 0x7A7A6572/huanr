import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../data/huanri_store.dart';
import '../domain/models.dart';
import 'markdown_view.dart';
import 'screens.dart' show CardFormPage;

/// Detail and edit are not advertisement exposures or explicit review events.
class CardDetailPage extends StatefulWidget {
  const CardDetailPage({required this.store, required this.cardId, super.key});
  final HuanriStore store;
  final int cardId;

  @override
  State<CardDetailPage> createState() => _CardDetailPageState();
}

class _CardDetailPageState extends State<CardDetailPage> {
  StudyCard? card;
  Map<String, Object?> stats = <String, Object?>{};
  List<Map<String, Object?>> events = <Map<String, Object?>>[];
  bool loading = true;
  bool more = false;
  bool loadingMore = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      widget.store.repository.invalidate();
      final current = await widget.store.cardById(widget.cardId);
      final values =
          await widget.store.repository.detailStatistics(widget.cardId);
      final history = await widget.store.repository.reviewEvents(widget.cardId);
      if (!mounted) return;
      setState(() {
        card = current;
        stats = values;
        events = history;
        more = history.length == 30;
        loading = false;
        error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = '读取失败，请重试';
      });
    }
  }

  Future<void> _loadMore() async {
    if (loadingMore || !more) return;
    setState(() => loadingMore = true);
    try {
      final next = await widget.store.repository
          .reviewEvents(widget.cardId, offset: events.length);
      if (!mounted) return;
      final known = events.map((event) => event['event_id']).toSet();
      final older = next
          .where((event) => !known.contains(event['event_id']))
          .toList(growable: false);
      setState(() {
        // Each page is chronological; older pages belong before the current one.
        events = <Map<String, Object?>>[...older, ...events];
        more = next.length == 30;
      });
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  String time(Object? value) {
    if (value is! int || value <= 0) return '尚无记录';
    return DateTime.fromMillisecondsSinceEpoch(value)
        .toLocal()
        .toString()
        .split('.')
        .first;
  }

  String _gap(Object? previous, Object? current) {
    if (previous is! int || current is! int || current < previous) {
      return '真实记录';
    }
    final minutes = ((current - previous) / 60000).round();
    if (minutes < 1) return '同一分钟';
    if (minutes < 60) return '距上次 $minutes 分钟';
    if (minutes < 1440) return '距上次 ${(minutes / 60).round()} 小时';
    return '距上次 ${(minutes / 1440).round()} 天';
  }

  Widget section(String title, Widget body, {Widget? action}) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: orcaCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: orcaBorder),
      ),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(children: <Widget>[
              Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: ink))),
              if (action != null) action,
            ]),
            const SizedBox(height: 12),
            body,
          ]));

  Widget spaced(Widget child) =>
      Padding(padding: const EdgeInsets.only(bottom: 16), child: child);

  /// 正文卡片：和开屏知识区域一致，卡内带一对浅色大引号装饰。引号铺在正文之下，
  /// 外面包 IgnorePointer，因此不遮挡文字、不影响正文独立滚动与点击。
  Widget splashBodyCard({required String tag, required Widget child}) {
    final theme = SplashTheme.forTag(tag);
    final quoteStyle = TextStyle(
      fontSize: 72,
      height: 1,
      fontWeight: FontWeight.w700,
      color: theme.brand.withValues(alpha: 0.10),
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: orcaCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: orcaBorder),
      ),
      child: Stack(children: <Widget>[
        Positioned.fill(
          child: IgnorePointer(
            child: Stack(children: <Widget>[
              Align(
                alignment: Alignment.topLeft,
                child: Text('\u201C',
                    key: const ValueKey('detail-quote-open'),
                    style: quoteStyle),
              ),
              Align(
                alignment: Alignment.bottomRight,
                child: Text('\u201D',
                    key: const ValueKey('detail-quote-close'),
                    style: quoteStyle),
              ),
            ]),
          ),
        ),
        child,
      ]),
    );
  }

  Widget infoAction() => IconButton(
      onPressed: explain,
      tooltip: '复习与统计说明',
      icon: const Icon(Icons.info_outline_rounded, size: 20, color: muted));

  void explain() => showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
              title: const Text('复习与统计说明'),
              content: const SingleChildScrollView(
                  child: Text(
                      '实心节点只来自本版起用户明确点击的「已记住」，详情、编辑、曝光和预加载不算复习。旧版汇总计数与最近状态保留，但不反推或补造历史节点。\n\n曝光只统计启用后可证明的正文可见信号；通知投递、纯营销红包、选卡和详情不计。掌握进度封顶 3，不是测试正确率。\n\n理论衰减线使用 e^−t（归一化时间），仅解释调度思路，不是个人测量记忆率；空心计划也不是已经复习。')),
              actions: <Widget>[
                TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('知道了')),
              ]));

  Widget metric(String value, String label) =>
      Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value,
                style: const TextStyle(
                    fontSize: 36, fontWeight: FontWeight.w500, color: ink))),
        const SizedBox(height: 4),
        Text(label,
            textAlign: TextAlign.center,
            maxLines: 2,
            style: const TextStyle(fontSize: 12, color: muted)),
      ]);

  Widget datum(String label, Object? value) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child:
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        SizedBox(
            width: 76,
            child: Text(label,
                style: const TextStyle(fontSize: 12, color: muted))),
        const SizedBox(width: 12),
        Expanded(
            child: Text(time(value),
                style: const TextStyle(fontSize: 13, color: ink))),
      ]));

  Widget timelineNode(int index) {
    final event = events[index];
    final stamp = time(event['remembered_at']).replaceFirst(' ', '\n');
    final gap = index == 0
        ? '真实记录'
        : _gap(events[index - 1]['remembered_at'], event['remembered_at']);
    return Semantics(
        label: '真实已记住，${time(event['remembered_at'])}，$gap',
        child: SizedBox(
            width: 140,
            child: Column(children: <Widget>[
              Text(stamp,
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(fontSize: 12, color: ink, height: 1.35)),
              const SizedBox(height: 8),
              SizedBox(
                  height: 14,
                  child: Stack(alignment: Alignment.center, children: <Widget>[
                    Positioned(
                        left: 0,
                        right: 0,
                        child: Container(height: 1, color: orcaBorder)),
                    Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                            color: ink, shape: BoxShape.circle)),
                  ])),
              const SizedBox(height: 6),
              const Text('已记住', style: TextStyle(fontSize: 11, color: ink)),
              const SizedBox(height: 2),
              Text(gap,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 10, color: muted)),
            ])));
  }

  Widget reviewProcess() {
    final next = stats['next_visible_at'];
    final hasPlan = next is int && next > 0;
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(spacing: 16, runSpacing: 4, children: <Widget>[
            const Text('● 真实已记住', style: TextStyle(fontSize: 12, color: muted)),
            if (hasPlan)
              const Text('○ 下次抽取计划',
                  style: TextStyle(fontSize: 12, color: muted)),
          ]),
          const SizedBox(height: 12),
          if (events.isEmpty)
            Container(
                key: const ValueKey('review-empty'),
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
                decoration: BoxDecoration(
                    color: orcaMuted, borderRadius: BorderRadius.circular(10)),
                child: const Text('尚无本版真实复习节点；曝光和详情不会补入',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: muted)))
          else ...<Widget>[
            const Align(
                alignment: Alignment.centerRight,
                child: Text('复习时间（早 → 晚）',
                    style: TextStyle(fontSize: 11, color: muted))),
            const SizedBox(height: 4),
            Scrollbar(
                child: SingleChildScrollView(
                    key: const ValueKey('review-timeline-scroll'),
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(children: <Widget>[
                      for (var i = 0; i < events.length; i++) timelineNode(i),
                    ]))),
          ],
          if (hasPlan)
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Icon(Icons.circle_outlined, size: 14, color: muted),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text('下次允许抽取：${time(next)}',
                              style:
                                  const TextStyle(fontSize: 12, color: muted))),
                    ])),
          if (more)
            Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                    onPressed: loadingMore ? null : _loadMore,
                    child: Text(loadingMore ? '读取中…' : '查看更早真实节点'))),
          const SizedBox(height: 10),
          Text('完整事件历史自 ${time(stats['review_history_started_at'])} 起前向记录',
              style: const TextStyle(fontSize: 11, color: muted)),
          if (events.isEmpty && stats['last_remembered_at'] != null)
            datum('旧版最近状态', stats['last_remembered_at']),
        ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      backgroundColor: orcaMuted,
      appBar: AppBar(
          title: const Text('知识详情'),
          leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.pop(context)),
          actions: <Widget>[
            TextButton(
                onPressed: card == null
                    ? null
                    : () async {
                        await Navigator.push<void>(
                            context,
                            MaterialPageRoute<void>(
                                builder: (_) => CardFormPage(
                                    store: widget.store, original: card!)));
                        if (mounted) await _reload();
                      },
                child: const Text('编辑')),
          ]),
      body: SafeArea(
          top: false,
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : error != null
                  ? Center(
                      child:
                          TextButton(onPressed: _reload, child: Text(error!)))
                  : card == null
                      ? const Center(child: Text('该资料已删除或不存在，不会随机替换资料。'))
                      : LayoutBuilder(builder: (context, constraints) {
                          final available = constraints.hasBoundedHeight
                              ? constraints.maxHeight
                              : 640.0;
                          final bodyHeight = math.max(120.0, available * 0.5);
                          return ListView(
                              key: const ValueKey('detail-scroll'),
                              padding:
                                  const EdgeInsets.fromLTRB(16, 12, 16, 24),
                              children: <Widget>[
                                spaced(SizedBox(
                                    key: const ValueKey('detail-body-card'),
                                    height: bodyHeight,
                                    child: splashBodyCard(
                                        tag: card!.tag,
                                        child: SizedBox.expand(
                                            child: Scrollbar(
                                                child: SingleChildScrollView(
                                                    key: const ValueKey(
                                                        'detail-body-scroll'),
                                                    padding:
                                                        const EdgeInsets.only(
                                                            right: 4),
                                                    child: SplashKnowledgeView(
                                                        data: card!.content,
                                                        tag: card!.tag))))))),
                                spaced(section('复习时间线', reviewProcess(),
                                    action: infoAction())),
                                spaced(section(
                                    '统计数据',
                                    Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: <Widget>[
                                                Expanded(
                                                    child: metric(
                                                        '${stats['exposure_count'] ?? 0}',
                                                        '正文曝光')),
                                                Expanded(
                                                    child: metric(
                                                        '${stats['review_count'] ?? 0}',
                                                        '显式已记住')),
                                                Expanded(
                                                    child: metric(
                                                        '${card!.hits}/3',
                                                        '掌握进度')),
                                              ]),
                                          const SizedBox(height: 14),
                                          const Divider(),
                                          datum('首次曝光',
                                              stats['first_visible_at']),
                                          datum(
                                              '最近曝光', stats['last_visible_at']),
                                          datum('最近记住',
                                              stats['last_remembered_at']),
                                          datum('统计起始', stats['started_at']),
                                        ]),
                                    action: infoAction())),
                                spaced(section(
                                    '理论遗忘曲线',
                                    Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          const Text('衰减趋势示意 · 非个人记忆率',
                                              style: TextStyle(
                                                  fontSize: 12, color: muted)),
                                          const SizedBox(height: 8),
                                          Semantics(
                                              label: '理论记忆随时间衰减示意，不是个人测量数据',
                                              child: const SizedBox(
                                                  height: 72,
                                                  width: double.infinity,
                                                  child: CustomPaint(
                                                      painter:
                                                          _TheoryCurve()))),
                                          const Align(
                                              alignment: Alignment.centerRight,
                                              child: Text('归一化时间 →',
                                                  style: TextStyle(
                                                      fontSize: 11,
                                                      color: muted))),
                                        ]),
                                    action: infoAction())),
                              ]);
                        })));
}

class _TheoryCurve extends CustomPainter {
  const _TheoryCurve();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(Offset(0, size.height - 4),
        Offset(size.width, size.height - 4), Paint()..color = orcaBorder);
    final path = Path();
    for (var i = 0; i <= 100; i++) {
      final x = size.width * i / 100;
      final y = 4 + (size.height - 12) * (1 - math.exp(-i / 25));
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = muted
          ..strokeWidth = 1.5
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(covariant _TheoryCurve oldDelegate) => false;
}
