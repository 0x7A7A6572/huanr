import 'dart:convert';

import 'package:http/http.dart' as http;

/// 联网搜索（无需 API key）：抓取 Bing 国内版结果页并解析。
class WebSearchResult {
  const WebSearchResult({
    required this.title,
    required this.url,
    required this.snippet,
  });

  final String title;
  final String url;
  final String snippet;

  Map<String, Object?> toJson() => <String, Object?>{
        'title': title,
        'url': url,
        'snippet': snippet,
      };
}

class WebSearchService {
  WebSearchService._();

  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Safari/537.36';

  static Future<List<WebSearchResult>> search(
    String query, {
    int limit = 5,
  }) async {
    final Uri uri = Uri.https('cn.bing.com', '/search', <String, String>{
      'q': query,
      'setlang': 'zh-cn',
    });
    final http.Response response = await http.get(
      uri,
      headers: <String, String>{
        'User-Agent': _userAgent,
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
      },
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('搜索失败：HTTP ${response.statusCode}');
    }
    return _parse(response.body, limit);
  }

  static List<WebSearchResult> _parse(String html, int limit) {
    final List<WebSearchResult> results = <WebSearchResult>[];
    final RegExp itemPattern =
        RegExp(r'<li class="b_algo".*?</li>', dotAll: true);
    for (final Match match in itemPattern.allMatches(html)) {
      final String item = match.group(0)!;
      final RegExpMatch? titleMatch = RegExp(
        r'<h2><a[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
        dotAll: true,
      ).firstMatch(item);
      if (titleMatch == null) continue;
      final String url = _decodeEntities(titleMatch.group(1)!);
      final String title = _stripTags(_decodeEntities(titleMatch.group(2)!));
      final RegExpMatch? snippetMatch =
          RegExp(r'<p[^>]*>(.*?)</p>', dotAll: true).firstMatch(item);
      final String snippet = snippetMatch == null
          ? ''
          : _stripTags(_decodeEntities(snippetMatch.group(1)!));
      if (title.isEmpty || url.isEmpty) continue;
      results.add(WebSearchResult(title: title, url: url, snippet: snippet));
      if (results.length >= limit) break;
    }
    return results;
  }

  static String _stripTags(String input) => input
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// 通用网页抓取（非 DeepSeek 时用）：下载 HTML 去标签后截断返回。
  static Future<String?> fetchPageText(String url) async {
    final http.Response response = await http.get(
      Uri.parse(url),
      headers: <String, String>{
        'User-Agent': _userAgent,
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
      },
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return null;
    final String html = utf8.decode(response.bodyBytes, allowMalformed: true);
    String text = html
        .replaceAll(RegExp(r'<script[\s\S]*?</script>'), ' ')
        .replaceAll(RegExp(r'<style[\s\S]*?</style>'), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ');
    text = _decodeEntities(text).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    const int maxChars = 6000;
    return text.length > maxChars
        ? '${text.substring(0, maxChars)}\n…（已截断）'
        : text;
  }

  static String _decodeEntities(String input) {    String text = input
        .replaceAll('&ensp;', ' ')
        .replaceAll('&emsp;', ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#0183;', '·');
    text = text.replaceAllMapped(
      RegExp(r'&#(\d+);'),
      (Match match) =>
          String.fromCharCode(int.tryParse(match.group(1)!) ?? 32),
    );
    return text;
  }
}
