import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../domain/models.dart';
import '../services/android_bridge.dart';

class HuanriStore extends ChangeNotifier {
  final List<StudyRule> rules = <StudyRule>[];
  final List<StudyCard> cards = <StudyCard>[];

  /// 短视频式刷题的「评论」= 卡片笔记，只存本机，最新在前。
  final List<CardNote> notes = <CardNote>[];

  /// 收藏过的卡片 id（刷题页顶部「收藏」标签页）。
  final Set<int> favorites = <int>{};

  /// 助手 LLM 配置（LlmConfig 的 JSON），随应用状态一并持久化。
  String llmConfigJson = '';

  /// 助手聊天记录（消息数组 JSON）与跨会话压缩摘要，随应用状态持久化。
  String chatHistoryJson = '';
  String chatSummary = '';

  int reviewedToday = 0;
  int streakDays = 0;
  String _reviewedDate = '';
  int _nextId = 1;

  /// 全局免打扰：开启后该时段内不弹任何广告（开屏/中场/通知栏都生效）。
  bool quietHoursEnabled = true;
  int quietStartHour = 23;
  int quietEndHour = 8;

  static const int _starterDataVersion = 2;
  final AndroidBridge _androidBridge = AndroidBridge();

  String get monitorConfigJson => jsonEncode(<String, Object?>{
        'rules': rules
            .map((StudyRule rule) => rule.toJson())
            .toList(growable: false),
        'cards': cards
            .map((StudyCard card) => card.toJson())
            .toList(growable: false),
        'quietHours': <String, Object?>{
          'enabled': quietHoursEnabled,
          'startHour': quietStartHour,
          'endHour': quietEndHour,
        },
      });

  String? get monitorReadinessIssue {
    if (rules.isEmpty) return '先创建至少一条学习提醒规则。';
    if (cards.isEmpty) return '先创建至少一张学习卡片。';
    for (final StudyRule rule in rules) {
      if (rule.source == ContentSource.fixed &&
          !cards.any((StudyCard card) => card.id == rule.fixedCardId)) {
        return '“${rule.appName}”规则引用的固定卡片已不存在。';
      }
      if (rule.source == ContentSource.collection &&
          rule.collectionName != '全部卡片') {
        final bool hasMatchingCard = cards.any((StudyCard card) =>
            card.tag.isNotEmpty && rule.matchesTag(card.tag));
        if (!hasMatchingCard) return '“${rule.appName}”规则对应的卡片集中没有卡片。';
      }
    }
    return null;
  }

  String _statePath = '';
  String _configPath = '';

  Future<String> _resolveStatePath() async {
    if (_statePath.isNotEmpty) return _statePath;
    try {
      _statePath = await _androidBridge.appStatePath();
    } catch (_) {
      _statePath = '';
    }
    return _statePath;
  }

  Future<String> _resolveConfigPath() async {
    if (_configPath.isNotEmpty) return _configPath;
    try {
      _configPath = await _androidBridge.monitorConfigPath();
    } catch (_) {
      _configPath = '';
    }
    return _configPath;
  }

  Future<String?> _readStateJson() async {
    final String path = await _resolveStatePath();
    if (path.isNotEmpty) {
      final File file = File(path);
      if (await file.exists()) return file.readAsString();
      return null;
    }
    return _androidBridge.readAppState();
  }

  Future<void> load() async {
    final String? savedState = await _readStateJson();
    if (savedState == null) {
      cards.addAll(_starterCards());
      _nextId = cards.length + 1;
      cards.addAll(_additionalStarterCards(_nextId));
      _nextId += cards.length - 30;
      await _persist();
      return;
    }
    final Object? decoded = jsonDecode(savedState);
    if (decoded is! Map<String, Object?> ||
        decoded['schemaVersion'] is! int ||
        (decoded['schemaVersion']! as int) < 1 ||
        (decoded['schemaVersion']! as int) > 2) {
      throw const FormatException('本地数据版本不受支持');
    }
    final Object? rawRules = decoded['rules'];
    final Object? rawCards = decoded['cards'];
    final Object? rawReviewCount = decoded['reviewedToday'];
    final Object? rawStreakDays = decoded['streakDays'];
    final Object? rawReviewedDate = decoded['reviewedDate'];
    if (rawRules is! List<Object?> ||
        rawCards is! List<Object?> ||
        rawReviewCount is! int ||
        rawStreakDays is! int ||
        rawReviewedDate is! String) {
      throw const FormatException('本地数据结构错误');
    }
    rules
      ..clear()
      ..addAll(_decodeList<StudyRule>(rawRules, StudyRule.fromJson));
    cards
      ..clear()
      ..addAll(_decodeList<StudyCard>(rawCards, StudyCard.fromJson));
    final Object? rawNotes = decoded['notes'];
    if (rawNotes is List<Object?>) {
      notes
        ..clear()
        ..addAll(_decodeList<CardNote>(rawNotes, CardNote.fromJson));
    }
    final Object? rawFavorites = decoded['favorites'];
    if (rawFavorites is List<Object?>) {
      favorites
        ..clear()
        ..addAll(rawFavorites.whereType<int>());
    }
    final Object? starterDataVersion = decoded['starterDataVersion'];
    final int savedStarterVersion =
        starterDataVersion is int ? starterDataVersion : 0;
    if (savedStarterVersion < 1 && cards.isEmpty) {
      cards.addAll(_starterCards());
    }
    if (savedStarterVersion < 2) {
      final int greatestExistingId = <int>[
        ...rules.map((StudyRule rule) => rule.id),
        ...cards.map((StudyCard card) => card.id),
      ].fold<int>(0, (int previous, int id) => id > previous ? id : previous);
      cards.addAll(_additionalStarterCards(greatestExistingId + 1));
    }
    _reviewedDate = rawReviewedDate;
    final Object? rawLlmConfig = decoded['llmConfig'];
    llmConfigJson = rawLlmConfig is String ? rawLlmConfig : '';
    final Object? rawChatHistory = decoded['chatHistory'];
    chatHistoryJson = rawChatHistory is String ? rawChatHistory : '';
    final Object? rawChatSummary = decoded['chatSummary'];
    chatSummary = rawChatSummary is String ? rawChatSummary : '';
    final Object? rawQuietHours = decoded['quietHours'];
    if (rawQuietHours is Map) {
      quietHoursEnabled = (rawQuietHours['enabled'] as bool?) ?? true;
      quietStartHour = (rawQuietHours['startHour'] as int?) ?? 23;
      quietEndHour = (rawQuietHours['endHour'] as int?) ?? 8;
    }
    final String today = _dateKey(DateTime.now());
    final String yesterday =
        _dateKey(DateTime.now().subtract(const Duration(days: 1)));
    reviewedToday = _reviewedDate == today ? rawReviewCount : 0;
    streakDays = _reviewedDate == today || _reviewedDate == yesterday
        ? rawStreakDays
        : 0;
    final int greatestId = <int>[
      ...rules.map((StudyRule rule) => rule.id),
      ...cards.map((StudyCard card) => card.id),
    ].fold<int>(0, (int previous, int id) => id > previous ? id : previous);
    _nextId = greatestId + 1;
    if (starterDataVersion != _starterDataVersion ||
        decoded['schemaVersion'] != 2) {
      await _persist();
    }
  }

  List<StudyCard> _starterCards() => <StudyCard>[
        StudyCard(
            id: 1,
            type: StudyCardType.flip,
            front: 'abandon',
            back: 'v. 放弃；抛弃',
            tag: '英语词汇'),
        StudyCard(
            id: 2,
            type: StudyCardType.flip,
            front: 'curious',
            back: 'adj. 好奇的；求知欲强的',
            tag: '英语词汇'),
        StudyCard(
            id: 3,
            type: StudyCardType.flip,
            front: 'maintain',
            back: 'v. 维持；保养；坚持',
            tag: '英语词汇'),
        StudyCard(
            id: 4,
            type: StudyCardType.flip,
            front: 'efficient',
            back: 'adj. 有效率的；高效的',
            tag: '英语词汇'),
        StudyCard(
            id: 5,
            type: StudyCardType.flip,
            front: 'consequence',
            back: 'n. 结果；后果',
            tag: '英语词汇'),
        StudyCard(
            id: 6,
            type: StudyCardType.flip,
            front: 'opportunity',
            back: 'n. 机会；时机',
            tag: '英语词汇'),
        StudyCard(
            id: 7,
            type: StudyCardType.flip,
            front: 'accurate',
            back: 'adj. 准确的；精确的',
            tag: '英语词汇'),
        StudyCard(
            id: 8,
            type: StudyCardType.flip,
            front: 'benefit',
            back: 'n. 益处；v. 使受益',
            tag: '英语词汇'),
        StudyCard(
            id: 9,
            type: StudyCardType.flip,
            front: '如何记忆 “available”？',
            back: 'adj. 可获得的；有空的',
            tag: '英语词汇'),
        StudyCard(
            id: 10,
            type: StudyCardType.flip,
            front: 'reduce',
            back: 'v. 减少；降低',
            tag: '英语词汇'),
        StudyCard(
            id: 11,
            type: StudyCardType.flip,
            front: 'require',
            back: 'v. 需要；要求',
            tag: '英语词汇'),
        StudyCard(
            id: 12,
            type: StudyCardType.flip,
            front: 'confident',
            back: 'adj. 自信的；确信的',
            tag: '英语词汇'),
        StudyCard(
            id: 13,
            type: StudyCardType.flip,
            front: 'environment',
            back: 'n. 环境；周围状况',
            tag: '英语词汇'),
        StudyCard(
            id: 14,
            type: StudyCardType.flip,
            front: 'improve',
            back: 'v. 改进；改善',
            tag: '英语词汇'),
        StudyCard(
            id: 15,
            type: StudyCardType.flip,
            front: '选择 “important” 的近义词',
            back: 'significant / essential',
            tag: '英语词汇'),
        StudyCard(
            id: 16,
            type: StudyCardType.flip,
            front: '反义词：temporary',
            back: 'permanent（永久的）',
            tag: '英语词汇'),
        StudyCard(
            id: 17,
            type: StudyCardType.flip,
            front: 'decision',
            back: 'n. 决定；抉择',
            tag: '英语词汇'),
        StudyCard(
            id: 18,
            type: StudyCardType.flip,
            front: '表达“取决于”',
            back: 'depend on',
            tag: '英语词汇'),
        StudyCard(
            id: 19,
            type: StudyCardType.knowledge,
            front: '牛顿第二定律：物体的加速度与所受合外力成正比，与质量成反比。公式：F = ma。',
            tag: '物理'),
        StudyCard(
            id: 20,
            type: StudyCardType.knowledge,
            front:
                '二次方程 ax² + bx + c = 0 的判别式：Δ = b² − 4ac。Δ > 0 有两个实根，Δ = 0 有一个重根，Δ < 0 无实根。',
            tag: '数学'),
        StudyCard(
            id: 21,
            type: StudyCardType.knowledge,
            front: '光合作用：植物利用光能，将二氧化碳和水转化为有机物并释放氧气。',
            tag: '生物'),
        StudyCard(
            id: 22,
            type: StudyCardType.knowledge,
            front: '《中华人民共和国民法典》：民事主体的人身权利、财产权利以及其他合法权益受法律保护。',
            tag: '法律'),
        StudyCard(
            id: 23,
            type: StudyCardType.knowledge,
            front: '沉没成本是已经发生且无法收回的成本。做决策时应关注未来的增量收益和成本。',
            tag: '经济学'),
        StudyCard(
            id: 24,
            type: StudyCardType.knowledge,
            front: '费曼学习法：尝试用简单语言讲清一个概念，发现讲不清的地方，再回去补足理解。',
            tag: '学习方法'),
        StudyCard(
            id: 25,
            type: StudyCardType.task,
            front: '放下手机，站起来伸展肩颈 20 秒',
            tag: '轻任务'),
        StudyCard(
            id: 26,
            type: StudyCardType.task,
            front: '喝几口水，让眼睛离开屏幕休息一下',
            tag: '轻任务'),
        StudyCard(
            id: 27,
            type: StudyCardType.task,
            front: '回想今天刚学到的一件小事',
            tag: '轻任务'),
        StudyCard(
            id: 28,
            type: StudyCardType.task,
            front: '深呼吸三次，再决定接下来做什么',
            tag: '轻任务'),
        StudyCard(
            id: 29, type: StudyCardType.task, front: '整理桌面上一个小区域', tag: '轻任务'),
        StudyCard(
            id: 30,
            type: StudyCardType.task,
            front: '闭上眼睛休息 10 秒钟',
            tag: '轻任务'),
      ];

  List<StudyCard> _additionalStarterCards(int firstId) {
    int nextId = firstId;
    StudyCard vocabulary(String front, String back) => StudyCard(
          id: nextId++,
          type: StudyCardType.flip,
          front: front,
          back: back,
          tag: '英语词汇',
        );
    StudyCard knowledge(String front, String tag) => StudyCard(
          id: nextId++,
          type: StudyCardType.knowledge,
          front: front,
          tag: tag,
        );
    StudyCard task(String front) => StudyCard(
          id: nextId++,
          type: StudyCardType.task,
          front: front,
          tag: '轻任务',
        );

    return <StudyCard>[
      vocabulary('adapt', 'v. 适应；改编'),
      vocabulary('approach', 'n. 方法；v. 接近'),
      vocabulary('assume', 'v. 假设；承担'),
      vocabulary('available', 'adj. 可获得的；有空的'),
      vocabulary('challenge', 'n. 挑战；v. 向……挑战'),
      vocabulary('communicate', 'v. 沟通；交流'),
      vocabulary('concentrate', 'v. 集中注意力'),
      vocabulary('consider', 'v. 考虑；认为'),
      vocabulary('contribute', 'v. 贡献；促成'),
      vocabulary('describe', 'v. 描述；形容'),
      vocabulary('evidence', 'n. 证据；迹象'),
      vocabulary('feature', 'n. 特征；v. 以……为特色'),
      vocabulary('independent', 'adj. 独立的；自主的'),
      vocabulary('occur', 'v. 发生；出现'),
      vocabulary('participate', 'v. 参加；参与'),
      vocabulary('similar', 'adj. 相似的；类似的'),
      vocabulary('specific', 'adj. 明确的；具体的'),
      vocabulary('suggest', 'v. 建议；表明'),
      vocabulary('various', 'adj. 各种各样的'),
      vocabulary('表达“另一方面”', 'on the other hand'),
      vocabulary('表达“因此”', 'therefore / as a result'),
      vocabulary('表达“例如”', 'for example / for instance'),
      knowledge('勾股定理：直角三角形两条直角边长的平方和，等于斜边长的平方。', '数学'),
      knowledge('圆的面积公式：S = πr²；周长公式：C = 2πr。', '数学'),
      knowledge('三角形内角和为 180°；三角形任意两边之和大于第三边。', '数学'),
      knowledge('一次函数 y = kx + b 的图像是一条直线；k 表示斜率，b 表示纵截距。', '数学'),
      knowledge('概率的基本范围是 0 到 1。必然事件概率为 1，不可能事件概率为 0。', '数学'),
      knowledge('平均数是总和除以数量；中位数是排序后位于中间的数，对极端值较不敏感。', '数学'),
      knowledge('牛顿第一定律：物体在不受外力或所受合外力为零时，保持静止或匀速直线运动。', '物理'),
      knowledge('牛顿第三定律：两个物体间的作用力和反作用力大小相等、方向相反，作用在不同物体上。', '物理'),
      knowledge('密度公式：ρ = m / V，即密度等于质量除以体积。', '物理'),
      knowledge('欧姆定律：在温度等条件不变时，电流 I = U / R。', '物理'),
      knowledge('动能与质量和速度有关：Eₖ = ½mv²。速度增加时，动能按速度平方增加。', '物理'),
      knowledge('声音需要介质传播，真空中不能传播声音。音调与频率有关，响度与振幅有关。', '物理'),
      knowledge('植物光合作用利用光能，将二氧化碳和水转化为有机物，并释放氧气。', '生物'),
      knowledge('细胞是生物体结构和生命活动的基本单位；病毒没有细胞结构。', '生物'),
      knowledge('DNA 携带遗传信息；基因是 DNA 上具有遗传效应的片段。', '生物'),
      knowledge('生态系统由生物群落及其环境组成，包含生产者、消费者和分解者等角色。', '生物'),
      knowledge('人体血液循环分为体循环和肺循环，心脏为血液循环提供动力。', '生物'),
      knowledge('蒸发可以在液体表面发生；沸腾在液体内部和表面同时发生，并达到沸点。', '科学常识'),
      knowledge('地球自转一周约 24 小时，形成昼夜交替；地球公转一周约一年。', '地理'),
      knowledge('纬度表示地点相对赤道的南北位置；经度表示相对本初子午线的东西位置。', '地理'),
      knowledge('水循环包括蒸发、凝结、降水、径流和下渗等过程。', '地理'),
      knowledge('HTTP 是应用层协议，用于客户端与服务器交换 Web 资源；HTTPS 在传输中加入 TLS 保护。', '计算机'),
      knowledge('二进制只使用 0 和 1 表示数值；每一位称为一个 bit，8 bit 组成 1 byte。', '计算机'),
      knowledge('哈希函数把输入映射为固定长度摘要；哈希适合校验与索引，不能直接当作加密使用。', '计算机'),
      knowledge('间隔复习是在逐渐拉长的时间间隔中重复回忆，有助于减缓遗忘。', '学习方法'),
      knowledge('主动回忆是先尝试从记忆中提取答案，再核对资料；比反复阅读更能暴露知识空缺。', '学习方法'),
      knowledge('把大任务拆成下一步可执行的小动作，可以减少启动时的犹豫。', '学习方法'),
      task('离开屏幕，看向远处约 20 秒'),
      task('起身活动一下肩颈和手腕'),
      task('喝几口水，再继续手头的事'),
      task('用一句话复述刚才看到的重点'),
      task('清理桌面或手机里一个小角落'),
      task('做三次缓慢的深呼吸'),
      task('把接下来要做的第一步写下来'),
    ];
  }

  List<T> _decodeList<T>(
      List<Object?> source, T Function(Map<String, Object?>) decode) {
    return source.map<T>((Object? item) {
      if (item is! Map<String, Object?>) {
        throw const FormatException('本地列表项数据格式错误');
      }
      return decode(item);
    }).toList(growable: true);
  }

  /// 全局免打扰设置（作用于所有触发模式）。
  Future<void> setQuietHours(
      {bool? enabled, int? startHour, int? endHour}) async {
    quietHoursEnabled = enabled ?? quietHoursEnabled;
    quietStartHour = startHour ?? quietStartHour;
    quietEndHour = endHour ?? quietEndHour;
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {    final Map<String, Object?> state = <String, Object?>{
      'schemaVersion': 2,
      'starterDataVersion': _starterDataVersion,
      'rules':
          rules.map((StudyRule rule) => rule.toJson()).toList(growable: false),
      'cards':
          cards.map((StudyCard card) => card.toJson()).toList(growable: false),
      'reviewedToday': reviewedToday,
      'streakDays': streakDays,
      'reviewedDate': _reviewedDate,
      'notes':
          notes.map((CardNote note) => note.toJson()).toList(growable: false),
      'favorites': favorites.toList(growable: false),
      'llmConfig': llmConfigJson,
      'chatHistory': chatHistoryJson,
      'chatSummary': chatSummary,
      'quietHours': <String, Object?>{
        'enabled': quietHoursEnabled,
        'startHour': quietStartHour,
        'endHour': quietEndHour,
      },
    };
    final String encoded = jsonEncode(state);
    final String path = await _resolveStatePath();
    if (path.isNotEmpty) {
      final File file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsString(encoded, flush: true);
    } else {
      await _androidBridge.writeAppState(encoded);
    }
    final bool monitoring = await _androidBridge.isMonitoring();
    if (monitoring) {
      final String configPath = await _resolveConfigPath();
      if (configPath.isNotEmpty) {
        final File configFile = File(configPath);
        await configFile.parent.create(recursive: true);
        await configFile.writeAsString(monitorConfigJson, flush: true);
        await _androidBridge.updateMonitoringConfigFromFile();
      } else {
        await _androidBridge.updateMonitoringConfig(monitorConfigJson);
      }
    }
  }

  Future<void> saveRule(StudyRule? original, StudyRule updated) async {
    if (original == null) {
      rules.insert(0, updated);
    } else {
      final int index =
          rules.indexWhere((StudyRule rule) => rule.id == original.id);
      if (index < 0) {
        throw StateError('要编辑的规则已不存在');
      }
      rules[index] = updated;
    }
    await _persist();
    notifyListeners();
  }

  Future<void> removeRule(StudyRule rule) async {
    rules.removeWhere((StudyRule item) => item.id == rule.id);
    await _persist();
    notifyListeners();
  }

  int nextId() => _nextId++;

  int referenceCountFor(StudyCard card) {
    return rules.where((StudyRule rule) {
      if (rule.source == ContentSource.random) return true;
      if (rule.source == ContentSource.fixed) {
        return rule.fixedCardId == card.id;
      }
      return rule.source == ContentSource.collection &&
          card.tag.isNotEmpty &&
          rule.matchesTag(card.tag);
    }).length;
  }

  Future<void> saveCard(StudyCard? original, StudyCard updated) async {
    if (original == null) {
      cards.insert(0, updated);
    } else {
      final int index =
          cards.indexWhere((StudyCard card) => card.id == original.id);
      if (index < 0) {
        throw StateError('要编辑的卡片已不存在');
      }
      cards[index] = updated;
    }
    await _persist();
    notifyListeners();
  }

  Future<void> saveCards(List<StudyCard> newCards) async {
    if (newCards.isEmpty) {
      throw ArgumentError.value(newCards, 'newCards', '导入内容不能为空');
    }
    final Set<int> existingIds = cards.map((StudyCard card) => card.id).toSet();
    for (final StudyCard card in newCards) {
      if (existingIds.contains(card.id)) {
        throw StateError('导入卡片 ID 重复：${card.id}');
      }
      existingIds.add(card.id);
    }
    cards.insertAll(0, newCards);
    await _persist();
    notifyListeners();
  }

  Future<void> removeCard(StudyCard card) async {
    await removeCards(<int>{card.id});
  }

  Future<void> removeCards(Set<int> cardIds) async {
    if (cardIds.isEmpty) {
      throw ArgumentError.value(cardIds, 'cardIds', '至少选择一张卡片');
    }
    cards.removeWhere((StudyCard card) => cardIds.contains(card.id));
    for (int index = 0; index < rules.length; index++) {
      final StudyRule rule = rules[index];
      if (rule.source == ContentSource.fixed &&
          rule.fixedCardId != null &&
          cardIds.contains(rule.fixedCardId)) {
        rules[index] = rule.copyWith(
          source: ContentSource.random,
          clearFixedCardId: true,
        );
      } else if (rule.source == ContentSource.collection &&
          rule.collectionName != '全部卡片' &&
          !cards.any((StudyCard card) =>
              card.tag.isNotEmpty && rule.matchesTag(card.tag))) {
        rules[index] = rule.copyWith(
          source: ContentSource.random,
          collectionName: '全部卡片',
          collectionNames: const <String>[],
        );
      }
    }
    await _persist();
    notifyListeners();
  }

  /// 已掌握的卡片数（砍一刀砍满）。
  int get masteredCount =>
      cards.where((StudyCard card) => card.mastered).length;

  Future<void> markReviewed({int? cardId}) async {
    final String today = _dateKey(DateTime.now());
    final String yesterday =
        _dateKey(DateTime.now().subtract(const Duration(days: 1)));
    if (_reviewedDate != today) {
      streakDays = _reviewedDate == yesterday ? streakDays + 1 : 1;
      _reviewedDate = today;
    }
    reviewedToday++;
    if (cardId != null) markCardHit(cardId, persist: false);
    await _persist();
    notifyListeners();
  }

  /// 「砍一刀」进度 +1（同一张卡累计记住次数）。
  void markCardHit(int cardId, {bool persist = true}) {
    for (int index = 0; index < cards.length; index++) {
      final StudyCard card = cards[index];
      if (card.id != cardId) continue;
      if (card.mastered) return;
      cards[index] = card.copyWith(hits: card.hits + 1);
      if (persist) {
        _persist();
        notifyListeners();
      }
      return;
    }
  }

  /// 某张卡片的笔记，最新在前。
  List<CardNote> notesOf(int cardId) => notes
      .where((CardNote note) => note.cardId == cardId)
      .toList(growable: false);

  int noteCountOf(int cardId) =>
      notes.where((CardNote note) => note.cardId == cardId).length;

  Future<CardNote> addNote(int cardId, String text) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(text, 'text', '笔记内容不能为空');
    }
    final CardNote note = CardNote(
      id: nextId(),
      cardId: cardId,
      text: trimmed,
      createdAt: DateTime.now(),
    );
    notes.insert(0, note);
    await _persist();
    notifyListeners();
    return note;
  }

  Future<void> removeNote(int noteId) async {
    notes.removeWhere((CardNote note) => note.id == noteId);
    await _persist();
    notifyListeners();
  }

  bool isFavorite(int cardId) => favorites.contains(cardId);

  Future<void> toggleFavorite(int cardId) async {
    if (!favorites.remove(cardId)) favorites.add(cardId);
    await _persist();
    notifyListeners();
  }

  Future<void> saveLlmConfig(String json) async {
    llmConfigJson = json;
    await _persist();
    notifyListeners();
  }

  Future<void> saveChatState(String historyJson, String summary) async {
    chatHistoryJson = historyJson;
    chatSummary = summary;
    await _persist();
  }

  /// 启动提醒服务：先把监控配置写入私有文件，再让原生按路径读取，
  /// 避免大配置 JSON 超过 Binder 事务上限。
  Future<void> startMonitoring() async {
    final String configPath = await _resolveConfigPath();
    if (configPath.isEmpty) {
      await _androidBridge.startMonitoring(monitorConfigJson);
      return;
    }
    final File configFile = File(configPath);
    await configFile.parent.create(recursive: true);
    await configFile.writeAsString(monitorConfigJson, flush: true);
    await _androidBridge.startMonitoringFromFile(configPath);
  }

  String _dateKey(DateTime date) {
    final DateTime day = DateTime(date.year, date.month, date.day);
    return '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  }
}
