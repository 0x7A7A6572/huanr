import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../data/huanri_store.dart';
import '../domain/models.dart';
import '../services/content_pack.dart';
import '../services/law_pack.dart';
import 'link_import_page.dart';

/// 资料包市场：内置英语词表，选择范围后分批导入资料库。
class ContentPackPage extends StatefulWidget {
  const ContentPackPage({required this.store, super.key});

  final HuanriStore store;

  @override
  State<ContentPackPage> createState() => _ContentPackPageState();
}

class _ContentPackPageState extends State<ContentPackPage> {
  List<ContentPack>? packs;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final List<ContentPack> loaded = await ContentPackLoader.loadAll();
      if (!mounted) return;
      setState(() => packs = loaded);
    } catch (e) {
      if (!mounted) return;
      setState(() => error = e.toString());
    }
  }

  /// 资料包市场顶部的「从链接导入」入口；原手动导入页面完全不受影响。
  Widget _linkImportEntry() {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
          builder: (BuildContext context) =>
              LinkImportPage(store: widget.store),
        )),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: <Widget>[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: softTeal,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.link_rounded, color: brand, size: 20),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('从链接导入',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: ink)),
                  SizedBox(height: 4),
                  Text('粘贴 GitHub / Gitee 地址，自动解析 Markdown 资料',
                      style: TextStyle(fontSize: 12, color: muted)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: muted, size: 20),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: canvas,
      appBar: AppBar(
        title: const Text('资料包',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
      ),
      body: error != null
          ? Center(
              child: Text('资料包加载失败：$error',
                  style: const TextStyle(color: muted)))
          : packs == null
              ? const Center(child: CircularProgressIndicator())
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  itemCount: packs!.length + 1,
                  separatorBuilder: (BuildContext context, int index) =>
                      const SizedBox(height: 12),
                  itemBuilder: (BuildContext context, int index) {
                    if (index == 0) return _linkImportEntry();
                    final ContentPack pack = packs![index - 1];
                    return Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => _openPack(pack),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(children: <Widget>[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: softTeal,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(pack.tag,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: brand)),
                                ),
                                const Spacer(),
                                Text('${pack.count} 条',
                                    style: const TextStyle(
                                        fontSize: 13, color: muted)),
                                const SizedBox(width: 4),
                                const Icon(Icons.chevron_right_rounded,
                                    color: muted, size: 20),
                              ]),
                              const SizedBox(height: 10),
                              Text(pack.name,
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: ink)),
                              const SizedBox(height: 4),
                              Text(pack.description,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      height: 1.5,
                                      color: muted)),
                              const SizedBox(height: 8),
                              Text('来源：${pack.source} · ${pack.license}',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: muted.withValues(alpha: 0.7))),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }

  Future<void> _openPack(ContentPack pack) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (BuildContext context) =>
          _PackDetailPage(store: widget.store, pack: pack),
    ));
  }
}

class _PackDetailPage extends StatefulWidget {
  const _PackDetailPage({required this.store, required this.pack});

  final HuanriStore store;
  final ContentPack pack;

  @override
  State<_PackDetailPage> createState() => _PackDetailPageState();
}

class _PackDetailPageState extends State<_PackDetailPage> {
  String group = '全部';
  bool skipExisting = true;
  bool importing = false;

  bool get isLazyPack => pack.isLazy;
  LawPackMeta? lawMeta;
  int importedCount = 0;
  String? importError;

  @override
  void initState() {
    super.initState();
    if (isLazyPack) {
      LawPackLoader.loadMeta().then<void>((LawPackMeta meta) {
        if (mounted) setState(() => lawMeta = meta);
      }, onError: (Object e) {
        if (mounted) setState(() => importError = e.toString());
      });
    }
  }

  ContentPack get pack => widget.pack;

  List<PackCard> get selectedCards {
    if (group == '全部') return pack.cards;
    return pack.cards
        .where((PackCard card) => ContentPack.groupOf(card.front).contains(group))
        .toList(growable: false);
  }

  List<PackCard> get toImport {
    final List<PackCard> cards = selectedCards;
    if (!skipExisting) return cards;
    // 去重键按去掉答案区后的正文比较，避免资料库里的卡片带 `::: answer` 区块时对不上。
    final Set<String> existing = widget.store.cards
        .map((StudyCard card) => cardDedupeKey(card.front))
        .toSet();
    return cards
        .where((PackCard card) => !existing.contains(cardDedupeKey(card.content)))
        .toList(growable: false);
  }

  Future<void> _import() async {
    final List<PackCard> cards = toImport;
    if (cards.isEmpty) return;
    setState(() => importing = true);
    try {
      final List<StudyCard> studyCards = <StudyCard>[];
      for (final PackCard card in cards) {
        studyCards.add(StudyCard(
          id: widget.store.nextId(),
          front: card.content,
          tag: card.tag,
        ));
      }
      await widget.store.saveCards(studyCards);
      if (!mounted) return;
      setState(() => importing = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('已导入 ${cards.length} 条到资料库'),
      ));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => importing = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('导入失败：$e'),
      ));
    }
  }

  /// 全量法律包：逐块解压、逐批加入资料库，每批之间让出事件循环，避免卡界面。
  Future<void> _importAllLazy() async {
    final LawPackMeta? meta = lawMeta;
    if (meta == null || importing) return;
    setState(() {
      importing = true;
      importedCount = 0;
      importError = null;
    });
    try {
      for (int chunk = 0; chunk < meta.chunkCount; chunk++) {
        final List<LawCard> cards = await LawPackLoader.loadChunk(chunk);
        final List<StudyCard> studyCards = <StudyCard>[];
        for (final LawCard card in cards) {
          studyCards.add(StudyCard(
            id: widget.store.nextId(),
            front: card.front,
            tag: '法律·${card.category}',
          ));
        }
        widget.store.appendCardsWithoutPersist(studyCards);
        if (!mounted) return;
        setState(() => importedCount += studyCards.length);
        await Future<void>.delayed(Duration.zero);
      }
      await widget.store.persistNow();
      if (!mounted) return;
      setState(() => importing = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('已导入 $importedCount 条到资料库'),
      ));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        importing = false;
        importError = e.toString();
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('导入失败：$e'),
      ));
    }
  }

  Widget _buildLazyBody() {
    final LawPackMeta? meta = lawMeta;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(pack.description,
                  style: const TextStyle(fontSize: 13, color: muted)),
              const SizedBox(height: 10),
              Text(
                meta == null
                    ? '正在读取资料包信息…'
                    : '共 ${meta.count} 条，分 ${meta.chunkCount} 批导入；每批之间让出界面，不按条文拆分。',
                style: const TextStyle(fontSize: 13, color: muted),
              ),
              const SizedBox(height: 8),
              if (importing)
                LinearProgressIndicator(
                  value: meta == null || meta.count == 0
                      ? null
                      : importedCount / meta.count,
                  minHeight: 6,
                ),
              if (importedCount > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('已导入 $importedCount 条',
                      style: const TextStyle(fontSize: 13, color: brand)),
                ),
              if (importError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('读取/导入失败：$importError',
                      style: const TextStyle(fontSize: 12, color: muted)),
                ),
            ],
          ),
        ),
        const Spacer(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: ElevatedButton(
            onPressed: meta == null || importing ? null : _importAllLazy,
            child: Text(importing ? '正在导入…' : '全量导入（分批）'),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<PackCard> selected = selectedCards;
    final List<PackCard> pending = toImport;
    final int skipped = selected.length - pending.length;
    return Scaffold(
      backgroundColor: canvas,
      appBar: AppBar(
        title: Text(pack.name,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
      ),
      body: isLazyPack
          ? _buildLazyBody()
          : Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(pack.description,
                          style: const TextStyle(fontSize: 13, color: muted)),
                      const SizedBox(height: 12),
                      const Text('选择范围',
                          style: TextStyle(fontSize: 13, color: muted)),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 36,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: <Widget>[
                            for (final String option in <String>[
                              '全部',
                              ...ContentPack.letterGroups,
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(option),
                                  selected: group == option,
                                  onSelected: (_) =>
                                      setState(() => group = option),
                                  labelStyle: TextStyle(
                                    fontSize: 12,
                                    fontWeight: group == option
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: group == option ? Colors.white : ink,
                                  ),
                                  selectedColor: orcaPrimary,
                                  backgroundColor: orcaSecondary,
                                  side: BorderSide.none,
                                  showCheckmark: false,
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(children: <Widget>[
                        Switch(
                          value: skipExisting,
                          onChanged: (bool value) =>
                              setState(() => skipExisting = value),
                        ),
                        const Expanded(
                          child: Text('跳过资料库中已存在的条目',
                              style: TextStyle(fontSize: 13, color: muted)),
                        ),
                      ]),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    itemCount: selected.length > 30 ? 30 : selected.length,
                    itemBuilder: (BuildContext context, int index) {
                      final PackCard card = selected[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(card.front,
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: ink)),
                                if (card.back.isNotEmpty) ...<Widget>[
                                  const SizedBox(height: 2),
                                  Text(card.back,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 12, color: muted)),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                    child: SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton(
                        onPressed:
                            importing || pending.isEmpty ? null : _import,
                        child: importing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : Text(pending.isEmpty
                                ? '没有可导入的条目'
                                : '导入 ${pending.length} 条${skipped > 0 ? '（跳过 $skipped 条已存在）' : ''}'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
