import 'dart:io';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../services/media_store.dart';

/// 统一的卡片内容渲染：支持 Markdown（标题/加粗/列表/代码/表格/链接/图片）。
///
/// 悬停提醒卡是原生 Android 视图，无法渲染 Markdown，因此在原生侧会退化为
/// 纯文本；App 内的资料库、刷题、预览统一走这里。
class MarkdownView extends StatelessWidget {
  const MarkdownView(
    this.data, {
    this.fontSize = 15,
    this.color = ink,
    this.maxLines,
    this.alignment = WrapAlignment.start,
    super.key,
  });

  final String data;
  final double fontSize;
  final Color color;
  final int? maxLines;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final Widget body = MarkdownBody(
      data: data,
      selectable: false,
      fitContent: true,
      onTapLink: (String text, String? href, String title) {},
      imageBuilder: (Uri uri, String? title, String? alt) {
        if (MediaStore.isLocal(uri.toString())) {
          return _LocalMarkdownImage(uri: uri.toString());
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.network(
            uri.toString(),
            fit: BoxFit.contain,
            errorBuilder: (BuildContext context, Object error, StackTrace? stack) =>
                const Text('图片加载失败', style: TextStyle(fontSize: 12, color: muted)),
          ),
        );
      },
      styleSheet: MarkdownStyleSheet(
        textAlign: alignment,
        p: TextStyle(fontSize: fontSize, height: 1.55, color: color),
        h1: TextStyle(
            fontSize: fontSize + 8,
            fontWeight: FontWeight.w700,
            color: color,
            height: 1.4),
        h2: TextStyle(
            fontSize: fontSize + 5,
            fontWeight: FontWeight.w700,
            color: color,
            height: 1.4),
        h3: TextStyle(
            fontSize: fontSize + 2,
            fontWeight: FontWeight.w600,
            color: color,
            height: 1.4),
        listBullet: TextStyle(fontSize: fontSize, color: color),
        blockquote: TextStyle(fontSize: fontSize, color: muted),
        blockquoteDecoration: const BoxDecoration(
          color: softTeal,
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        code: TextStyle(
            fontSize: fontSize - 1,
            color: brand,
            backgroundColor: softTeal,
            fontFamily: 'monospace'),
        codeblockDecoration: BoxDecoration(
          color: const Color(0xFFF5F7FA),
          borderRadius: BorderRadius.circular(10),
        ),
        codeblockPadding: const EdgeInsets.all(10),
        a: const TextStyle(color: brand, decoration: TextDecoration.underline),
        strong: TextStyle(fontWeight: FontWeight.w700, color: color),
        em: TextStyle(fontStyle: FontStyle.italic, color: color),
        tableHead: TextStyle(
            fontWeight: FontWeight.w700, fontSize: fontSize - 1, color: color),
        tableBody: TextStyle(fontSize: fontSize - 1, color: color),
        tableBorder: TableBorder.all(color: const Color(0xFFE3E8F0)),
        horizontalRuleDecoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0xFFE3E8F0))),
        ),
      ),
    );

    if (maxLines == null) return body;
    // 列表中做摘要：限制高度，避免长 Markdown 撑爆卡片
    return ClipRRect(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: fontSize * 1.55 * maxLines!),
        child: OverflowBox(
          alignment: Alignment.topLeft,
          maxHeight: double.infinity,
          child: body,
        ),
      ),
    );
  }
}

/// 本地媒体（相册图片）渲染。
class _LocalMarkdownImage extends StatelessWidget {
  const _LocalMarkdownImage({required this.uri});

  final String uri;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: MediaStore.fileOf(uri),
      builder: (BuildContext context, AsyncSnapshot<File?> snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SizedBox(
            height: 100,
            child: Center(
                child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))),
          );
        }
        final File? file = snapshot.data;
        if (file == null) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('图片已丢失（可能被清理）',
                style: TextStyle(fontSize: 12, color: muted)),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.file(
            file,
            fit: BoxFit.contain,
            cacheWidth: 1000,
            errorBuilder:
                (BuildContext context, Object error, StackTrace? stack) =>
                    const Text('图片无法显示',
                        style: TextStyle(fontSize: 12, color: muted)),
          ),
        );
      },
    );
  }
}

/// 带工具栏与实时预览的 Markdown 输入框。
class MarkdownField extends StatefulWidget {
  const MarkdownField({
    required this.controller,
    this.hintText = '',
    this.required = false,
    this.requiredMessage = '请填写内容',
    this.minLines = 3,
    super.key,
  });

  final TextEditingController controller;
  final String hintText;
  final bool required;
  final String requiredMessage;
  final int minLines;

  @override
  State<MarkdownField> createState() => _MarkdownFieldState();
}

class _MarkdownFieldState extends State<MarkdownField> {
  bool previewing = false;
  final FocusNode focusNode = FocusNode();

  String get text => widget.controller.text;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    focusNode.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  /// 在光标位置包裹/插入 Markdown 语法。
  void _wrap(String before, String after, [String placeholder = '']) {
    final TextSelection selection = widget.controller.selection;
    final String value = widget.controller.text;
    final int start = selection.start < 0 ? value.length : selection.start;
    final int end = selection.end < 0 ? value.length : selection.end;
    final String selected =
        value.substring(start, end).isEmpty ? placeholder : value.substring(start, end);
    final String updated = value.replaceRange(start, end, '$before$selected$after');
    widget.controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(
          offset: start + before.length + selected.length),
    );
    setState(() {});
  }

  void _insertLine(String prefix) {
    final TextSelection selection = widget.controller.selection;
    final String value = widget.controller.text;
    final int start = selection.start < 0 ? value.length : selection.start;
    final int lineStart = value.lastIndexOf('\n', start > 0 ? start - 1 : 0);
    final int insertAt = lineStart < 0 ? 0 : lineStart + 1;
    final String updated = value.replaceRange(insertAt, insertAt, prefix);
    widget.controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: insertAt + prefix.length),
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          height: 40,
          child: Row(children: <Widget>[
            TextButton.icon(
              onPressed: () => setState(() => previewing = !previewing),
              icon: Icon(
                  previewing ? Icons.edit_outlined : Icons.visibility_outlined,
                  size: 16),
              label: Text(previewing ? '编辑' : '预览'),
              style: TextButton.styleFrom(
                  foregroundColor: brand,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 2),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: <Widget>[
                  _toolButton(Icons.format_bold_rounded,
                      () => _wrap('**', '**', '加粗')),
                  _toolButton(Icons.format_italic_rounded,
                      () => _wrap('*', '*', '斜体')),
                  _toolButton(Icons.title_rounded, () => _insertLine('## ')),
                  _toolButton(Icons.format_list_bulleted_rounded,
                      () => _insertLine('- ')),
                  _toolButton(Icons.code_rounded, () => _wrap('`', '`', '代码')),
                  _toolButton(Icons.link_rounded,
                      () => _wrap('[', '](https://)', '链接文字')),
                  _toolButton(Icons.image_outlined, _insertImage),
                ]),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 2),
        if (previewing)
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 96),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: text.trim().isEmpty
                ? Text(widget.hintText,
                    style: const TextStyle(fontSize: 14, color: muted))
                : MarkdownView(text, fontSize: 14),
          )
        else
          Container(
            height: 168,
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F8FA),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE3E8F0)),
            ),
            // 用 EditableText（无任何 Material 装饰），彻底避免主题的
            // InputDecorator 边框/填充混进来；hint 自己画在底层。
            child: SingleChildScrollView(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => focusNode.requestFocus(),
                child: Stack(
                  children: <Widget>[
                    if (text.isEmpty)
                      Text(
                        widget.hintText,
                        style: const TextStyle(
                            fontSize: 13, height: 1.5, color: muted),
                      ),
                    EditableText(
                      controller: widget.controller,
                      focusNode: focusNode,
                      style:
                          const TextStyle(fontSize: 14, height: 1.5, color: ink),
                      cursorColor: primary,
                      backgroundCursorColor: const Color(0xFFB9C9C6),
                      selectionColor: softTeal,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      rendererIgnoresPointer: false,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 图片按钮：可选网络链接或从相册插入本地图片。
  Future<void> _insertImage() async {
    final String? choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      builder: (BuildContext sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          ListTile(
            leading: const Icon(Icons.link_rounded, color: brand),
            title: const Text('网络图片链接'),
            subtitle: const Text('插入 https:// 开头的图片地址'),
            onTap: () => Navigator.pop(sheetContext, 'link'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined, color: brand),
            title: const Text('从相册选择'),
            subtitle: const Text('图片会复制到 App 内，离线也能看'),
            onTap: () => Navigator.pop(sheetContext, 'album'),
          ),
        ]),
      ),
    );
    if (choice == 'link') {
      _wrap('![', '](https://)', '图片描述');
      return;
    }
    if (choice != 'album') return;
    final String? uri = await MediaStore.pickImage();
    if (uri == null) return;
    final TextSelection selection = widget.controller.selection;
    final String value = widget.controller.text;
    final int start = selection.start < 0 ? value.length : selection.start;
    final int end = selection.end < 0 ? value.length : selection.end;
    final String insertion = '\n![]($uri)\n';
    widget.controller.value = TextEditingValue(
      text: value.replaceRange(start, end, insertion),
      selection: TextSelection.collapsed(offset: start + insertion.length),
    );
    setState(() {});
  }

  Widget _toolButton(IconData icon, VoidCallback onTap) {
    return IconButton(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      color: muted,
      splashRadius: 18,
      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      tooltip: null,
    );
  }
}

/// 纯文本版的 Markdown 输出（用于悬停卡片预览、系统分享等无法渲染的场合）。
String stripMarkdown(String source) {
  String result = source;
  // 图片与链接：[text](url) / ![alt](url)
  result = result.replaceAllMapped(
      RegExp(r'!\[([^\]]*)\]\(([^)]*)\)'), (Match match) => match.group(1) ?? '');
  result = result.replaceAllMapped(
      RegExp(r'\[([^\]]*)\]\(([^)]*)\)'), (Match match) => match.group(1) ?? '');
  // 行内代码、加粗、斜体、删除线
  result = result.replaceAll(RegExp(r'`{1,3}([^`]*)`{1,3}'), r'$1');
  result = result.replaceAll(RegExp(r'\*\*([^*]+)\*\*'), r'$1');
  result = result.replaceAll(RegExp(r'(?<!\*)\*([^*]+)\*(?!\*)'), r'$1');
  result = result.replaceAll(RegExp(r'__([^_]+)__'), r'$1');
  result = result.replaceAll(RegExp(r'~~([^~]+)~~'), r'$1');
  // 标题符号、引用、列表符号
  result = result.replaceAllMapped(
      RegExp(r'^\s{0,3}#{1,6}\s*', multiLine: true), (Match _) => '');
  result = result.replaceAllMapped(
      RegExp(r'^\s{0,3}>\s?', multiLine: true), (Match _) => '');
  result = result.replaceAllMapped(
      RegExp(r'^\s{0,3}[-*+]\s+', multiLine: true), (Match _) => '· ');
  result = result.replaceAllMapped(
      RegExp(r'^\s{0,3}\d+\.\s+', multiLine: true), (Match match) => '');
  // 分隔线
  result = result.replaceAllMapped(
      RegExp(r'^\s{0,3}([-*_]\s*){3,}$', multiLine: true), (Match _) => '');
  return result.trim();
}
