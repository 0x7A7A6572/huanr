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
import 'markdown_view.dart';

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

  LlmConfig get config {
    if (store.llmConfigJson.isEmpty) return LlmConfig.empty();
    try {
      final Object? decoded = jsonDecode(store.llmConfigJson);
      if (decoded is Map<String, Object?>) return LlmConfig.fromJson(decoded);
    } catch (_) {}
    return LlmConfig.empty();
  }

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
            'description': '列出资料库统计：资料总数、各标签数量、各类型数量、今日复习数与连续天数。',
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
            'description': '按关键词搜索资料（匹配正面/背面内容与标签），可限定某个标签。',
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
                '向资料库新增一条学习资料。type：flip=问答翻转卡（front 问题 back 答案）；knowledge=知识点卡；task=轻任务卡。所有资料必须带 tag 分类标签。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'type': <String, Object?>{
                  'type': 'string',
                  'enum': <String>['flip', 'knowledge', 'task'],
                },
                'front': <String, Object?>{
                  'type': 'string',
                  'description': '正面内容：问题或知识点正文',
                },
                'back': <String, Object?>{
                  'type': 'string',
                  'description': '背面内容：答案，knowledge/task 可留空',
                },
                'tag': <String, Object?>{
                  'type': 'string',
                  'description': '标签（分类），例如：英语词汇、数学、轻任务',
                },
              },
              'required': <String>['type', 'front', 'tag'],
            },
          },
        },
        <String, Object?>{
          'type': 'function',
          'function': <String, Object?>{
            'name': 'batch_add_cards',
            'description': '批量新增学习资料（一次最多 50 条）。cards 数组每项含 type/front/back/tag，校验规则同 add_card。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'cards': <String, Object?>{
                  'type': 'array',
                  'description': '资料数组，最多 50 条',
                  'items': <String, Object?>{
                    'type': 'object',
                    'properties': <String, Object?>{
                      'type': <String, Object?>{
                        'type': 'string',
                        'enum': <String>['flip', 'knowledge', 'task'],
                      },
                      'front': <String, Object?>{'type': 'string'},
                      'back': <String, Object?>{'type': 'string'},
                      'tag': <String, Object?>{'type': 'string'},
                    },
                    'required': <String>['type', 'front', 'tag'],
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
            'description': '按 id 获取一条资料的完整内容（含正面背面全文），修改前先用它核对原文。',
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
                '按 id 修改一条资料，只传需要修改的字段（type/front/back/tag 可选）。改 type 为 flip 时必须提供 back。',
            'parameters': <String, Object?>{
              'type': 'object',
              'properties': <String, Object?>{
                'id': <String, Object?>{'type': 'integer'},
                'type': <String, Object?>{
                  'type': 'string',
                  'enum': <String>['flip', 'knowledge', 'task'],
                },
                'front': <String, Object?>{'type': 'string'},
                'back': <String, Object?>{'type': 'string'},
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
    final Map<String, int> typeCounts = <String, int>{};
    for (final StudyCard card in store.cards) {
      final String tag = card.tag.isEmpty ? '（未分类）' : card.tag;
      tagCounts[tag] = (tagCounts[tag] ?? 0) + 1;
      typeCounts[card.typeLabel] = (typeCounts[card.typeLabel] ?? 0) + 1;
    }
    final String tags = tagCounts.entries
        .map((MapEntry<String, int> entry) => '${entry.key} ${entry.value}条')
        .join('，');
    final String types = typeCounts.entries
        .map((MapEntry<String, int> entry) => '${entry.key} ${entry.value}条')
        .join('，');
    return '资料总数 ${store.cards.length} 条；类型分布：$types；标签分布：$tags；'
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
          card.back.toLowerCase().contains(query) ||
          card.tag.toLowerCase().contains(query);
    }).toList();
    if (matched.isEmpty) return '没有匹配「$query」的资料。';
    final List<String> lines = <String>[
      '共 ${matched.length} 条匹配${matched.length > limit ? '，显示前 $limit 条' : ''}：',
    ];
    for (final StudyCard card in matched.take(limit)) {
      final String back =
          card.back.isEmpty ? '' : ' | 答：${_clip(card.back, 80)}';
      lines.add('- [#${card.id}] [${card.tag}] ${card.typeLabel} ${_clip(card.front, 80)}$back');
    }
    return lines.join('\n');
  }

  Future<String> _addCard(Map<String, Object?> args) async {
    final String type = args['type'] as String? ?? '';
    final String front = (args['front'] as String? ?? '').trim();
    final String back = (args['back'] as String? ?? '').trim();
    final String tag = (args['tag'] as String? ?? '').trim();
    if (front.isEmpty || tag.isEmpty) return 'front 与 tag 不能为空。';
    final StudyCardType cardType;
    switch (type) {
      case 'knowledge':
        cardType = StudyCardType.knowledge;
        break;
      case 'task':
        cardType = StudyCardType.task;
        break;
      case 'flip':
        cardType = StudyCardType.flip;
        break;
      default:
        return 'type 必须是 flip / knowledge / task。';
    }
    if (cardType == StudyCardType.flip && back.isEmpty) {
      return '翻转卡（flip）必须有 back 答案。';
    }
    final StudyCard card = StudyCard(
      id: store.nextId(),
      type: cardType,
      front: front,
      back: back,
      tag: tag,
    );
    await store.saveCard(null, card);
    return '已新增资料 #${card.id}：[$tag] $front';
  }

  StudyCardType? _parseType(String type) {
    switch (type) {
      case 'knowledge':
        return StudyCardType.knowledge;
      case 'task':
        return StudyCardType.task;
      case 'flip':
        return StudyCardType.flip;
      default:
        return null;
    }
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
      final String back = (item['back'] as String? ?? '').trim();
      final StudyCardType? type = _parseType(item['type'] as String? ?? '');
      if (type == null) {
        problems.add('第 ${index + 1} 条：type 必须是 flip/knowledge/task');
        continue;
      }
      if (front.isEmpty || tag.isEmpty) {
        problems.add('第 ${index + 1} 条：front 与 tag 不能为空');
        continue;
      }
      if (type == StudyCardType.flip && back.isEmpty) {
        problems.add('第 ${index + 1} 条：翻转卡必须有 back 答案');
        continue;
      }
      valid.add(StudyCard(
        id: store.nextId(),
        type: type,
        front: front,
        back: back,
        tag: tag,
      ));
    }
    if (valid.isEmpty) {
      return '没有可新增的资料。问题：\n${problems.join('\n')}';
    }
    await store.saveCards(valid);
    final StringBuffer report = StringBuffer('已新增 ${valid.length} 条资料：\n');
    for (final StudyCard card in valid) {
      report.writeln('- #${card.id} [${card.tag}] ${_clip(card.front, 40)}');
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
        return '#$id [${card.tag}] ${card.typeLabel}\n正面：${card.front}\n'
            '背面：${card.back.isEmpty ? '（空）' : card.back}';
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
    final Object? rawType = args['type'];
    StudyCardType type = original.type;
    if (rawType is String) {
      final StudyCardType? parsed = _parseType(rawType);
      if (parsed == null) return 'type 必须是 flip / knowledge / task。';
      type = parsed;
    }
    final String front = (args['front'] as String?)?.trim() ?? original.front;
    final String back = (args['back'] as String?)?.trim() ?? original.back;
    final String tag = (args['tag'] as String?)?.trim() ?? original.tag;
    if (front.isEmpty || tag.isEmpty) return 'front 与 tag 不能为空。';
    if (type == StudyCardType.flip && back.isEmpty) {
      return '翻转卡（flip）必须有 back 答案；请同时提供 back。';
    }
    final StudyCard updated = StudyCard(
      id: id,
      type: type,
      front: front,
      back: back,
      tag: tag,
    );
    await store.saveCard(original, updated);
    return '已更新 #$id：[$tag] ${updated.typeLabel} ${_clip(front, 40)}'
        '${back.isEmpty ? '' : ' | ${_clip(back, 40)}'}';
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
            type: card.type,
            front: card.front,
            back: card.back,
            tag: tag,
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
        '资料内容支持 Markdown 与媒体：图片写作 ![描述](图片地址)；视频写作 @[video](视频地址)；音频写作 @[audio](音频地址)。用户想加入图片、视频或音频资料时，直接在 front/back 里使用这些语法（本地媒体用 huanri-media://文件名 引用）。注意：@[video] 只能放「直接的视频文件地址」（以 .mp4/.m3u8/.webm 结尾）或本地视频；B站、抖音、视频号这类「视频网页链接」不是视频文件，放进去播不了，只能作为普通文字链接或普通资料展示。',
        '用户的资料库是学习资料的集合，每条资料有唯一 id、类型（翻转卡 flip / 知识点 knowledge / 轻任务 task）和一个标签（tag，即分类）。',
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
    final LlmConfig current = config;
    final TextEditingController baseUrl =
        TextEditingController(text: current.baseUrl);
    final TextEditingController apiKey =
        TextEditingController(text: current.apiKey);
    final TextEditingController model =
        TextEditingController(text: current.model);
    final bool? saved = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('模型配置'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: baseUrl,
              decoration: const InputDecoration(
                labelText: '接口地址（OpenAI 兼容）',
                hintText: 'https://api.example.com/v1',
              ),
              autofillHints: const <String>[AutofillHints.url],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: apiKey,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'API Key',
                hintText: '本地 Ollama 可留空',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: model,
              decoration: const InputDecoration(
                labelText: '模型名称',
                hintText: '例如 deepseek-chat',
              ),
            ),
            const SizedBox(height: 8),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('配置只保存在本机。接口需兼容 OpenAI /chat/completions 协议。',
                  style: TextStyle(fontSize: 12, color: muted)),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('保存')),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final LlmConfig updated = LlmConfig(
      baseUrl: baseUrl.text.trim(),
      apiKey: apiKey.text.trim(),
      model: model.text.trim(),
    );
    await store.saveLlmConfig(jsonEncode(updated.toJson()));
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
              padding: const EdgeInsets.fromLTRB(20, 18, 16, 4),
              child: Row(
                children: <Widget>[
                  const Expanded(
                      child: Text('消息',
                          style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              color: ink))),
                  if (messages.isNotEmpty)
                    IconButton.filledTonal(
                      onPressed: busy
                          ? null
                          : () {
                              setState(() {
                                messages.clear();
                                summary = '';
                              });
                              _persistChat();
                            },
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                      style: IconButton.styleFrom(
                          backgroundColor: softTeal, foregroundColor: primary),
                    ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    onPressed: _openSettings,
                    icon: const Icon(Icons.tune_rounded, size: 20),
                    style: IconButton.styleFrom(
                        backgroundColor: softTeal, foregroundColor: primary),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  current.isReady
                      ? '已接入模型 ${current.model}'
                      : '未配置模型，点右上角设置接入 OpenAI 兼容接口',
                  style: const TextStyle(fontSize: 13, color: muted),
                ),
              ),
            ),
            Expanded(child: _buildBody()),
            _buildInputArea(),
          ],
        );
      },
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
            width: 44,
            height: 44,
            decoration:
                const BoxDecoration(color: softTeal, shape: BoxShape.circle),
            child: const Icon(Icons.smart_toy_outlined,
                color: primary, size: 22),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('我是你的学习助手',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: ink)),
                SizedBox(height: 2),
                Text('能统计、检索、增删改你的资料库，也能按你的要求生成学习卡片',
                    style: TextStyle(fontSize: 12, color: muted)),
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
              prompt: '帮我统计一下资料库：总数、各标签分布、各类型分布，以及今天复习了多少。',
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
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE8E8E8)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Row(children: <Widget>[
                Icon(Icons.tips_and_updates_outlined,
                    size: 18, color: brand),
                SizedBox(width: 6),
                Text('怎么让 AI 帮你造资料',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: ink)),
              ]),
              const SizedBox(height: 10),
              _stepText('1', '先告诉我主题、数量、想要的标签，比如「20 张英语高频词卡，标签用英语词汇」。'),
              _stepText('2', '我会先列出准备好的内容，或直接调用工具写入资料库。'),
              _stepText('3', '写入前你可以让我先给你看清单，确认后再写。'),
              const SizedBox(height: 6),
              Text('提示：生成的内容都落在本机资料库，不会上传你的笔记。',
                  style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: muted.withValues(alpha: 0.9))),
            ],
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
            decoration: const BoxDecoration(
                color: softTeal, shape: BoxShape.circle),
            child: Text(index,
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: brand)),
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
          Icon(icon, size: 16, color: primary),
          const SizedBox(width: 6),
          Text(title,
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: ink)),
        ]),
        const SizedBox(height: 10),
        for (final _GuideItem item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                inputController.text = item.prompt;
                inputController.selection = TextSelection.fromPosition(
                    TextPosition(offset: inputController.text.length));
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE8E8E8)),
                ),
                child: Row(children: <Widget>[
                  Icon(item.icon, size: 18, color: brand),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(item.label,
                        style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: ink)),
                  ),
                  const Icon(Icons.north_west_rounded,
                      size: 15, color: muted),
                ]),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBubble(_ChatEntry entry) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: entry.isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.78),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: entry.isUser ? primary : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: entry.isUser
                ? null
                : Border.all(color: const Color(0xFFE8E8E8)),
          ),
          child: entry.isUser
              ? Text(entry.content,
                  style: const TextStyle(fontSize: 14, height: 1.5, color: Colors.white))
              : MarkdownView(entry.content, fontSize: 14, color: ink),
        ),
      ),
    );
  }

  Widget _buildStreamingBubble() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.78),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE8E8E8)),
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
                MarkdownView('$streamingText▍', fontSize: 14, color: ink),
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
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: const Color(0xFFE3E8F0)),
            boxShadow: <BoxShadow>[
              BoxShadow(
                  color: Colors.grey.withValues(alpha: 0.10),
                  offset: const Offset(0, 2),
                  blurRadius: 8.0),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: inputController,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (String value) => _send(),
                  enabled: !busy,
                  style: const TextStyle(fontSize: 14, height: 1.5),
                  decoration: const InputDecoration(
                    hintText: '问我资料库的事，或让我帮你加卡片…',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: IconButton.filled(
                  onPressed: busy ? null : _send,
                  icon: busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.arrow_upward_rounded, size: 20),
                  style: IconButton.styleFrom(
                      backgroundColor: primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(40, 40),
                      maximumSize: const Size(40, 40),
                      padding: EdgeInsets.zero),
                ),
              ),
            ],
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
