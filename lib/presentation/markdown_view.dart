import 'dart:io';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../app_theme.dart';
import '../services/media_store.dart';
import '../services/url_opener.dart';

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
    this.bold = false,
    super.key,
  });

  final String data;
  final double fontSize;
  final Color color;
  final int? maxLines;
  final WrapAlignment alignment;

  /// 整段加粗（回忆卡题目用，和答案区分开）。
  final bool bold;

  /// 媒体占位语法：`@[video](url)` / `@[audio](url)`。
  static final RegExp _mediaPattern =
      RegExp(r'@\[(video|audio)\]\(([^)\s]+)\)');

  @override
  Widget build(BuildContext context) {
    final List<_MdSegment> segments = _splitMedia(data);
    if (segments.length == 1 && segments.first.text != null) {
      return _buildMarkdown(context, segments.first.text!);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final _MdSegment segment in segments)
          if (segment.text != null)
            _buildMarkdown(context, segment.text!)
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: _MarkdownMedia(
                uri: segment.url!,
                kind: segment.kind!,
                fontSize: fontSize,
              ),
            ),
      ],
    );
  }

  List<_MdSegment> _splitMedia(String source) {
    final List<_MdSegment> segments = <_MdSegment>[];
    int last = 0;
    for (final Match match in _mediaPattern.allMatches(source)) {
      if (match.start > last) {
        segments.add(_MdSegment(text: source.substring(last, match.start)));
      }
      segments.add(_MdSegment(kind: match.group(1), url: match.group(2)));
      last = match.end;
    }
    if (last < source.length) {
      segments.add(_MdSegment(text: source.substring(last)));
    }
    return segments
        .where((_MdSegment segment) =>
            (segment.text?.trim().isNotEmpty ?? false) || segment.kind != null)
        .toList();
  }

  Widget _buildMarkdown(BuildContext context, String source) {
    final Widget body = MarkdownBody(
      data: source,
      selectable: false,
      fitContent: true,
      onTapLink: (String text, String? href, String title) {
        if (href != null && href.isNotEmpty) {
          confirmAndOpenUrl(context, href);
        }
      },
      imageBuilder: (Uri uri, String? title, String? alt) {
        if (MediaStore.isLocal(uri.toString())) {
          return _LocalMarkdownImage(uri: uri.toString());
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.network(
            uri.toString(),
            fit: BoxFit.contain,
            errorBuilder:
                (BuildContext context, Object error, StackTrace? stack) =>
                    const Text('图片加载失败',
                        style: TextStyle(fontSize: 12, color: muted)),
          ),
        );
      },
      styleSheet: MarkdownStyleSheet(
        textAlign: alignment,
        p: TextStyle(
          fontSize: fontSize,
          height: 1.55,
          color: color,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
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
        listBullet: TextStyle(
            fontSize: fontSize,
            color: color,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400),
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
        // 工具栏用 Wrap 自动换行，保证所有按钮始终可见（不再横向滚出屏幕）
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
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
            _toolButton(Icons.videocam_outlined, _insertVideo),
            _toolButton(Icons.audiotrack_rounded, _insertAudio),
          ],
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

  /// 视频按钮：可从相册选视频或插入网络视频地址。
  Future<void> _insertVideo() async {
    final String? choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      builder: (BuildContext sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          ListTile(
            leading: const Icon(Icons.video_library_outlined, color: brand),
            title: const Text('从相册选择视频'),
            subtitle: const Text('最长 3 分钟，会复制到 App 内'),
            onTap: () => Navigator.pop(sheetContext, 'album'),
          ),
          ListTile(
            leading: const Icon(Icons.link_rounded, color: brand),
            title: const Text('视频链接'),
            subtitle: const Text('插入 https:// 开头的视频地址'),
            onTap: () => Navigator.pop(sheetContext, 'link'),
          ),
        ]),
      ),
    );
    if (choice == 'link') {
      _wrap('@[video](', ')', 'https://');
      return;
    }
    if (choice != 'album') return;
    final String? uri = await MediaStore.pickVideo();
    if (uri == null) return;
    _insertRaw('\n@[video]($uri)\n');
  }

  /// 音频按钮：可从文件选择器插入本地音频，或填网络音频链接。
  Future<void> _insertAudio() async {
    final String? choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      builder: (BuildContext sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          ListTile(
            leading: const Icon(Icons.audiotrack_rounded, color: brand),
            title: const Text('从本地选择音频'),
            subtitle: const Text('mp3 / m4a / wav 等，会复制到 App 内'),
            onTap: () => Navigator.pop(sheetContext, 'local'),
          ),
          ListTile(
            leading: const Icon(Icons.link_rounded, color: brand),
            title: const Text('音频链接'),
            subtitle: const Text('插入 https:// 开头的音频地址'),
            onTap: () => Navigator.pop(sheetContext, 'link'),
          ),
        ]),
      ),
    );
    if (choice == 'link') {
      _wrap('@[audio](', ')', 'https://');
      return;
    }
    if (choice != 'local') return;
    final String? uri = await MediaStore.pickAudio();
    if (uri == null) return;
    _insertRaw('\n@[audio]($uri)\n');
  }

  void _insertRaw(String insertion) {
    final TextSelection selection = widget.controller.selection;
    final String value = widget.controller.text;
    final int start = selection.start < 0 ? value.length : selection.start;
    final int end = selection.end < 0 ? value.length : selection.end;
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

/// Markdown 内的一段内容：纯文本或媒体占位。
class _MdSegment {
  _MdSegment({this.text, this.kind, this.url});

  final String? text;
  final String? kind;
  final String? url;
}

/// Markdown 内嵌视频/音频播放器（支持本地 huanri-media:// 与网络地址）。
class _MarkdownMedia extends StatefulWidget {
  const _MarkdownMedia({
    required this.uri,
    required this.kind,
    required this.fontSize,
  });

  final String uri;
  final String kind;
  final double fontSize;

  @override
  State<_MarkdownMedia> createState() => _MarkdownMediaState();
}

class _MarkdownMediaState extends State<_MarkdownMedia> {
  /// 常见的直链视频文件扩展名。
  static final RegExp _videoFilePattern =
      RegExp(r'\.(mp4|m3u8|webm|mov|m4v|mkv|flv|ts)(\?|#|$)', caseSensitive: false);

  VideoPlayerController? controller;
  bool loading = true;
  String? error;
  String? pageLink;

  /// 判断是否是「能直接播放的视频文件」（本地文件或带视频扩展名的链接）。
  bool _playableAsFile(String uri) {
    if (MediaStore.isLocal(uri)) return true;
    return _videoFilePattern.hasMatch(uri);
  }

  @override
  void initState() {
    super.initState();
    // 网页链接（B站/抖音等视频页）不是视频流，直接给出提示而不是让播放器报错
    if (widget.kind == 'video' && !_playableAsFile(widget.uri)) {
      loading = false;
      pageLink = widget.uri;
      return;
    }
    _init();
  }

  Future<void> _init() async {
    try {
      final VideoPlayerController player;
      if (MediaStore.isLocal(widget.uri)) {
        final File? file = await MediaStore.fileOf(widget.uri);
        if (file == null) {
          if (mounted) {
            setState(() {
              error = '媒体文件已丢失';
              loading = false;
            });
          }
          return;
        }
        player = VideoPlayerController.file(file);
      } else {
        player = VideoPlayerController.networkUrl(Uri.parse(widget.uri));
      }
      await player.initialize();
      if (!mounted) {
        await player.dispose();
        return;
      }
      player.addListener(_onPlayerUpdate);
      setState(() {
        controller = player;
        loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          error = '媒体无法加载';
          loading = false;
        });
      }
    }
  }

  void _onPlayerUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    controller?.removeListener(_onPlayerUpdate);
    controller?.dispose();
    super.dispose();
  }

  String _fmt(Duration duration) {
    final int minutes = duration.inMinutes;
    final int seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  void _toggle() {
    final VideoPlayerController? player = controller;
    if (player == null) return;
    if (player.value.isPlaying) {
      player.pause();
    } else {
      player.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Container(
        height: 100,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFF5F7FA),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (error != null) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: const Color(0xFFF5F7FA),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(children: <Widget>[
          const Icon(Icons.error_outline_rounded, size: 16, color: muted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(error!,
                style: const TextStyle(fontSize: 12, color: muted)),
          ),
        ]),
      );
    }
    if (pageLink != null) {
      // 页面链接：卡片内不能播放，提示用户打开原网页
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF5F7FA),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE3E8F0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Row(children: <Widget>[
              Icon(Icons.videocam_rounded, size: 16, color: brand),
              SizedBox(width: 6),
              Text('视频网页链接',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ink)),
            ]),
            const SizedBox(height: 6),
            SelectableText(pageLink!,
                maxLines: 2,
                style: const TextStyle(fontSize: 11, color: muted)),
            const SizedBox(height: 6),
            const Text('这是网页而不是视频文件，卡片内无法直接播放；复制链接到对应 App 里打开观看。',
                style: TextStyle(fontSize: 11, height: 1.4, color: muted)),
            const SizedBox(height: 8),
            SizedBox(
              height: 34,
              child: FilledButton.icon(
                onPressed: () => confirmAndOpenUrl(context, pageLink!),
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                label: const Text('打开链接',
                    style: TextStyle(fontSize: 12)),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final VideoPlayerController player = controller!;
    if (widget.kind == 'audio') {
      final double progress = player.value.duration.inMilliseconds == 0
          ? 0
          : player.value.position.inMilliseconds /
              player.value.duration.inMilliseconds;
      return Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF2B2F33),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: <Widget>[
          IconButton(
            onPressed: _toggle,
            icon: Icon(
                player.value.isPlaying
                    ? Icons.pause_circle_filled_rounded
                    : Icons.play_circle_filled_rounded,
                color: Colors.white),
            iconSize: 28,
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('音频',
                    style: TextStyle(fontSize: 11, color: Colors.white)),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: progress.clamp(0, 1),
                  minHeight: 3,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFF6FD6C8)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${_fmt(player.value.position)} / ${_fmt(player.value.duration)}',
            style: const TextStyle(fontSize: 10, color: Colors.white70),
          ),
        ]),
      );
    }
    final double aspect = player.value.aspectRatio == 0
        ? 16 / 9
        : player.value.aspectRatio;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(alignment: Alignment.center, children: <Widget>[
        AspectRatio(aspectRatio: aspect, child: VideoPlayer(player)),
        if (!player.value.isPlaying)
          GestureDetector(
            onTap: _toggle,
            child: Container(
              width: 52,
              height: 52,
              decoration: const BoxDecoration(
                color: Color(0x66000000),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.play_arrow_rounded,
                  color: Colors.white, size: 32),
            ),
          ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: VideoProgressIndicator(
            player,
            allowScrubbing: true,
            colors: const VideoProgressColors(
              playedColor: Color(0xFF6FD6C8),
              bufferedColor: Color(0x55FFFFFF),
              backgroundColor: Color(0x33000000),
            ),
          ),
        ),
      ]),
    );
  }
}
