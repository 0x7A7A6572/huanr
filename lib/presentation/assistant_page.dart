import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../data/huanri_store.dart';
import '../domain/models.dart';
import '../services/llm_service.dart';
import '../services/deepseek_tools.dart';
import '../services/web_search.dart';
import 'llm_config_dialog.dart';
import 'markdown_view.dart';
import 'orca_input.dart';

/// 助手页：可配置 OpenAI 兼容 LLM 的聊天助手，
/// 通过工具调用访问本地资料库（统计 / 搜索 / 新增）。
class AssistantPage extends StatefulWidget {
  const AssistantPage({required this.store, super.key});

  final HuanriStore store;

  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

class _ChatEntry {
  _ChatEntry.assistant(this.content) : isUser = false;
  _ChatEntry.user(this.content) : isUser = true;
  final bool isUser;
  final String content;
}

class _AssistantPageState extends State<AssistantPage> {
  final TextEditingController inputController = TextEditingController();
  final ScrollController scrollController = ScrollController();
  final List<_ChatEntry> messages = <_ChatEntry>[];

  bool busy = false;
  String streamingText = '';
  String? toolStatus;

  /// 发送给模型的上下文预算（字符数，约 6-8k token 中文）。
  static const int _maxContextChars = 20000;

  /// 压缩时保留最近消息的字符预算。
  static const int _keepRecentChars = 8000;

  /// 超出预算后的跨会话压缩摘要。
  String summary = '';

  HuanriStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_onScroll);
    _loadChat();
  }

  /// 是否正在加载更早的历史消息（懒加载分页）。
  static const int _pageSize = 30;
  int visibleCount = _pageSize;

  void _onScroll() {
    if (!scrollController.hasClients) return;
    final ScrollPosition position = scrollController.position;
    // reverse 列表：向上滑（pixels 增大）到接近顶部时加载更早的消息
    if (position.pixels >= position.maxScrollExtent - 240 &&
        visibleCount < messages.length) {
      setState(() {
        visibleCount =
            math.min(messages.length, visibleCount + _pageSize);
      });
    }
  }

  void _loadChat() {
    if (store.chatHistoryJson.isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(store.chatHistoryJson);
        if (decoded is List<Object?>) {
          messages.clear();
          for (final Object? item in decoded) {
            if (item is! Map) continue;
            final Object? role = item['role'];
            final Object? content = item['content'];
            if (content is! String || content.isEmpty) continue;
            messages.add(role == 'user'
                ? _ChatEntry.user(content)
                : _ChatEntry.assistant(content));
          }
        }
      } catch (_) {
        // 历史损坏则忽略，不阻塞会话。
      }
    }
    summary = store.chatSummary;
  }

  Future<void> _persistChat() {
    final String json = jsonEncode(messages
        .map((entry) => <String, String>{
              'role': entry.isUser ? 'user' : 'assistant',
              'content': entry.content,
            })
        .toList(growable: false));
    return store.saveChatState(json, summary);
  }

  /// 组装发给模型的上下文：总量超预算时，把较早的对话（连同旧摘要）
  /// 压缩成一段新摘要，只保留最近 [_keepRecentChars] 字符的原文。
  Future<List<LlmMessage>> _contextHistory() async {
    final List<LlmMessage> all = messages
        .map((entry) => entry.isUser
            ? LlmMessage.user(entry.content)
            : LlmMessage.assistant(entry.content))
        .toList(growable: false);
    final int total =
        all.fold<int>(0, (int len, LlmMessage m) => len + m.content.length);
    if (total <= _maxContextChars) return all;
    final List<LlmMessage> recent = <LlmMessage>[];
    int kept = 0;
    for (int i = all.length - 1; i >= 0; i--) {
      final int len = all[i].content.length;
      if (kept + len > _keepRecentChars && recent.length >= 2) break;
      kept += len;
      recent.insert(0, all[i]);
    }
    final List<LlmMessage> older =
        all.take(all.length - recent.length).toList();
    final StringBuffer oldText = StringBuffer();
    if (summary.isNotEmpty) oldText.writeln('（更早摘要）$summary');
    for (final LlmMessage message in older) {
      oldText.writeln('${message.role == 'user' ? '用户' : '助手'}：${message.content}');
    }
    try {
      final LlmService compressor = LlmService(config);
      try {
        summary = await compressor.complete(
          systemPrompt:
              '你是对话压缩器。把给定的多轮对话压缩为不超过 800 字的中文摘要：保留关键事实、用户做过的决定、对资料库做过的修改和未完成的事项。直接输出摘要正文，不要任何前后缀。',
          userPrompt: oldText.toString(),
        );
        if (summary.length > 1600) summary = summary.substring(0, 1600);
      } finally {
        compressor.close();
      }
    } catch (_) {
      // 压缩调用失败时降级为硬截断，保证主对话仍可用。
      final String text = oldText.toString();
      summary = text.length > 1600
          ? '${text.substring(text.length - 1600)}…（更早内容已截断）'
          : text;
    }
    await _persistChat();
    return <LlmMessage>[
      LlmMessage.user('（此前对话的摘要，供参考）\n$summary'),
      ...recent,
    ];
  }

  LlmConfig get config => readLlmConfig(store);

  @override
  void dispose() {
    inputController.dispose();
    scrollController.removeListener(_onScroll);
    scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!scrollController.hasClients) return;
      // reverse 列表的「底部」（最新消息）是 offset 0
      scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  // ------------------------- 工具（资料库访问） -------------------------

  static List<Map<String, Object?>> get _tools => <Map<String, Object?>>[
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'list_library',
            'description': '列出资料库统计：资料总数、各标签数量、今日复习数与连续天数。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{},
              'required': <String>[],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'search_library',
            'description': '按关键词搜索资料（匹配正文内容与标签），可限定某个标签。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'query': <String, Object?>{
                  'type': 'string',
                  'description': '搜索关键词',
                },
                'tag': <String, Object?>{
                  'type': 'string',
                  'description': '可选，限定标签（分类）',
                },
                'limit': <String, Object?>{
                  'type': 'integer',
                  'description': '最多返回条数，默认 20',
                },
              },
              'required': <String>['query'],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'add_card',
            'description':
                '向资料库新增一条学习资料。front 是 Markdown 正文，答案必须写在同一字段里，用 ::: answer ... ::: 围栏包住（默认隐藏，可多个）。所有资料必须带 tag 分类标签。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'front': <String, Object?>{
                  'type': 'string',
                  'description': '正文内容（Markdown，答案写 ::: answer ... ::: 围栏）',
                },
                'tag': <String, Object?>{
                  'type': 'string',
                  'description': '标签（分类），例如：英语词汇、数学、学习方法',
                },
              },
              'required': <String>['front', 'tag'],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'batch_add_cards',
            'description': '批量新增学习资料（一次最多 50 条）。cards 数组每项含 front/tag（答案用 ::: answer ... ::: 围栏写在 front 里），校验规则同 add_card。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'cards': <String, Object?>{
                  'type': 'array',
                  'description': '资料数组，最多 50 条',
                  'items': <String, Object?>{
                    'type': 'object',
                    'properties': <String, Object?>{
                      'front': <String, Object?>{'type': 'string'},
                      'tag': <String, Object?>{'type': 'string'},
                    },
                    'required': <String>['front', 'tag'],
                  },
                },
              },
              'required': <String>['cards'],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'get_card',
            'description': '按 id 获取一条资料的完整正文（含隐藏答案源码），修改前先用它核对原文。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'id': <String, Object?>{
                  'type': 'integer',
                  'description': '资料 id',
                },
              },
              'required': <String>['id'],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'update_card',
            'description':
                '按 id 修改一条资料，只传需要修改的字段（front/tag 可选）。front 是 Markdown 正文，答案用 ::: answer ... ::: 围栏写在同一字段里。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'id': <String, Object?>{'type': 'integer'},
                'front': <String, Object?>{'type': 'string'},
                'tag': <String, Object?>{'type': 'string'},
              },
              'required': <String>['id'],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'batch_set_tag',
            'description': '批量修改一组资料的标签（重新分类），一次最多 100 条。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'ids': <String, Object?>{
                  'type': 'array',
                  'items': <String, Object?>{'type': 'integer'},
                  'description': '资料 id 列表，最多 100 个',
                },
                'tag': <String, Object?>{
                  'type': 'string',
                  'description': '新标签',
                },
              },
              'required': <String>['ids', 'tag'],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'delete_cards',
            'description':
                '按 id 批量删除资料，一次最多 100 条。这是不可恢复的破坏性操作：删除前必须先把要删的 id 和内容摘要列给用户，得到用户明确确认后才能调用。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'ids': <String, Object?>{
                  'type': 'array',
                  'items': <String, Object?>{'type': 'integer'},
                  'description': '要删除的资料 id 列表，最多 100 个',
                },
              },
              'required': <String>['ids'],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'web_search',
            'description':
                '联网搜索最新信息（新闻、技术动态、资料链接、百科等）。当问题涉及时效性、或需要资料库之外的公开信息时使用。返回标题、链接与摘要。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'query': <String, Object?>{
                  'type': 'string',
                  'description': '搜索关键词',
                },
                'limit': <String, Object?>{
                  'type': 'integer',
                  'description': '返回条数，默认 5，最多 10',
                },
              },
              'required': <String>['query'],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'fetch_url',
            'description':
                '读取一个网页的正文内容（转成 Markdown/纯文本返回）。用户给出链接、或搜索结果里的链接需要细读时使用。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'url': <String, Object?>{
                  'type': 'string',
                  'description': '完整的 http(s) 网页地址',
                },
              },
              'required': <String>['url'],
            },
          },
        },
      ];

  Future<String> _executeTool(String name, String argumentsJson) async {
    Object? decoded;
    try {
      decoded = argumentsJson.isEmpty ? <String, Object?>{} : jsonDecode(argumentsJson);
    } catch (_) {
      return '参数不是合法 JSON：$argumentsJson';
    }
    final Map<String, Object?> args =
        decoded is Map<String, Object?> ? decoded : <String, Object?>{};
    switch (name) {
      case 'list_library':
        return _libraryStats();
      case 'search_library':
        return _searchLibrary(args);
      case 'add_card':
        return _addCard(args);
      case 'batch_add_cards':
        return _batchAddCards(args);
      case 'get_card':
        return _getCard(args);
      case 'update_card':
        return _updateCard(args);
      case 'batch_set_tag':
        return _batchSetTag(args);
      case 'delete_cards':
        return _deleteCards(args);
      case 'web_search':
        return _webSearch(args);
      case 'fetch_url':
        return _fetchUrl(args);
      default:
        return '未知工具：$name';
    }
  }

  Future<String> _webSearch(Map<String, Object?> args) async {
    final String query = (args['query'] as String? ?? '').trim();
    if (query.isEmpty) return '缺少搜索关键词 query。';
    final int limit = ((args['limit'] as int?) ?? 5).clamp(1, 10);
    final LlmConfig current = config;
    // DeepSeek 官方 Search API 更准（自带摘要/正文/日期/权威度），优先使用
    if (DeepSeekTools.isDeepSeek(current)) {
      try {
        final List<DeepSeekSearchResult> results =
            await DeepSeekTools.search(current, query, count: limit);
        if (results.isEmpty) return '没有搜索到「$query」的结果。';
        return jsonEncode(<String, Object?>{
          'query': query,
          'provider': 'deepseek',
          'results':
              results.map((DeepSeekSearchResult item) => item.toJson()).toList(),
        });
      } catch (error) {
        // DeepSeek 搜索不可用时退回网页抓取
      }
    }
    try {
      final List<WebSearchResult> results =
          await WebSearchService.search(query, limit: limit);
      if (results.isEmpty) return '没有搜索到「$query」的结果。';
      return jsonEncode(<String, Object?>{
        'query': query,
        'provider': 'bing',
        'results':
            results.map((WebSearchResult item) => item.toJson()).toList(),
      });
    } catch (error) {
      return '搜索失败：$error';
    }
  }

  /// 阅读链接：DeepSeek 用 Fetch API 转 Markdown，其它服务退回简单抓取。
  Future<String> _fetchUrl(Map<String, Object?> args) async {
    final String url = (args['url'] as String? ?? '').trim();
    if (!url.startsWith('http')) return '需要 http(s) 开头的完整网址。';
    final LlmConfig current = config;
    if (DeepSeekTools.isDeepSeek(current)) {
      try {
        final String? page = await DeepSeekTools.fetchPage(current, url);
        if (page != null) {
          return jsonEncode(<String, Object?>{'url': url, 'content': page});
        }
      } catch (_) {
        // 继续走通用抓取
      }
    }
    try {
      final String? text = await WebSearchService.fetchPageText(url);
      if (text == null) return '无法读取该网页内容。';
      return jsonEncode(<String, Object?>{'url': url, 'content': text});
    } catch (error) {
      return '读取网页失败：$error';
    }
  }

  String _libraryStats() {
    final Map<String, int> tagCounts = <String, int>{};
    for (final StudyCard card in store.cards) {
      final String tag = card.tag.isEmpty ? '（未分类）' : card.tag;
      tagCounts[tag] = (tagCounts[tag] ?? 0) + 1;
    }
    final String tags = tagCounts.entries
        .map((MapEntry<String, int> entry) => '${entry.key} ${entry.value}条')
        .join('，');
    return '资料总数 ${store.cards.length} 条；标签分布：$tags；'
        '今日已复习 ${store.reviewedToday} 条；连续学习 ${store.streakDays} 天。';
  }

  String _searchLibrary(Map<String, Object?> args) {
    final String query = (args['query'] as String? ?? '').trim().toLowerCase();
    if (query.isEmpty) return '缺少 query 参数。';
    final String? tag = (args['tag'] as String?)?.trim();
    final int limit = (args['limit'] as num?)?.toInt() ?? 20;
    final List<StudyCard> matched = store.cards.where((StudyCard card) {
      if (tag != null && tag.isNotEmpty && card.tag != tag) return false;
      return card.front.toLowerCase().contains(query) ||
          card.tag.toLowerCase().contains(query);
    }).toList();
    if (matched.isEmpty) return '没有匹配「$query」的资料。';
    final List<String> lines = <String>[
      '共 ${matched.length} 条匹配${matched.length > limit ? '，显示前 $limit 条' : ''}：',
    ];
    for (final StudyCard card in matched.take(limit)) {
      final String answerHint = card.hasAnswers ? '（含隐藏答案）' : '';
      lines.add(
          '- [#${card.id}] [${card.tag}] ${_clip(stripAnswerBlocks(card.front), 80)}$answerHint');
    }
    return lines.join('\n');
  }

  Future<String> _addCard(Map<String, Object?> args) async {
    final String front = (args['front'] as String? ?? '').trim();
    final String tag = (args['tag'] as String? ?? '').trim();
    if (front.isEmpty || tag.isEmpty) return 'front 与 tag 不能为空。';
    final StudyCard card = StudyCard(
      id: store.nextId(),
      front: front,
      tag: tag,
    );
    await store.saveCard(null, card);
    return '已新增资料 #${card.id}：[$tag] ${_clip(stripAnswerBlocks(card.front), 40)}';
  }

  Future<String> _batchAddCards(Map<String, Object?> args) async {
    final Object? rawCards = args['cards'];
    if (rawCards is! List<Object?> || rawCards.isEmpty) {
      return 'cards 数组不能为空。';
    }
    if (rawCards.length > 50) {
      return '一次最多新增 50 条（当前 ${rawCards.length} 条），请分批调用。';
    }
    final List<StudyCard> valid = <StudyCard>[];
    final List<String> problems = <String>[];
    for (int index = 0; index < rawCards.length; index++) {
      final Object? item = rawCards[index];
      if (item is! Map<String, Object?>) {
        problems.add('第 ${index + 1} 条：不是对象');
        continue;
      }
      final String front = (item['front'] as String? ?? '').trim();
      final String tag = (item['tag'] as String? ?? '').trim();
      if (front.isEmpty || tag.isEmpty) {
        problems.add('第 ${index + 1} 条：front 与 tag 不能为空');
        continue;
      }
      valid.add(StudyCard(
        id: store.nextId(),
        front: front,
        tag: tag,
      ));
    }
    if (valid.isEmpty) {
      return '没有可新增的资料。问题：\n${problems.join('\n')}';
    }
    await store.saveCards(valid);
    final StringBuffer report = StringBuffer('已新增 ${valid.length} 条资料：\n');
    for (final StudyCard card in valid) {
      report.writeln(
          '- #${card.id} [${card.tag}] ${_clip(stripAnswerBlocks(card.front), 40)}');
    }
    if (problems.isNotEmpty) {
      report.writeln('以下 ${problems.length} 条未通过校验：\n${problems.join('\n')}');
    }
    return report.toString();
  }

  String _getCard(Map<String, Object?> args) {
    final int? id = (args['id'] as num?)?.toInt();
    if (id == null) return '缺少 id 参数。';
    for (final StudyCard card in store.cards) {
      if (card.id == id) {
        return '#$id [${card.tag}]\n正文：${card.front}';
      }
    }
    return 'id 为 $id 的资料不存在。';
  }

  Future<String> _updateCard(Map<String, Object?> args) async {
    final int? id = (args['id'] as num?)?.toInt();
    if (id == null) return '缺少 id 参数。';
    final int index =
        store.cards.indexWhere((StudyCard card) => card.id == id);
    if (index < 0) return 'id 为 $id 的资料不存在。';
    final StudyCard original = store.cards[index];
    final String front = (args['front'] as String?)?.trim() ?? original.front;
    final String tag = (args['tag'] as String?)?.trim() ?? original.tag;
    if (front.isEmpty || tag.isEmpty) return 'front 与 tag 不能为空。';
    final StudyCard updated = StudyCard(
      id: id,
      front: front,
      tag: tag,
      hits: original.hits,
    );
    await store.saveCard(original, updated);
    return '已更新 #$id：[$tag] ${_clip(stripAnswerBlocks(front), 40)}'
        '${updated.hasAnswers ? '（含隐藏答案）' : ''}';
  }

  Future<String> _batchSetTag(Map<String, Object?> args) async {
    final Object? rawIds = args['ids'];
    final String tag = (args['tag'] as String? ?? '').trim();
    if (rawIds is! List<Object?> || rawIds.isEmpty) return 'ids 不能为空。';
    if (rawIds.length > 100) return '一次最多修改 100 条，请分批调用。';
    if (tag.isEmpty) return 'tag 不能为空。';
    final List<int> ids =
        rawIds.whereType<num>().map((num value) => value.toInt()).toList();
    int changed = 0;
    final List<int> missing = <int>[];
    for (final int id in ids) {
      final int index =
          store.cards.indexWhere((StudyCard card) => card.id == id);
      if (index < 0) {
        missing.add(id);
        continue;
      }
      final StudyCard card = store.cards[index];
      if (card.tag == tag) continue;
      await store.saveCard(
          card,
          StudyCard(
            id: card.id,
            front: card.front,
            tag: tag,
            hits: card.hits,
          ));
      changed++;
    }
    return '已把 $changed 条资料的标签改为「$tag」'
        '${missing.isEmpty ? '' : '；${missing.length} 条 id 不存在：${missing.take(10).join(', ')}'}';
  }

  Future<String> _deleteCards(Map<String, Object?> args) async {
    final Object? rawIds = args['ids'];
    if (rawIds is! List<Object?> || rawIds.isEmpty) return 'ids 不能为空。';
    if (rawIds.length > 100) {
      return '一次最多删除 100 条（当前 ${rawIds.length} 条），请分批调用，并每批都先向用户确认。';
    }
    final List<int> ids =
        rawIds.whereType<num>().map((num value) => value.toInt()).toList();
    final List<String> summaries = <String>[];
    final List<int> missing = <int>[];
    for (final int id in ids) {
      final StudyCard? card = store.cards
          .cast<StudyCard?>()
          .firstWhere((StudyCard? card) => card?.id == id,
              orElse: () => null);
      if (card == null) {
        missing.add(id);
      } else {
        summaries.add('#$id [${card.tag}] ${_clip(card.front, 30)}');
      }
    }
    final List<int> existing =
        ids.where((int id) => !missing.contains(id)).toList();
    if (existing.isEmpty) {
      return '这些 id 都不存在：${ids.take(10).join(', ')}。';
    }
    await store.removeCards(existing.toSet());
    return '已删除 ${existing.length} 条资料：\n${summaries.join('\n')}'
        '${missing.isEmpty ? '' : '\n另有 ${missing.length} 条 id 不存在：${missing.take(10).join(', ')}'}'
        '\n资料库剩余 ${store.cards.length} 条。';
  }

  String _clip(String text, int max) {
    final String compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.length > max ? '${compact.substring(0, max)}…' : compact;
  }

  // ------------------------- 发送 -------------------------

  String get _systemPrompt => <String>[
        '你是「广告学习法」App 内置的学习助手。「广告学习法」是一款 Android 学习提醒应用：把广告抓注意力的那套手法用在学习上——在用户打开目标应用或累计使用一段时间后，用醒目的卡片吸引注意力，弹出学习卡片进行主动回忆。',
        '你可以调用 web_search 工具联网搜索最新信息（新闻、版本动态、技术资料、出处等）；问题涉及时效性时就先搜索，并在回答里附上来源链接，不要凭记忆编造最新事实。',
        '需要细读某个网页时，用 fetch_url 读取它的正文；用户给出链接时先读再答。',
        '资料内容支持 Markdown 与媒体：图片写作 ![描述](图片地址)；视频写作 @[video](视频地址)；音频写作 @[audio](音频地址)。用户想加入图片、视频或音频资料时，直接在 front 里使用这些语法（本地媒体用 huanri-media://文件名 引用）。注意：@[video] 只能放「直接的视频文件地址」（以 .mp4/.m3u8/.webm 结尾）或本地视频；B站、抖音、视频号这类「视频网页链接」不是视频文件，放进去播不了，只能作为普通文字链接或普通资料展示。',
        '用户的资料库是学习资料的集合，每条资料有唯一 id、Markdown 正文 front（可用 ::: answer ... ::: 围栏写隐藏答案，默认隐藏、可多个）和一个标签（tag，即分类）。',
        '你拥有资料库的完整管理能力：',
        '- 查：list_library 看统计；search_library 按关键词/标签检索；get_card 按 id 看全文',
        '- 增：add_card 单条新增；batch_add_cards 批量新增（≤50 条/次）',
        '- 改：update_card 按 id 部分修改；batch_set_tag 批量改分类（≤100 条/次）',
        '- 删：delete_cards 批量删除（≤100 条/次，不可恢复）',
        '规则：',
        '1. 涉及资料库的问题优先用工具取真实数据，不要编造内容或统计。',
        '2. 删除操作不可恢复：调用 delete_cards 前必须先用 search/get_card 列出将删资料的 id 和内容摘要，得到用户明确确认后才执行；用户只说"清理/删除"时先列清单再等确认。',
        '3. 批量新增时内容要简短、适合碎片时间回忆，标签用已有分类体系（可先 list_library 看现有标签），新分类要有理由。',
        '4. 修改前先 get_card 核对原文，避免覆盖丢内容。',
        '5. 用简体中文、简洁的 Markdown 回复。',
      ].join('\n');

  Future<void> _send() async {
    final String text = inputController.text.trim();
    final LlmConfig current = config;
    if (text.isEmpty || busy) return;
    if (!current.isReady) {
      _openSettings();
      return;
    }
    inputController.clear();
    setState(() {
      messages.add(_ChatEntry.user(text));
      busy = true;
      streamingText = '';
      toolStatus = null;
    });
    unawaited(_persistChat());
    _scrollToBottom();
    final LlmService service = LlmService(current);
    try {
      final String reply = await service.send(
        history: await _contextHistory(),
        systemPrompt: _systemPrompt,
        tools: _tools,
        executeTool: _executeTool,
        onTextDelta: (String delta) {
          if (!mounted) return;
          setState(() => streamingText += delta);
          _scrollToBottom();
        },
        onToolCall: (String toolName) {
          if (!mounted) return;
          setState(() => toolStatus = toolName);
        },
      );
      if (!mounted) return;
      setState(() {
        messages.add(_ChatEntry.assistant(reply));
      });
      await _persistChat();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        messages.add(_ChatEntry.assistant('**请求失败**：$error'));
      });
      await _persistChat();
    } finally {
      service.close();
      if (mounted) {
        setState(() {
          busy = false;
          streamingText = '';
          toolStatus = null;
        });
        _scrollToBottom();
      }
    }
  }

  // ------------------------- 配置弹窗 -------------------------

  Future<void> _openSettings() async {
    await showLlmConfigDialog(context, store);
  }

  // ------------------------- UI -------------------------

  @override
  Widget build(BuildContext context) {
    final LlmConfig current = config;
    return AnimatedBuilder(
      animation: store,
      builder: (BuildContext context, Widget? child) {
        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 16, 4),
              child: Row(
                children: <Widget>[
                  const Expanded(
                      child: Text('助手',
                          style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w600,
                              color: ink,
                              letterSpacing: -0.3))),
                  if (messages.isNotEmpty)
                    _headerIconButton(
                      icon: Icons.refresh_rounded,
                      tooltip: '清空对话',
                      onTap: busy
                          ? null
                          : () {
                              setState(() {
                                messages.clear();
                                summary = '';
                              });
                              _persistChat();
                            },
                    ),
                  const SizedBox(width: 6),
                  _headerIconButton(
                    icon: Icons.tune_rounded,
                    tooltip: '模型设置',
                    onTap: _openSettings,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: current.isReady ? orcaSuccess : orcaRing,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      current.isReady
                          ? '已接入模型 ${current.model}'
                          : '未配置模型，点右上角设置接入 OpenAI 兼容接口',
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _buildBody()),
            _buildInputArea(),
          ],
        );
      },
    );
  }

  Widget _headerIconButton({
    required IconData icon,
    required String tooltip,
    VoidCallback? onTap,
  }) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, size: 19),
      style: IconButton.styleFrom(
        backgroundColor: orcaSecondary,
        foregroundColor: ink,
        disabledForegroundColor: muted,
        minimumSize: const Size(34, 34),
        maximumSize: const Size(34, 34),
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(orcaRadiusSm)),
      ),
    );
  }

  Widget _buildBody() {
    if (messages.isEmpty && !busy) {
      return _buildEmptyHint();
    }
    // 只渲染最近 visibleCount 条，向上滑再懒加载更早的历史
    final List<_ChatEntry> visible = messages.length <= visibleCount
        ? messages
        : messages.sublist(messages.length - visibleCount);
    return ListView.builder(
      controller: scrollController,
      // reverse：进入即停在最新消息（底部），向上滑看历史
      reverse: true,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      itemCount: visible.length + (busy ? 1 : 0),
      itemBuilder: (BuildContext context, int index) {
        if (busy && index == 0) {
          // reverse 的 index 0 是最底部：流式回复气泡
          return _buildStreamingBubble();
        }
        final int offset = busy ? 1 : 0;
        final int visibleIndex = visible.length - 1 - (index - offset);
        return _buildBubble(visible[visibleIndex]);
      },
    );
  }

  Widget _buildEmptyHint() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      children: <Widget>[
        const SizedBox(height: 8),
        Row(children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: orcaSecondary,
              borderRadius: BorderRadius.circular(orcaRadius),
            ),
            child: const Icon(Icons.smart_toy_outlined, color: ink, size: 20),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('我是你的学习助手',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ink)),
                SizedBox(height: 2),
                Text('能统计、检索、增删改你的资料库，也能按你的要求生成学习卡片',
                    style: TextStyle(fontSize: 12, height: 1.4, color: muted)),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 20),
        _guideSection(
          title: '常用操作',
          icon: Icons.flash_on_rounded,
          items: <_GuideItem>[
            const _GuideItem(
              icon: Icons.pie_chart_outline_rounded,
              label: '资料库统计',
              prompt: '帮我统计一下资料库：总数、各标签分布，以及今天复习了多少。',
            ),
            const _GuideItem(
              icon: Icons.search_rounded,
              label: '按标签找资料',
              prompt: '帮我列出某个标签下的资料，先给我看有哪些标签，然后我选一个。',
            ),
            const _GuideItem(
              icon: Icons.drive_file_rename_outline_rounded,
              label: '整理标签',
              prompt: '帮我找出内容重复或过于相似的资料，先列清单给我确认，不要直接删。',
            ),
          ],
        ),
        const SizedBox(height: 18),
        _guideSection(
          title: '用 LLM 生成资料',
          icon: Icons.auto_awesome_rounded,
          items: <_GuideItem>[
            const _GuideItem(
              icon: Icons.add_circle_outline_rounded,
              label: '按主题批量生成',
              prompt: '帮我生成 10 条关于「计算机网络」的学习卡片，每条一句话写清一个知识点，标签用「计算机网络」。',
            ),
            const _GuideItem(
              icon: Icons.content_paste_rounded,
              label: '把笔记拆成卡片',
              prompt: '把下面这段笔记拆成 5 张复习卡片，每张正面是一个问题、背面是答案，标签用「复习笔记」：\n\n',
            ),
            const _GuideItem(
              icon: Icons.school_outlined,
              label: '按考试出词卡',
              prompt: '从资料里挑 20 个单词，帮我做成一问一答的卡片，并告诉我哪些可能我还没掌握。',
            ),
          ],
        ),
        const SizedBox(height: 18),
        // 使用说明卡片
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(children: <Widget>[
                  Icon(Icons.tips_and_updates_outlined,
                      size: 16, color: muted),
                  SizedBox(width: 6),
                  Text('怎么让 AI 帮你造资料',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ink)),
                ]),
                const SizedBox(height: 12),
                _stepText('1', '先告诉我主题、数量、想要的标签，比如「20 张英语高频词卡，标签用英语词汇」。'),
                _stepText('2', '我会先列出准备好的内容，或直接调用工具写入资料库。'),
                _stepText('3', '写入前你可以让我先给你看清单，确认后再写。'),
                const SizedBox(height: 4),
                const Text('提示：生成的内容都落在本机资料库，不会上传你的笔记。',
                    style: TextStyle(fontSize: 12, height: 1.5, color: muted)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _stepText(String index, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: orcaSecondary, borderRadius: BorderRadius.circular(5)),
            child: Text(index,
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: ink)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    fontSize: 12.5, height: 1.5, color: muted)),
          ),
        ],
      ),
    );
  }

  Widget _guideSection({
    required String title,
    required IconData icon,
    required List<_GuideItem> items,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(children: <Widget>[
          Icon(icon, size: 14, color: muted),
          const SizedBox(width: 6),
          Text(title,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: muted,
                  letterSpacing: 0.2)),
        ]),
        const SizedBox(height: 8),
        Card(
          child: Column(children: <Widget>[
            for (int i = 0; i < items.length; i++) ...<Widget>[
              if (i > 0)
                const Divider(height: 1, indent: 46, color: orcaBorder),
              Builder(builder: (BuildContext context) {
                final _GuideItem item = items[i];
                return InkWell(
                  borderRadius: BorderRadius.circular(orcaRadiusLg),
                  onTap: () {
                    inputController.text = item.prompt;
                    inputController.selection = TextSelection.fromPosition(
                        TextPosition(offset: inputController.text.length));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 11),
                    child: Row(children: <Widget>[
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: orcaSecondary,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Icon(item.icon, size: 15, color: ink),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(item.label,
                            style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: ink)),
                      ),
                      const Icon(Icons.north_west_rounded,
                          size: 14, color: muted),
                    ]),
                  ),
                );
              }),
            ],
          ]),
        ),
      ],
    );
  }

  Widget _buildBubble(_ChatEntry entry) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Align(
        alignment: entry.isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.82),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: entry.isUser ? orcaSecondary : orcaBackground,
            borderRadius: BorderRadius.circular(orcaRadiusLg),
            border: entry.isUser
                ? null
                : Border.all(color: orcaBorder),
          ),
          child: entry.isUser
              ? Text(entry.content,
                  style: const TextStyle(fontSize: 14, height: 1.5, color: ink))
              : MarkdownView(entry.content,
                  fontSize: 14, color: ink, enableAnswerBlocks: false),
        ),
      ),
    );
  }

  Widget _buildStreamingBubble() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.82),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: orcaBackground,
            borderRadius: BorderRadius.circular(orcaRadiusLg),
            border: Border.all(color: orcaBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (toolStatus != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Text('正在调用 $toolStatus…',
                          style:
                              const TextStyle(fontSize: 12, color: muted)),
                    ],
                  ),
                ),
              if (streamingText.isEmpty && toolStatus == null)
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Text('思考中…', style: TextStyle(fontSize: 12, color: muted)),
                  ],
                )
              else if (streamingText.isNotEmpty)
                MarkdownView('$streamingText▍',
                    fontSize: 14, color: ink, enableAnswerBlocks: false),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInputArea() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: OrcaInput(
          controller: inputController,
          minLines: 1,
          maxLines: 4,
          textInputAction: TextInputAction.send,
          onSubmitted: (String value) => _send(),
          enabled: !busy,
          radius: 14,
          hintText: '问我资料库的事，或让我帮你加资料…',
          style: const TextStyle(fontSize: 14, height: 1.5, color: ink),
          contentPadding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          suffixIcon: Padding(
            padding: const EdgeInsets.only(right: 2),
            child: IconButton.filled(
              onPressed: busy ? null : _send,
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.arrow_upward_rounded, size: 18),
              style: IconButton.styleFrom(
                  backgroundColor: orcaPrimary,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: orcaSecondary,
                  disabledForegroundColor: muted,
                  minimumSize: const Size(36, 36),
                  maximumSize: const Size(36, 36),
                  padding: EdgeInsets.zero),
            ),
          ),
        ),
      ),
    );
  }
}

/// 引导卡片数据。
class _GuideItem {
  const _GuideItem({
    required this.icon,
    required this.label,
    required this.prompt,
  });

  final IconData icon;
  final String label;
  final String prompt;
}
