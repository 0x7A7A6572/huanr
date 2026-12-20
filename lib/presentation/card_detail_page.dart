import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../data/huanri_store.dart';
import '../domain/models.dart';
import 'markdown_view.dart';
import 'screens.dart' show CardFormPage;

/// Opening or editing a detail is deliberately not an advertisement exposure.
class CardDetailPage extends StatefulWidget {
  const CardDetailPage({required this.store, required this.cardId, super.key});
  final HuanriStore store;
  final int cardId;
  @override
  State<CardDetailPage> createState() => _CardDetailPageState();
}

class _CardDetailPageState extends State<CardDetailPage> {
  StudyCard? card;
  Map<String, Object?> stats = {};
  bool loading = true;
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
      if (mounted) {
        setState(() {
          card = current;
          stats = values;
          loading = false;
          error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          error = '读取失败，请重试';
        });
      }
    }
  }

  String time(Object? value) => value is int && value > 0
      ? DateTime.fromMillisecondsSinceEpoch(value)
          .toLocal()
          .toString()
          .split('.')
          .first
      : '尚无记录';
  Widget section(String title, Widget body) => Card(
      child: Padding(
          padding: const EdgeInsets.all(18),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            body
          ])));
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(
          title: const Text('知识详情'),
          leading: BackButton(onPressed: () => Navigator.pop(context)),
          actions: [
            TextButton(
                onPressed: card == null
                    ? null
                    : () async {
                        await Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                                builder: (_) => CardFormPage(
                                    store: widget.store, original: card!)));
                        if (mounted) await _reload();
                      },
                child: const Text('编辑'))
          ]),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(
                  child: TextButton(onPressed: _reload, child: Text(error!)))
              : card == null
                  ? const Center(child: Text('该资料已删除或不存在，不会随机替换资料。'))
                  : ListView(padding: const EdgeInsets.all(16), children: [
                      section('正文', MarkdownView(card!.content)),
                      section(
                          '艾宾浩斯遗忘曲线 · 复习过程',
                          Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                    '蓝线：理论衰减示意（e^−t，t为归一化时间），非本人实际记忆率，无个人百分比。'),
                                const SizedBox(height: 12),
                                Semantics(
                                    label: '理论记忆随时间衰减示意，不是个人测量数据',
                                    child: const SizedBox(
                                        height: 130,
                                        width: double.infinity,
                                        child: CustomPaint(
                                            painter: _TheoryCurve()))),
                                const Text('实心节点：真实复习记录；空心节点：当前调度计划（不是已经复习）。'),
                                const SizedBox(height: 8),
                                Text(stats['last_remembered_at'] == null
                                    ? '● 尚无显式「已记住」记录，不能生成真实历史曲线。'
                                    : '● 最近显式记住：${time(stats['last_remembered_at'])}'),
                                if (stats['next_visible_at'] != null)
                                  Text(
                                      '○ 下次允许抽取：${time(stats['next_visible_at'])}'),
                                const Text(
                                    '只保存最近复习状态，更早节点未知；没有真实回忆测试，不推算个人记忆率。'),
                              ])),
                      section(
                          '统计数据',
                          Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                    '知识正文实际可见次数（自启用后）：${stats['exposure_count'] ?? 0}'),
                                Text('首次曝光：${time(stats['first_visible_at'])}'),
                                Text('最近曝光：${time(stats['last_visible_at'])}'),
                                Text('显式「已记住」次数：${stats['review_count'] ?? 0}'),
                                Text('掌握进度：${card!.hits}/3（封顶进度，不是曝光或测试正确率）'),
                                Text(
                                    '最近显式记住：${time(stats['last_remembered_at'])}'),
                                Text('统计起始时间：${time(stats['started_at'])}'),
                                const SizedBox(height: 8),
                                const Text(
                                    '仅本地统计。通知投递不证明屏幕可见，不计曝光；纯营销红包、预加载、选卡、详情及编辑也不计曝光。历史曝光未知，不补造。显式记住次数不等于完整学习次数。'),
                              ])),
                    ]));
}

class _TheoryCurve extends CustomPainter {
  const _TheoryCurve();
  @override
  void paint(Canvas canvas, Size size) {
    final axis = Paint()
      ..color = const Color(0xFF999999)
      ..strokeWidth = 1;
    canvas.drawLine(
        Offset(0, size.height - 6), Offset(size.width, size.height - 6), axis);
    final path = Path();
    for (var i = 0; i <= 100; i++) {
      final x = size.width * i / 100;
      final y = 6 + (size.height - 18) * (1 - math.exp(-i / 25));
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF3876B5)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(covariant _TheoryCurve oldDelegate) => false;
}
