import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../data/huanri_store.dart';
import '../domain/models.dart';
import '../services/link_import.dart';
import 'orca_input.dart';

/// 从 GitHub / Gitee 链接解析 Markdown 资料并导入资料库。
/// 原有「批量导入」（粘贴文本）路径不在这里，保持原样不动。
class LinkImportPage extends StatefulWidget {
  const LinkImportPage({required this.store, super.key});

  final HuanriStore store;

  @override
  State<LinkImportPage> createState() => _LinkImportPageState();
}

class _LinkImportPageState extends State<LinkImportPage> {
  final TextEditingController _urlController = TextEditingController();
  LinkImportResult? _result;
  String? _error;
  bool _parsing = false;
  bool _importing = false;
  bool _skipExisting = true;

  static const String _hint = '支持：\n'
      '· 仓库主页 https://github.com/owner/repo\n'
      '· 子目录 https://github.com/owner/repo/tree/main/docs\n'
      '· 单个文件 https://github.com/owner/repo/blob/main/a.md\n'
      '· Gitee 同理，也支持 raw / api.github.com 地址';

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  List<LinkMarkdownCard> get _pending {
    final LinkImportResult? result = _result;
    if (result == null) return const <LinkMarkdownCard>[];
    if (!_skipExisting) return result.cards;
    final Set<String> existing = widget.store.cards
        .map((StudyCard card) => cardDedupeKey(card.front))
        .toSet();
    return result.cards
        .where((LinkMarkdownCard card) =>
            !existing.contains(cardDedupeKey(card.content)))
        .toList(growable: false);
  }

  Future<void> _parse() async {
    if (_parsing) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _parsing = true;
      _error = null;
      _result = null;
    });
    try {
      final LinkImportResult result =
          await LinkImportService().parse(_urlController.text);
      if (!mounted) return;
      setState(() => _result = result);
    } on LinkImportException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '解析失败：$e');
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _import() async {
    final List<LinkMarkdownCard> pending = _pending;
    if (pending.isEmpty || _importing) return;
    setState(() => _importing = true);
    try {
      final List<StudyCard> cards = pending
          .map((LinkMarkdownCard card) => StudyCard(
                id: widget.store.nextId(),
                front: card.content,
                tag: card.tag,
              ))
          .toList(growable: false);
      await widget.store.saveCards(cards);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已导入 ${cards.length} 张资料到资料库')));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _importing = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导入失败：$e')));
    }
  }

  Widget _preview(LinkMarkdownCard card) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(card.title,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600, color: ink)),
              const SizedBox(height: 4),
              Text(card.content,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: muted)),
              const SizedBox(height: 6),
              Text('${card.tag} · ${card.path}',
                  style: const TextStyle(fontSize: 11, color: muted)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final LinkImportResult? result = _result;
    final int pendingCount = _pending.length;
    final int skipped = result == null ? 0 : result.cards.length - pendingCount;
    final List<LinkMarkdownCard> preview = pendingCount > 0
        ? _pending.take(6).toList(growable: false)
        : <LinkMarkdownCard>[];

    return Scaffold(
      backgroundColor: canvas,
      appBar: AppBar(
        title: const Text('从链接导入',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: <Widget>[
          const _Section(
            title: '支持哪些链接',
            child: Text(_hint,
                style: TextStyle(fontSize: 12, height: 1.6, color: muted)),
          ),
          _Section(
            title: '仓库或文件链接',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                OrcaInput(
                  controller: _urlController,
                  hintText: '粘贴 GitHub / Gitee 地址',
                  onSubmitted: (_) => _parse(),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 44,
                  child: FilledButton(
                    onPressed: _parsing ? null : _parse,
                    child: _parsing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Text('解析链接'),
                  ),
                ),
                if (_parsing) ...<Widget>[
                  const SizedBox(height: 10),
                  const LinearProgressIndicator(minHeight: 4),
                  const SizedBox(height: 6),
                  const Text('正在读取仓库，请稍候…',
                      style: TextStyle(fontSize: 12, color: muted)),
                ],
              ],
            ),
          ),
          if (_error != null)
            _Section(
              title: '解析失败',
              child: Text(_error!,
                  style: const TextStyle(fontSize: 13, color: orcaDestructive)),
            ),
          if (result != null) ...<Widget>[
            _Section(
              title: '解析结果',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '来源：${result.sourceLabel} · 共 ${result.cards.length} 张卡片'
                    '${result.skipped > 0 ? '，跳过 ${result.skipped} 个文件' : ''}',
                    style: const TextStyle(fontSize: 13, color: ink),
                  ),
                  if (result.truncated)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text('仓库文件较多，仅解析前 60 个 Markdown 文件。',
                          style:
                              TextStyle(fontSize: 12, color: orcaWarning)),
                    ),
                  if (result.cards.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text('没有找到可导入的 Markdown 资料。',
                          style: TextStyle(fontSize: 12, color: muted)),
                    ),
                  for (final LinkMarkdownCard card in preview) ...<Widget>[
                    const SizedBox(height: 10),
                    _preview(card),
                  ],
                  if (result.cards.length > preview.length)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('仅预览前 ${preview.length} 张，导入会包含全部。',
                          style: const TextStyle(fontSize: 11, color: muted)),
                    ),
                ],
              ),
            ),
            _Section(
              title: '导入选项',
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _skipExisting,
                onChanged: (bool value) =>
                    setState(() => _skipExisting = value),
                title: const Text('跳过资料库中已存在的资料',
                    style: TextStyle(fontSize: 13, color: ink)),
                subtitle: const Text('按正文比对（忽略大小写与答案区）',
                    style: TextStyle(fontSize: 12, color: muted)),
              ),
            ),
            SizedBox(
              height: 50,
              child: FilledButton(
                onPressed: pendingCount == 0 || _importing ? null : _import,
                child: _importing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : Text('确认导入 $pendingCount 张卡片'
                        '${skipped > 0 ? '（跳过 $skipped 张已存在）' : ''}'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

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
              child,
            ],
          ),
        ),
      ),
    );
  }
}
