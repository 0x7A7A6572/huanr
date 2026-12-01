import 'dart:convert';

import 'package:http/http.dart' as http;

import 'llm_service.dart';

/// DeepSeek 官方 Search / Fetch 工具 API（api.deepseek.com/v1/tools/*）。
///
/// 与「联网工具（服务端工具）」不同，这两个是普通 JSON 接口，
/// 可以和自定义 function calling 工具共存，因此适合接进助手工具链。
class DeepSeekSearchResult {
  const DeepSeekSearchResult({
    required this.title,
    required this.url,
    required this.snippet,
    this.summary = '',
    this.content = '',
    this.siteName = '',
    this.date = '',
    this.authority = -1,
  });

  final String title;
  final String url;
  final String snippet;
  final String summary;
  final String content;
  final String siteName;
  final String date;
  final int authority;

  Map<String, Object?> toJson() => <String, Object?>{
        'title': title,
        'url': url,
        if (snippet.isNotEmpty) 'snippet': snippet,
        if (summary.isNotEmpty) 'summary': summary,
        if (content.isNotEmpty) 'content': content,
        if (siteName.isNotEmpty) 'site': siteName,
        if (date.isNotEmpty) 'date': date,
        if (authority >= 0) 'authority': authority,
      };
}

class DeepSeekTools {
  DeepSeekTools._();

  /// 是否是 DeepSeek 的 API（支持 /v1/tools/search 与 /v1/tools/fetch）。
  static bool isDeepSeek(LlmConfig config) =>
      config.baseUrl.toLowerCase().contains('deepseek.com');

  /// 把 `https://api.deepseek.com/v1` 规范成 `https://api.deepseek.com`。
  static String _root(String baseUrl) {
    String root = baseUrl.trim();
    while (root.endsWith('/')) {
      root = root.substring(0, root.length - 1);
    }
    if (root.endsWith('/v1')) {
      root = root.substring(0, root.length - 3);
    }
    return root;
  }

  static Map<String, String> _headers(LlmConfig config) => <String, String>{
        'Content-Type': 'application/json',
        if (config.apiKey.trim().isNotEmpty)
          'Authorization': 'Bearer ${config.apiKey.trim()}',
      };

  static Future<List<DeepSeekSearchResult>> search(
    LlmConfig config,
    String query, {
    int count = 5,
    bool needContent = true,
  }) async {
    final Uri uri = Uri.parse('${_root(config.baseUrl)}/v1/tools/search');
    final http.Response response = await http
        .post(
          uri,
          headers: _headers(config),
          body: jsonEncode(<String, Object?>{
            'query': query,
            'count': count.clamp(1, 50),
            'need_content': needContent,
          }),
        )
        .timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) {
      throw Exception('DeepSeek 搜索失败：HTTP ${response.statusCode}');
    }
    final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, Object?>) {
      throw Exception('DeepSeek 搜索返回格式异常');
    }
    final Object? rawResults = decoded['results'];
    if (rawResults is! List<Object?>) return <DeepSeekSearchResult>[];
    final List<DeepSeekSearchResult> results = <DeepSeekSearchResult>[];
    for (final Object? item in rawResults) {
      if (item is! Map<String, Object?>) continue;
      final String title = (item['title'] as String? ?? '').trim();
      final String url = (item['url'] as String? ?? '').trim();
      if (title.isEmpty || url.isEmpty) continue;
      results.add(DeepSeekSearchResult(
        title: title,
        url: url,
        snippet: (item['snippet'] as String? ?? '').trim(),
        summary: (item['summary'] as String? ?? '').trim(),
        content: (item['content'] as String? ?? '').trim(),
        siteName: (item['site_name'] as String? ?? '').trim(),
        date: (item['date'] as String? ?? '').trim(),
        authority: (item['authority'] as num?)?.toInt() ?? -1,
      ));
    }
    // 结果较多时，正文只保留前两条，避免上下文爆炸
    return results
        .asMap()
        .entries
        .map((MapEntry<int, DeepSeekSearchResult> entry) {
      final DeepSeekSearchResult item = entry.value;
      if (entry.key < 2) return item;
      if (item.content.isEmpty) return item;
      return DeepSeekSearchResult(
        title: item.title,
        url: item.url,
        snippet: item.snippet,
        summary: item.summary,
        siteName: item.siteName,
        date: item.date,
        authority: item.authority,
      );
    })
        .toList(growable: false);
  }

  /// 抓取单个网页，返回 Markdown 正文（失败返回 null）。
  static Future<String?> fetchPage(LlmConfig config, String url) async {
    final Uri uri = Uri.parse('${_root(config.baseUrl)}/v1/tools/fetch');
    final http.Response response = await http
        .post(
          uri,
          headers: _headers(config),
          body: jsonEncode(<String, Object?>{'url': url}),
        )
        .timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) return null;
    final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, Object?>) return null;
    final String title = (decoded['title'] as String? ?? '').trim();
    final String content = (decoded['content'] as String? ?? '').trim();
    if (content.isEmpty) return null;
    final String head = title.isEmpty ? '' : '# $title\n\n';
    const int maxChars = 6000;
    final String body = content.length > maxChars
        ? '${content.substring(0, maxChars)}\n…（已截断）'
        : content;
    return '$head$body';
  }
}
