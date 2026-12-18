import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// 链接来源。
enum LinkProvider { github, gitee }

/// 从仓库里解析出来的一张资料卡：一个 .md 文件一张卡，不拆条文。
class LinkMarkdownCard {
  const LinkMarkdownCard({
    required this.path,
    required this.title,
    required this.content,
    required this.tag,
  });

  final String path;
  final String title;

  /// 去掉 YAML frontmatter 后保留的可读 Markdown 原文。
  final String content;
  final String tag;
}

/// 一次链接解析的结果。
class LinkImportResult {
  const LinkImportResult({
    required this.sourceLabel,
    required this.cards,
    required this.skipped,
    this.truncated = false,
  });

  final String sourceLabel;
  final List<LinkMarkdownCard> cards;

  /// 因为不是 .md / 是说明文件 / 过大 / 下载失败而跳过的文件数。
  final int skipped;

  /// 文件太多，树接口返回不完整。
  final bool truncated;
}

/// 直接展示给用户的友好错误。
class LinkImportException implements Exception {
  const LinkImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 从链接解析出的仓库位置。
class RepoLink {
  const RepoLink({
    required this.provider,
    required this.owner,
    required this.repo,
    required this.ref,
    required this.path,
    required this.singleFile,
  });

  final LinkProvider provider;
  final String owner;
  final String repo;

  /// 分支名或提交 SHA；网页仓库主页为空，解析时用默认分支。
  final String ref;

  /// 子目录前缀，或单个文件路径；空表示仓库根目录。
  final String path;
  final bool singleFile;

  String get label => '$owner/$repo${path.isEmpty ? '' : '/$path'}';
}

/// 把用户粘贴的各种网页 / API / raw 地址统一成 [RepoLink]。
///
/// 支持：
///  - https://github.com/<owner>/<repo>（可选结尾斜杠、?tab=）
///  - https://github.com/<owner>/<repo>/tree/<branch>/<path>
///  - https://github.com/<owner>/<repo>/blob/<branch>/<path>.md
///  - Gitee 同构地址（含 /raw/<branch>/<path>）
///  - raw.githubusercontent.com/<owner>/<repo>/<branch>/<path>
///  - api.github.com/repos/<owner>/<repo>[/contents/<path>?ref=<branch>]
///  - codeload.github.com/<owner>/<repo>/zip/refs/heads/<branch>
RepoLink parseRepoLink(String input) {
  String value = input.trim();
  if (value.isEmpty) {
    throw const LinkImportException('请先粘贴一个仓库或文件链接');
  }
  if (!value.contains('://')) value = 'https://$value';

  final Uri? parsed = Uri.tryParse(value);
  if (parsed == null) {
    throw const LinkImportException('链接格式不正确，请检查地址');
  }
  final Uri uri = parsed;
  final String host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
  final List<String> segments =
      uri.pathSegments.where((String part) => part.isNotEmpty).toList();

  if (segments.length < 2) {
    throw const LinkImportException('链接里缺少仓库信息，请检查地址');
  }

  switch (host) {
    case 'github.com':
      return _webRepo(LinkProvider.github, segments);
    case 'gitee.com':
      return _giteeRepo(segments);
    case 'raw.githubusercontent.com':
      return RepoLink(
        provider: LinkProvider.github,
        owner: segments[0],
        repo: segments[1],
        ref: segments.length > 2 ? segments[2] : '',
        path: segments.skip(3).join('/'),
        singleFile: true,
      );
    case 'api.github.com':
      return _githubApi(segments, uri.queryParameters['ref']);
    case 'codeload.github.com':
      return RepoLink(
        provider: LinkProvider.github,
        owner: segments[0],
        repo: segments[1],
        ref: segments.length > 2 ? segments.last : '',
        path: '',
        singleFile: false,
      );
    default:
      throw LinkImportException(
          '暂时只支持 GitHub / Gitee 链接，当前地址是 $host');
  }
}

RepoLink _webRepo(LinkProvider provider, List<String> segments) {
  final String owner = segments[0];
  final String repo = segments[1];
  if (segments.length == 2) {
    return RepoLink(
        provider: provider,
        owner: owner,
        repo: repo,
        ref: '',
        path: '',
        singleFile: false);
  }
  final String kind = segments[2].toLowerCase();
  if (kind == 'tree' && segments.length >= 4) {
    return RepoLink(
      provider: provider,
      owner: owner,
      repo: repo,
      ref: segments[3],
      path: segments.skip(4).join('/'),
      singleFile: false,
    );
  }
  if (kind == 'blob' && segments.length >= 5) {
    return RepoLink(
      provider: provider,
      owner: owner,
      repo: repo,
      ref: segments[3],
      path: segments.skip(4).join('/'),
      singleFile: true,
    );
  }
  throw const LinkImportException(
      '请粘贴仓库主页、/tree/ 目录 或 /blob/ 具体 Markdown 文件的地址');
}

RepoLink _giteeRepo(List<String> segments) {
  if (segments.length >= 5 && segments[2].toLowerCase() == 'raw') {
    return RepoLink(
      provider: LinkProvider.gitee,
      owner: segments[0],
      repo: segments[1],
      ref: segments[3],
      path: segments.skip(4).join('/'),
      singleFile: true,
    );
  }
  return _webRepo(LinkProvider.gitee, segments);
}

RepoLink _githubApi(List<String> segments, String? queryRef) {
  if (segments.length < 3 || segments[0] != 'repos') {
    throw const LinkImportException('无法识别这个 api.github.com 地址');
  }
  final String owner = segments[1];
  final String repo = segments[2];
  if (segments.length == 3) {
    return RepoLink(
        provider: LinkProvider.github,
        owner: owner,
        repo: repo,
        ref: queryRef ?? '',
        path: '',
        singleFile: false);
  }
  if (segments[3] == 'contents') {
    return RepoLink(
      provider: LinkProvider.github,
      owner: owner,
      repo: repo,
      ref: queryRef ?? '',
      path: segments.skip(4).join('/'),
      singleFile: true,
    );
  }
  if (segments[3] == 'git' && segments.length >= 5 && segments[4] == 'trees') {
    return RepoLink(
      provider: LinkProvider.github,
      owner: owner,
      repo: repo,
      ref: segments.length > 5 ? segments[5] : (queryRef ?? ''),
      path: '',
      singleFile: false,
    );
  }
  throw const LinkImportException(
      '暂不支持这个 API 路径，请粘贴仓库主页或具体 Markdown 文件的网页地址');
}

/// 一次链接导入的解析器；每次 [parse] 单独创建 http 客户端并在结束时关闭。
class LinkImportService {
  static const Duration _timeout = Duration(seconds: 20);

  /// 单个文件最大 200KB，最多导入 60 个文件，避免一次导入卡住界面或吃满内存。
  static const int _maxFileBytes = 200 * 1024;
  static const int _maxFiles = 60;
  static const int _concurrency = 4;

  static const Set<String> _skipNames = <String>{
    'readme',
    'readme.md',
    'readme.markdown',
    'license',
    'license.md',
    'licence',
    'licence.md',
    'changelog',
    'changelog.md',
    'contributing',
    'contributing.md',
    'code_of_conduct',
    'code_of_conduct.md',
    'security',
    'security.md',
    'pull_request_template',
    'pull_request_template.md',
    'issue_template',
    'issue_template.md',
  };

  static const Set<String> _skipDirs = <String>{
    'node_modules',
    'vendor',
    'dist',
    'build',
    '.git',
    '.github',
    '.gitee',
  };

  Future<LinkImportResult> parse(String input) async {
    final RepoLink link = parseRepoLink(input);
    final http.Client client = http.Client();
    try {
      if (link.singleFile) {
        final String ref = link.ref.isEmpty ? await _defaultRef(client, link) : link.ref;
        if (link.path.isEmpty) {
          throw const LinkImportException('链接里没有文件名');
        }
        if (!_isMarkdown(link.path)) {
          throw const LinkImportException('只支持 Markdown 文件（.md / .markdown）');
        }
        final String content = await _fetchText(client, link, ref, link.path);
        final LinkMarkdownCard? card = _buildCard(link, link.path, '', content);
        if (card == null) {
          return LinkImportResult(
              sourceLabel: link.label,
              cards: const <LinkMarkdownCard>[],
              skipped: 1);
        }
        return LinkImportResult(
          sourceLabel: link.label,
          cards: <LinkMarkdownCard>[card],
          skipped: 0,
        );
      }

      final String ref = link.ref.isEmpty ? await _defaultRef(client, link) : link.ref;
      final _TreeInfo tree = await _listTree(client, link, ref);
      final List<String> files = tree.paths
          .where((String path) => _under(path, link.path))
          .where(_isImportableMarkdown)
          .toList(growable: false)
        ..sort();

      final List<String> selected =
          files.take(_maxFiles).toList(growable: false);
      final List<LinkMarkdownCard> cards = <LinkMarkdownCard>[];
      for (int start = 0; start < selected.length; start += _concurrency) {
        final List<String> batch = selected.skip(start).take(_concurrency).toList();
        final List<LinkMarkdownCard?> fetched = await Future.wait(
          batch.map<Future<LinkMarkdownCard?>>((String path) async {
            try {
              final String text = await _fetchText(client, link, ref, path);
              return _buildCard(link, path, link.path, text);
            } on LinkImportException {
              return null; // 单个文件失败不影响整批
            }
          }),
        );
        for (final LinkMarkdownCard? card in fetched) {
          if (card != null) cards.add(card);
        }
      }

      final int inScope =
          tree.paths.where((String path) => _under(path, link.path)).length;
      final int skipped = inScope - cards.length;
      return LinkImportResult(
        sourceLabel: link.label,
        cards: cards,
        skipped: skipped < 0 ? 0 : skipped,
        truncated: tree.truncated || files.length > _maxFiles,
      );
    } finally {
      client.close();
    }
  }

  Future<String> _defaultRef(http.Client client, RepoLink link) async {
    final Object? data = await _getJson(client, _repoUri(link));
    if (data is Map) {
      final Object? branch = data['default_branch'];
      if (branch is String && branch.isNotEmpty) return branch;
    }
    throw const LinkImportException(
        '没能确定仓库默认分支，请在链接里带上分支名（例如 /tree/main）');
  }

  Future<_TreeInfo> _listTree(
      http.Client client, RepoLink link, String ref) async {
    final Uri uri = _apiUri(link, <String>['git', 'trees', ref],
        <String, String>{'recursive': '1'});
    final Object? data = await _getJson(client, uri);
    final List<String> paths = <String>[];
    bool truncated = false;
    if (data is Map) {
      truncated = data['truncated'] == true;
      final Object? tree = data['tree'];
      if (tree is List<Object?>) {
        for (final Object? item in tree) {
          if (item is! Map) continue;
          if (item['type'] != 'blob') continue;
          final Object? path = item['path'];
          if (path is! String || path.isEmpty) continue;
          final Object? size = item['size'];
          if (size is num && size > _maxFileBytes) continue;
          paths.add(path);
        }
      }
    } else {
      throw const LinkImportException('仓库树信息解析失败，请检查链接');
    }
    if (paths.isEmpty) {
      throw const LinkImportException('这个仓库/目录里没有可导入的 Markdown 文件');
    }
    return _TreeInfo(paths, truncated);
  }

  Future<Object?> _getJson(http.Client client, Uri uri) async {
    final http.Response response = await _send(client, uri,
        <String, String>{
          'Accept': 'application/json',
          'User-Agent': 'huanr-link-import/1.0',
        },
        '读取仓库信息');
    try {
      return jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    } catch (_) {
      throw const LinkImportException('服务器返回的数据无法解析');
    }
  }

  Future<String> _fetchText(
      http.Client client, RepoLink link, String ref, String path) async {
    final String host = switch (link.provider) {
      LinkProvider.github => 'raw.githubusercontent.com',
      LinkProvider.gitee => 'gitee.com',
    };
    final String pathPrefix = switch (link.provider) {
      LinkProvider.github => '/${link.owner}/${link.repo}/$ref/',
      LinkProvider.gitee => '/${link.owner}/${link.repo}/raw/$ref/',
    };
    final http.Response response = await _send(
        client, Uri.https(host, '$pathPrefix$path'), <String, String>{
      'User-Agent': 'huanr-link-import/1.0',
    }, '下载文件');
    if (response.bodyBytes.length > _maxFileBytes) {
      throw LinkImportException('文件超过 200KB，已跳过：$path');
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  Future<http.Response> _send(http.Client client, Uri uri,
      Map<String, String> headers, String action) async {
    late http.Response response;
    try {
      response = await client.get(uri, headers: headers).timeout(_timeout);
    } on TimeoutException {
      throw LinkImportException('$action超时，请检查网络后重试');
    } catch (e) {
      throw LinkImportException('$action失败：$e');
    }
    if (response.statusCode == 404) {
      throw const LinkImportException('仓库或文件不存在，请检查链接是否正确');
    }
    if (response.statusCode == 403 || response.statusCode == 429) {
      throw const LinkImportException('访问过于频繁（代码托管平台限流），请稍后再试');
    }
    if (response.statusCode != 200) {
      throw LinkImportException('$action失败（HTTP ${response.statusCode}）');
    }
    return response;
  }

  Uri _repoUri(RepoLink link) => switch (link.provider) {
        LinkProvider.github =>
          Uri.https('api.github.com', '/repos/${link.owner}/${link.repo}'),
        LinkProvider.gitee =>
          Uri.https('gitee.com', '/api/v5/repos/${link.owner}/${link.repo}'),
      };

  Uri _apiUri(RepoLink link, List<String> tail, [Map<String, String>? query]) {
    final String base = switch (link.provider) {
      LinkProvider.github => '/repos/${link.owner}/${link.repo}/',
      LinkProvider.gitee => '/api/v5/repos/${link.owner}/${link.repo}/',
    };
    final String host = switch (link.provider) {
      LinkProvider.github => 'api.github.com',
      LinkProvider.gitee => 'gitee.com',
    };
    return Uri.https(host, '$base${tail.join('/')}', query);
  }

  static bool _under(String path, String basePath) {
    if (basePath.isEmpty) return true;
    return path == basePath || path.startsWith('$basePath/');
  }

  static bool _isMarkdown(String path) {
    final String lower = path.toLowerCase();
    return lower.endsWith('.md') || lower.endsWith('.markdown');
  }

  static bool _isImportableMarkdown(String path) {
    if (!_isMarkdown(path)) return false;
    final List<String> parts = path.toLowerCase().split('/');
    final String name = parts.last;
    for (final String part in parts.take(parts.length - 1)) {
      if (part.startsWith('.') || _skipDirs.contains(part)) return false;
    }
    if (name.startsWith('.')) return false;
    final String stem = name
        .replaceFirst(RegExp(r'\.(md|markdown)$', caseSensitive: false), '');
    return !_skipNames.contains(name) && !_skipNames.contains(stem);
  }

  LinkMarkdownCard? _buildCard(
      RepoLink link, String path, String basePath, String raw) {
    final String content = _stripFrontMatter(raw);
    if (content.isEmpty) return null;
    String relativeDir = '';
    final int slash = path.lastIndexOf('/');
    if (slash > 0) relativeDir = path.substring(0, slash);
    if (basePath.isNotEmpty && relativeDir.startsWith(basePath)) {
      relativeDir = relativeDir.substring(basePath.length);
    }
    relativeDir = relativeDir.replaceFirst(RegExp(r'^/'), '');
    final String suffix = relativeDir.isEmpty ? '' : '/$relativeDir';
    return LinkMarkdownCard(
      path: path,
      title: _titleOf(content, path),
      content: content,
      tag: '链接·${link.repo}$suffix',
    );
  }

  static String _stripFrontMatter(String raw) {
    final String text = raw.replaceAll('\r\n', '\n');
    final List<String> lines = text.split('\n');
    if (lines.isEmpty || lines.first.trim() != '---') return text.trim();
    for (int index = 1; index < lines.length; index++) {
      final String line = lines[index].trim();
      if (line == '---' || line == '...') {
        return lines.skip(index + 1).join('\n').trim();
      }
    }
    return text.trim();
  }

  static String _titleOf(String content, String path) {
    for (final String line in content.split('\n')) {
      final String trimmed = line.trim();
      if (trimmed.startsWith('# ')) {
        final String title = trimmed.substring(2).trim();
        if (title.isNotEmpty) return title;
      }
    }
    final String name = path.split('/').last;
    final String stem = name
        .replaceFirst(RegExp(r'\.(md|markdown)$', caseSensitive: false), '');
    return stem.isEmpty ? name : stem;
  }
}

class _TreeInfo {
  const _TreeInfo(this.paths, this.truncated);

  final List<String> paths;
  final bool truncated;
}
