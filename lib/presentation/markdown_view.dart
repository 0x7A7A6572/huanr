import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../app_theme.dart';
import '../domain/models.dart';
import '../services/media_store.dart';
import '../services/url_opener.dart';

/// 统一的卡片内容渲染：支持 Markdown（标题/加粗/列表/代码/表格/链接/图片）、
/// 内嵌媒体，以及用 `::: answer ... :::` 围栏写出的答案区（默认模糊遮住，点击切换显隐）。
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
    this.dark = false,
    this.enableAnswerBlocks = true,
    super.key,
  });

  final String data;
  final double fontSize;
  final Color color;
  final int? maxLines;
  final WrapAlignment alignment;

  /// 整段加粗（回忆卡题目用，和答案区分开）。
  final bool bold;

  /// 深色沉浸场景（刷题/视频流）下答案区的配色。
  final bool dark;

  /// 是否解析 `::: answer` 围栏块（助手聊天等普通 Markdown 可关闭）。
  final bool enableAnswerBlocks;

  /// 媒体占位语法：`@[video](url)` / `@[audio](url)`。
  static final RegExp _mediaPattern =
      RegExp(r'@\[(video|audio)\]\(([^)\s]+)\)');

  /// 答案区开围栏。
  static final RegExp _answerOpenPattern =
      RegExp(r'^\s*:::\s*answer\b', caseSensitive: false);

  @override
  Widget build(BuildContext context) {
    final List<_MdPiece> pieces = _parsePieces(data);
    if (pieces.length == 1 && pieces.first.text != null) {
      return _buildMarkdown(context, pieces.first.text!);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final _MdPiece piece in pieces)
          if (piece.text != null)
            _buildMarkdown(context, piece.text!)
          else if (piece.kind != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: _MarkdownMedia(
                uri: piece.url!,
                kind: piece.kind!,
                fontSize: fontSize,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: _AnswerBlockView(
                content: piece.answer ?? '',
                fontSize: fontSize,
                color: color,
                alignment: alignment,
                dark: dark,
              ),
            ),
      ],
    );
  }

  /// 先按 `::: answer ... :::` 拆答案区，再在普通文本里拆媒体占位。
  List<_MdPiece> _parsePieces(String source) {
    if (!enableAnswerBlocks) return _splitMedia(source);
    final List<_MdPiece> pieces = <_MdPiece>[];
    final List<String> lines = source.replaceAll('\r\n', '\n').split('\n');
    final StringBuffer outside = StringBuffer();
    final List<String> answerLines = <String>[];
    bool inAnswer = false;

    void flushOutside() {
      final String text = outside.toString();
      outside.clear();
      if (text.trim().isNotEmpty) pieces.addAll(_splitMedia(text));
    }

    void flushAnswer() {
      pieces.add(_MdPiece.answer(answerLines.join('\n').trim()));
      answerLines.clear();
    }

    for (final String line in lines) {
      final String trimmed = line.trim();
      if (!inAnswer && _answerOpenPattern.hasMatch(trimmed)) {
        flushOutside();
        inAnswer = true;
        answerLines.clear();
        continue;
      }
      if (inAnswer && trimmed == ':::') {
        flushAnswer();
        inAnswer = false;
        continue;
      }
      if (inAnswer) {
        answerLines.add(line);
      } else {
        outside.writeln(line);
      }
    }
    if (inAnswer) flushAnswer();
    flushOutside();
    return pieces;
  }

  List<_MdPiece> _splitMedia(String source) {
    final List<_MdPiece> pieces = <_MdPiece>[];
    int last = 0;
    for (final Match match in _mediaPattern.allMatches(source)) {
      if (match.start > last) {
        pieces.add(_MdPiece.text(source.substring(last, match.start)));
      }
      pieces.add(_MdPiece.media(match.group(1), match.group(2)));
      last = match.end;
    }
    if (last < source.length) {
      pieces.add(_MdPiece.text(source.substring(last)));
    }
    return pieces
        .where((_MdPiece piece) =>
            (piece.text?.trim().isNotEmpty ?? false) || piece.kind != null)
        .toList();
  }

  /// Markdown 里没有原生待办清单语法，把 `- [ ]` / `- [x]` 换成显眼方框。
  static String _prepareTaskList(String source) {
    return source.replaceAllMapped(
      RegExp(r'^(\s*)[-*+]\s+\[([ xX])\]\s+(.*)$', multiLine: true),
      (Match match) {
        final bool checked = match.group(2)!.toLowerCase() == 'x';
        return '${match.group(1)}- ${checked ? '☑' : '☐'} ${match.group(3)}';
      },
    );
  }

  Widget _buildMarkdown(BuildContext context, String source) {
    final Widget body = MarkdownBody(
      data: _prepareTaskList(source),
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
        blockquote: TextStyle(fontSize: fontSize, color: dark ? color : muted),
        blockquoteDecoration: BoxDecoration(
          color: dark ? Colors.white.withValues(alpha: 0.08) : orcaSecondary,
          borderRadius: const BorderRadius.all(Radius.circular(8)),
        ),
        code: TextStyle(
            fontSize: fontSize - 1,
            color: dark ? color : ink,
            backgroundColor:
                dark ? Colors.white.withValues(alpha: 0.08) : orcaSecondary,
            fontFamily: 'monospace'),
        codeblockDecoration: BoxDecoration(
          color: dark ? Colors.white.withValues(alpha: 0.08) : orcaSecondary,
          borderRadius: BorderRadius.circular(10),
        ),
        codeblockPadding: const EdgeInsets.all(10),
        a: TextStyle(
            color: dark ? color : brand,
            decoration: TextDecoration.underline),
        strong: TextStyle(fontWeight: FontWeight.w700, color: color),
        em: TextStyle(fontStyle: FontStyle.italic, color: color),
        tableHead: TextStyle(
            fontWeight: FontWeight.w700, fontSize: fontSize - 1, color: color),
        tableBody: TextStyle(fontSize: fontSize - 1, color: color),
        tableBorder: TableBorder.all(
            color:
                dark ? Colors.white.withValues(alpha: 0.18) : orcaBorder),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(
            top: BorderSide(
                color:
                    dark ? Colors.white.withValues(alpha: 0.18) : orcaBorder),
          ),
        ),
      ),
    );

    if (maxLines == null) return body;
    // 列表中做摘要：限制高度，避免长 Markdown 撑爆卡片；超出部分直接裁掉，
    // 底部加一层渐隐遮罩，看起来就是「还有更多」的省略效果。
    final double maxHeight = fontSize * 1.55 * maxLines!;
    return SizedBox(
      height: maxHeight,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          maxHeight: double.infinity,
          child: _ClipLinesPass(child: body),
        ),
      ),
    );
  }
}

/// 列表摘要裁剪用：限制了 maxLines 时，答案区不再用 Stack + 模糊（会撑出 / 截断异常），
/// 直接按普通正文显示内容，整体高度由外层 ClipRect 裁掉。
class _ClipLinesScope extends InheritedWidget {
  const _ClipLinesScope({required super.child});

  static bool isClipped(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ClipLinesScope>() != null;

  @override
  bool updateShouldNotify(covariant _ClipLinesScope oldWidget) => false;
}

class _ClipLinesPass extends StatelessWidget {
  const _ClipLinesPass({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      _ClipLinesScope(child: child);
}

/// 答案块：默认模糊遮住，点击切换显示 / 隐藏，一张卡可放多个，不显示任何提示文字。
class _AnswerBlockView extends StatefulWidget {
  const _AnswerBlockView({
    required this.content,
    required this.fontSize,
    required this.color,
    required this.alignment,
    required this.dark,
  });

  final String content;
  final double fontSize;
  final Color color;
  final WrapAlignment alignment;
  final bool dark;

  @override
  State<_AnswerBlockView> createState() => _AnswerBlockViewState();
}

class _AnswerBlockViewState extends State<_AnswerBlockView> {
  bool revealed = false;

  void _toggle() => setState(() => revealed = !revealed);

  @override
  Widget build(BuildContext context) {
    if (widget.content.trim().isEmpty) return const SizedBox.shrink();
    // 答案内容按普通正文显示：容器无边框/圆角/背景/内边距，只保留模糊遮罩与点击切换。
    // 列表摘要（maxLines 裁剪）场景下不画模糊遮罩，直接显示内容，由外层统一裁剪。
    final Widget content = MarkdownView(
      widget.content,
      fontSize: widget.fontSize,
      color: widget.color,
      alignment: widget.alignment,
      dark: widget.dark,
      enableAnswerBlocks: false,
    );
    if (_ClipLinesScope.isClipped(context)) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggle,
      child: revealed
          ? content
          : Stack(
              alignment: Alignment.center,
              children: <Widget>[
                ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                  child: IgnorePointer(child: content),
                ),
                Positioned.fill(
                  child: Container(
                    color: widget.dark
                        ? Colors.black.withValues(alpha: 0.28)
                        : Colors.white.withValues(alpha: 0.32),
                  ),
                ),
              ],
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

/// 纯文本版的 Markdown 输出（用于悬停卡片预览、系统分享等无法渲染的场合）。
String stripMarkdown(String source) {
  // 纯文本预览不展示答案区内容，避免剧透。
  String result = stripAnswerBlocks(source);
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
  // 待办清单方框
  result = result.replaceAllMapped(
      RegExp(r'^\s*[-*+]\s+\[([ xX])\]\s+', multiLine: true),
      (Match match) => '${match.group(1)!.toLowerCase() == 'x' ? '☑' : '☐'} ');
  return result.trim();
}

/// Markdown 内的一段内容：纯文本、媒体占位或答案区。
class _MdPiece {
  const _MdPiece.text(this.text)
      : kind = null,
        url = null,
        answer = null;
  const _MdPiece.media(this.kind, this.url)
      : text = null,
        answer = null;
  const _MdPiece.answer(this.answer)
      : text = null,
        kind = null,
        url = null;

  final String? text;
  final String? kind;
  final String? url;
  final String? answer;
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

/// 开屏知识区域的标题匹配结果：范围指向未经改写的原文索引，和
/// android/app/src/main/assets/content_layout.js 的 matchTitle 保持一致。
class SplashTitleMatch {
  const SplashTitleMatch({
    required this.start,
    required this.end,
    required this.text,
  });

  final int start;
  final int end;
  final String text;
}

/// 与 content_layout.js 的 matchTitle 同规则的 Dart 实现：详情页复用开屏知识区
/// 的标题抽取逻辑，跳过代码块、答案围栏、媒体与列表，不会改写原文。
SplashTitleMatch? matchSplashTitle(String source) {
  final List<SplashTitleMatch> lines = <SplashTitleMatch>[];
  String code = '';
  bool answer = false;
  for (final Match m in RegExp(r'[^\n]*(?:\n|$)').allMatches(source)) {
    final String raw = m.group(0)!;
    if (raw.isEmpty) continue;
    final String text = raw.replaceFirst(RegExp(r'\r?\n$'), '');
    final String t = text.trim();
    final RegExpMatch? fence = RegExp(r'^\s*(`{3,}|~{3,})').firstMatch(text);
    if (fence != null) {
      final String mark = fence.group(1)![0];
      if (code.isEmpty) {
        code = mark;
      } else if (code == mark) {
        code = '';
      }
      continue;
    }
    if (code.isNotEmpty) continue;
    if (RegExp(r'^\s*:::\s*answer\b', caseSensitive: false)
        .hasMatch(text)) {
      answer = true;
      continue;
    }
    if (answer) {
      if (t == ':::') answer = false;
      continue;
    }
    if (t.isNotEmpty) {
      lines.add(SplashTitleMatch(
          start: m.start, end: m.start + text.length, text: text));
    }
  }
  for (int i = 0; i < lines.length; i++) {
    final RegExpMatch? h =
        RegExp(r'^ {0,3}#{1,6}[ \t]+(.+?)\s*#*\s*$').firstMatch(lines[i].text);
    if (h != null && h.group(1)!.trim().isNotEmpty) return lines[i];
    if (i + 1 < lines.length &&
        RegExp(r'^\r?\n$')
            .hasMatch(source.substring(lines[i].end, lines[i + 1].start)) &&
        RegExp(r'^ {0,3}(?:=+|-+)\s*$').hasMatch(lines[i + 1].text) &&
        !RegExp(r'^[>#|`~*+\-]').hasMatch(lines[i].text.trim())) {
      return SplashTitleMatch(
          start: lines[i].start,
          end: lines[i + 1].end,
          text: lines[i].text);
    }
  }
  if (lines.isEmpty) return null;
  final SplashTitleMatch first = lines.first;
  final String t = first.text.trim();
  if (source.substring(0, first.start).trim().isNotEmpty ||
      t.runes.length > 48 ||
      RegExp(r'^[>#|`~*+\-\[!:@]').hasMatch(t) ||
      RegExp(r'^\d+[.)、]').hasMatch(t) ||
      RegExp(r'[。！？!?；;]$').hasMatch(t) ||
      lines.length < 2) {
    return null;
  }
  if (RegExp(r"^[A-Za-z][A-Za-z '\u2019.\-]{0,39}$").hasMatch(t)) return first;
  if (t.runes.length <= 28 &&
      !RegExp(r'[，,。！？!?；;：:]$').hasMatch(t)) {
    return first;
  }
  return null;
}

/// 开屏知识区域按分类取色，和 content_layout.js 的 theme() 及
/// reminder_card.html 的 CSS 变量一致（词汇蓝 / 法律红 / 通用绿）。
class SplashTheme {
  const SplashTheme({required this.brand, required this.tint});

  final Color brand;
  final Color tint;

  static const SplashTheme general =
      SplashTheme(brand: Color(0xFF276C65), tint: Color(0xFFE0EFE9));
  static const SplashTheme vocabulary =
      SplashTheme(brand: Color(0xFF275C87), tint: Color(0xFFE0EDF7));
  static const SplashTheme law =
      SplashTheme(brand: Color(0xFF7A3B36), tint: Color(0xFFF4E6DF));

  static SplashTheme forTag(String tag) {
    if (RegExp(r'法律|法规|法典').hasMatch(tag)) return law;
    if (RegExp(r'英语|词汇|四级|六级|考研').hasMatch(tag)) return vocabulary;
    return general;
  }
}

/// 正文卡片内容：和开屏知识区域一样，先把标题抽出来套用标题样式，
/// 剩余部分仍走统一的 Markdown 渲染（答案区、媒体、滚动都不受影响）。
class SplashKnowledgeView extends StatelessWidget {
  const SplashKnowledgeView({
    required this.data,
    this.tag = '',
    this.fontSize = 15,
    this.color = ink,
    super.key,
  });

  final String data;
  final String tag;
  final double fontSize;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final SplashTitleMatch? match = matchSplashTitle(data);
    if (match == null) {
      return MarkdownView(data, fontSize: fontSize, color: color);
    }
    final String title = match.text
        .replaceFirst(RegExp(r'^ {0,3}#{1,6}[ \t]+'), '')
        .replaceFirst(RegExp(r'[ \t]*#*[ \t]*$'), '')
        .trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _SplashTitle(
          title: title,
          theme: SplashTheme.forTag(tag),
          fontSize: fontSize,
        ),
        MarkdownView(
          data.substring(match.end),
          fontSize: fontSize,
          color: color,
        ),
      ],
    );
  }
}

class _SplashTitle extends StatelessWidget {
  const _SplashTitle({
    required this.title,
    required this.theme,
    required this.fontSize,
  });

  final String title;
  final SplashTheme theme;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(vertical: fontSize * 0.72),
      margin: EdgeInsets.only(bottom: fontSize * 0.8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.brand, width: 2)),
      ),
      child: Text(
        title,
        key: const ValueKey('detail-splash-title'),
        style: TextStyle(
          fontSize: fontSize + 12,
          height: 1.28,
          fontWeight: FontWeight.w700,
          color: theme.brand,
        ),
      ),
    );
  }
}
