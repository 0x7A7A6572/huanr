import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../domain/models.dart';
import '../services/android_bridge.dart';

class HuanriStore extends ChangeNotifier {
  /// 每个分片最多存多少张卡：避免把几万张卡序列化成一个 0.5GB 字符串。
  static const int shardSize = 300;
  static const int currentSchemaVersion = 4;

  /// 监控配置格式版本：v2 起配置里只写卡片索引（id/tag/分片名/位置），
  /// 正文由原生按需从分片文件读取，改卡删卡不再重写几百 MB 配置。
  static const int monitorConfigVersion = 2;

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

  /// 全局免打扰：开启后该时段内不弹任何广告（开屏/插屏/通知栏都生效）。
  bool quietHoursEnabled = true;
  int quietStartHour = 23;
  int quietEndHour = 8;

  static const int _starterDataVersion = 2;

  /// 启动加载是否完成：首屏先渲染，加载完成后再取消轻量进度提示。
  bool loaded = false;

  /// 数据结构版本：v3 卡片去掉知识类型；v4 卡片正文拆成分片文件，主状态只留索引。
  static const int _schemaVersion = currentSchemaVersion;
  final AndroidBridge _androidBridge = AndroidBridge();

  /// 卡片正文写在独立分片里，主状态 JSON 只保存分片名与数量。
  final List<String> _cardShards = <String>[];
  final Map<int, String> _cardShardById = <int, String>{};
  final List<StudyCard> _pendingNewCards = <StudyCard>[];
  int _nextShardId = 1;

  /// 「砍一刀」进度的权威副本，随主状态落盘。
  /// 分片文件里的 hits 只是上次重写分片时的快照，改一次进度不再重写 5MB 分片。
  final Map<int, int> _cardHits = <int, int>{};

  /// 卡片/规则/免打扰变化后，监控配置需要重写；纯启动复用磁盘上的现有文件即可。
  bool _monitorConfigDirty = false;

  /// 列表/筛选缓存用：卡片内容或集合发生变化时递增。
  int _cardRevision = 0;
  int get cardRevision => _cardRevision;

  /// 收藏变化的版本号，刷题页用它决定要不要重建收藏池。
  int _favoritesRevision = 0;
  int get favoritesRevision => _favoritesRevision;

  /// 兼容旧调用方（原生没给出配置文件路径时的 Binder 回退）：同样是紧凑配置，
  /// 不再把几万张卡的正文塞进去（那会直接超过 Binder 事务上限）。
  String get monitorConfigJson {
    final StringBuffer buffer = StringBuffer()
      ..write('{"monitorConfigVersion":')
      ..write(monitorConfigVersion)
      ..write(',"rules":')
      ..write(jsonEncode(
          rules.map((StudyRule rule) => rule.toJson()).toList(growable: false)))
      ..write(',"quietHours":')
      ..write(jsonEncode(<String, Object?>{
        'enabled': quietHoursEnabled,
        'startHour': quietStartHour,
        'endHour': quietEndHour,
      }))
      ..write(',"cardIndex":[');
    bool first = true;
    for (final String entry in _cardIndexEntries()) {
      if (!first) buffer.write(',');
      first = false;
      buffer.write(entry);
    }
    buffer.write(']}');
    return buffer.toString();
  }

  /// 逐张卡生成监控索引条目 `{"id":..,"tag":..,"shard":..,"i":..}`。
  /// `i` 只是分片内位置提示：原生读到分片后仍按 id 校验，
  /// 分片内容变化（命中计数、编辑）时最多退化成一次线性查找，不会显示错卡。
  Iterable<String> _cardIndexEntries() sync* {
    final Map<String, int> positionInShard = <String, int>{};
    for (final StudyCard card in cards) {
      final String? shard = _cardShardById[card.id];
      if (shard == null) continue;
      final int position = positionInShard[shard] ?? 0;
      positionInShard[shard] = position + 1;
      yield '{"id":${card.id},"tag":${jsonEncode(card.tag)},'
          '"shard":${jsonEncode(shard)},"i":$position}';
    }
  }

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
    if (path.isEmpty) return _androidBridge.readAppState();
    final File file = File(path);
    if (!await file.exists()) return null;
    // 旧版把 3 万张卡全写进主状态（几百 MB），先在 isolate 里拆成分片再读，
    // 避免主线程一次性 jsonDecode 大字符串导致卡死。
    if (await file.length() > 4 * 1024 * 1024) {
      await compute(_migrateLegacyState, _MigrationArgs(
        statePath: path,
        cardsDir: await _resolveCardsDir(),
      ));
    }
    return file.readAsString();
  }

  Future<void> load() async {
    final Stopwatch sw = Stopwatch()..start();
    _startupLog('load begin', sw);
    String? savedState = await _readStateJson();
    _startupLog('read state', sw);
    if (savedState == null) {
      cards.addAll(_starterCards());
      _nextId = cards.length + 1;
      cards.addAll(_additionalStarterCards(_nextId));
      _nextId += cards.length - 24;
      final List<String> shardNames = _assignNewShards(cards, prepend: false);
      await _writeShardsGrouped(shardNames.toSet());
      _cardRevision++;
      await _persist();
      loaded = true;
      _startupLog('load done (fresh)', sw);
      notifyListeners();
      return;
    }
    if (savedState.length > 4 * 1024 * 1024) {
      // 非文件分支（旧 SharedPreferences）的大状态：同样在 isolate 里迁移。
      savedState = await compute(_migrateLegacyState, _MigrationArgs(
        raw: savedState,
        cardsDir: await _resolveCardsDir(),
      ));
    }
    final Object? decoded = jsonDecode(savedState);
    _startupLog('decode state', sw);
    if (decoded is! Map<String, Object?> ||
        decoded['schemaVersion'] is! int ||
        (decoded['schemaVersion']! as int) < 1 ||
        (decoded['schemaVersion']! as int) > _schemaVersion) {
      throw const FormatException('本地数据版本不受支持');
    }
    final Object? rawRules = decoded['rules'];
    final Object? rawShards = decoded['cardShards'];
    final Object? rawCards = decoded['cards'];
    final Object? rawReviewCount = decoded['reviewedToday'];
    final Object? rawStreakDays = decoded['streakDays'];
    final Object? rawReviewedDate = decoded['reviewedDate'];
    if (rawRules is! List<Object?> ||
        (rawShards is! List<Object?> && rawCards is! List<Object?>) ||
        rawReviewCount is! int ||
        rawStreakDays is! int ||
        rawReviewedDate is! String) {
      throw const FormatException('本地数据结构错误');
    }
    rules
      ..clear()
      ..addAll(_decodeList<StudyRule>(rawRules, StudyRule.fromJson));
    cards.clear();
    _cardShardById.clear();
    _cardShards.clear();
    final Object? rawNextShard = decoded['nextShardId'];
    _nextShardId = rawNextShard is int && rawNextShard > 0 ? rawNextShard : 1;
    if (rawShards is List<Object?>) {
      _cardShards.addAll(rawShards.whereType<String>());
      await _loadCardsFromShards();
      _startupLog('load cards from shards', sw);
    } else if (rawCards is List<Object?>) {
      // 小体量的旧 v3 状态：兼容读取，随后改写成分片。
      cards.addAll(_decodeList<StudyCard>(rawCards, StudyCard.fromJson));
      final List<String> shardNames = _assignNewShards(cards, prepend: false);
      await _writeShardsGrouped(shardNames.toSet());
    }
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
    final Object? rawCardHits = decoded['cardHits'];
    if (rawCardHits is Map) {
      _cardHits.clear();
      rawCardHits.forEach((Object? key, Object? value) {
        final int? id = key is int ? key : int.tryParse('$key');
        final int? hits =
            value is num ? value.toInt() : int.tryParse('$value');
        if (id != null && hits != null && hits > 0) _cardHits[id] = hits;
      });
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
    // 老数据迁移时可能新增了起始卡，补齐它们的分片。
    if (await _ensureAllCardsSharded()) {
      // 卡片与分片的归属变了：监控配置里的索引已过期，下次启动服务时重写。
      _monitorConfigDirty = true;
    }
    _startupLog('ensure sharded', sw);
    _applyCardHits();
    _cardRevision++;
    if (starterDataVersion != _starterDataVersion ||
        decoded['schemaVersion'] != _schemaVersion) {
      await _persist();
      _startupLog('persist', sw);
    }
    loaded = true;
    _startupLog('load done', sw);
    notifyListeners();
    // 首屏已经出来了，再补一次监控配置检查：旧格式（正文全塞在配置里）、
    // 0 字节或写了一半的配置文件都要换成紧凑索引，提醒服务才读得到卡片。
    await _refreshMonitorConfigIfNeeded();
  }

  List<StudyCard> _starterCards() {
    int nextId = 1;
    StudyCard vocabulary(String front, String answer) => StudyCard(
          id: nextId++,
          front: composeAnswerContent(front, answer: answer),
          tag: '英语词汇',
        );
    StudyCard knowledge(String front, String tag) => StudyCard(
          id: nextId++,
          front: front,
          tag: tag,
        );
    return <StudyCard>[
      vocabulary('abandon', 'v. 放弃；抛弃'),
      vocabulary('curious', 'adj. 好奇的；求知欲强的'),
      vocabulary('maintain', 'v. 维持；保养；坚持'),
      vocabulary('efficient', 'adj. 有效率的；高效的'),
      vocabulary('consequence', 'n. 结果；后果'),
      vocabulary('opportunity', 'n. 机会；时机'),
      vocabulary('accurate', 'adj. 准确的；精确的'),
      vocabulary('benefit', 'n. 益处；v. 使受益'),
      vocabulary('如何记忆 “available”？', 'adj. 可获得的；有空的'),
      vocabulary('reduce', 'v. 减少；降低'),
      vocabulary('require', 'v. 需要；要求'),
      vocabulary('confident', 'adj. 自信的；确信的'),
      vocabulary('environment', 'n. 环境；周围状况'),
      vocabulary('improve', 'v. 改进；改善'),
      vocabulary('选择 “important” 的近义词', 'significant / essential'),
      vocabulary('反义词：temporary', 'permanent（永久的）'),
      vocabulary('decision', 'n. 决定；抉择'),
      vocabulary('表达“取决于”', 'depend on'),
      knowledge('牛顿第二定律：物体的加速度与所受合外力成正比，与质量成反比。公式：F = ma。', '物理'),
      knowledge(
          '二次方程 ax² + bx + c = 0 的判别式：Δ = b² − 4ac。Δ > 0 有两个实根，Δ = 0 有一个重根，Δ < 0 无实根。',
          '数学'),
      knowledge('光合作用：植物利用光能，将二氧化碳和水转化为有机物并释放氧气。', '生物'),
      knowledge('《中华人民共和国民法典》：民事主体的人身权利、财产权利以及其他合法权益受法律保护。', '法律'),
      knowledge('沉没成本是已经发生且无法收回的成本。做决策时应关注未来的增量收益和成本。', '经济学'),
      knowledge('费曼学习法：尝试用简单语言讲清一个概念，发现讲不清的地方，再回去补足理解。', '学习方法'),
    ];
  }

  List<StudyCard> _additionalStarterCards(int firstId) {
    int nextId = firstId;
    StudyCard vocabulary(String front, String answer) => StudyCard(
          id: nextId++,
          front: composeAnswerContent(front, answer: answer),
          tag: '英语词汇',
        );
    StudyCard knowledge(String front, String tag) => StudyCard(
          id: nextId++,
          front: front,
          tag: tag,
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
      knowledge('间隔复习是在逐渐拉长的时间间隔中重复回忆，有助于减缓遗忘。', '学习方法'),
      knowledge('主动回忆是先尝试从记忆中提取答案，再核对资料；比反复阅读更能暴露知识空缺。', '学习方法'),
      knowledge('把大任务拆成下一步可执行的小动作，可以减少启动时的犹豫。', '学习方法'),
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

  /// 卡片分片目录：跟主状态文件放在同一个应用私有目录里。
  Future<String> _resolveCardsDir() async {
    final String statePath = await _resolveStatePath();
    final String base = statePath.isNotEmpty
        ? File(statePath).parent.path
        : Directory.systemTemp.path;
    return '$base${Platform.pathSeparator}huanri_cards';
  }

  /// 分片解析全部放到后台 isolate，主 isolate 只把结果挂回内存，避免几万张卡卡住首帧。
  Future<void> _loadCardsFromShards() async {
    if (_cardShards.isEmpty) return;
    final String dir = await _resolveCardsDir();
    final Map<String, List<StudyCard>> parsedShards =
        await compute(_loadShardsInIsolate, _ShardLoadArgs(
      dir: dir,
      shardNames: _cardShards,
    ));
    for (final MapEntry<String, List<StudyCard>> entry in parsedShards.entries) {
      for (final StudyCard card in entry.value) {
        cards.add(card);
        _cardShardById[card.id] = entry.key;
      }
    }
  }

  /// 返回是否真的补写了分片（补写过就说明监控配置里的索引需要刷新）。
  Future<bool> _ensureAllCardsSharded() async {
    final List<StudyCard> missing = <StudyCard>[];
    for (final StudyCard card in cards) {
      if (!_cardShardById.containsKey(card.id)) missing.add(card);
    }
    if (missing.isEmpty) return false;
    final List<String> names = _assignNewShards(missing, prepend: false);
    await _writeShardsGrouped(names.toSet());
    return true;
  }

  /// 把主状态里最新的「砍一刀」进度覆盖到内存卡片上（分片里的 hits 只是快照）。
  void _applyCardHits() {
    if (_cardHits.isEmpty) return;
    for (int index = 0; index < cards.length; index++) {
      final StudyCard card = cards[index];
      final int? hits = _cardHits[card.id];
      if (hits != null && hits != card.hits) {
        cards[index] = card.copyWith(hits: hits);
      }
    }
  }

  /// 给新卡片分配分片名；导入的新卡放在前面，追加的放在后面，顺序与内存一致。
  List<String> _assignNewShards(List<StudyCard> newCards,
      {required bool prepend}) {
    final List<String> names = <String>[];
    for (int start = 0; start < newCards.length; start += shardSize) {
      final int end = start + shardSize < newCards.length
          ? start + shardSize
          : newCards.length;
      final String name =
          'cards-${_nextShardId.toString().padLeft(8, '0')}.json';
      _nextShardId++;
      for (int index = start; index < end; index++) {
        _cardShardById[newCards[index].id] = name;
      }
      names.add(name);
    }
    if (prepend) {
      _cardShards.insertAll(0, names);
    } else {
      _cardShards.addAll(names);
    }
    return names;
  }

  /// 一次遍历内存卡片，只重写受影响的分片；序列化与磁盘 IO 全在后台 isolate，
  /// 主线程只做分组（3 万张卡约几毫秒）。分片被删空时直接删文件并摘掉索引，
  /// 不再写空 JSON，也不再让主状态里的分片列表越攒越多。
  Future<void> _writeShardsGrouped(Set<String> names) async {
    if (names.isEmpty) return;
    final Map<String, List<Map<String, Object?>>> grouped =
        <String, List<Map<String, Object?>>>{};
    for (final StudyCard card in cards) {
      final String? name = _cardShardById[card.id];
      if (name == null || !names.contains(name)) continue;
      (grouped[name] ??= <Map<String, Object?>>[]).add(card.toJson());
    }
    final String dir = await _resolveCardsDir();
    final List<String> emptied =
        names.where((String name) => !grouped.containsKey(name)).toList();
    for (final MapEntry<String, List<Map<String, Object?>>> entry
        in grouped.entries) {
      // 一个分片一次 isolate 调用：单次消息最多约 5MB，
      // 删 3 万条时也不会一次性搬运几百 MB 数据。
      await compute<_ShardWriteArgs, int>(
        _writeShardInIsolate,
        _ShardWriteArgs(dir: dir, name: entry.key, cards: entry.value),
      );
    }
    if (emptied.isNotEmpty) {
      await compute<_ShardDeleteArgs, int>(
        _deleteShardsInIsolate,
        _ShardDeleteArgs(dir: dir, names: emptied),
      );
      _cardShards.removeWhere(emptied.contains);
    }
  }

  /// 监控配置流式写文件：规则 + 免打扰 + 卡片索引（3 万张卡约 2MB）。
  /// 卡片正文不再进配置，删卡/改卡从「重写 0.5GB」变成「重写 2MB 索引」；
  /// 只在卡片/规则/免打扰变化时调用，普通复习与设置变更不重写监控配置。
  Future<void> _writeMonitorConfig({bool start = false}) async {
    final String path = await _resolveConfigPath();
    if (path.isEmpty) {
      final String encoded = monitorConfigJson;
      if (start) {
        await _androidBridge.startMonitoring(encoded);
      } else {
        await _androidBridge.updateMonitoringConfig(encoded);
      }
      _monitorConfigDirty = false;
      return;
    }
    final String dir = await _resolveCardsDir();
    final File file = File(path);
    await file.parent.create(recursive: true);
    final Stopwatch sw = Stopwatch()..start();
    int indexEntries = 0;
    await _writeFileAtomically(file, (IOSink sink) async {
      sink.write('{"monitorConfigVersion":$monitorConfigVersion,"rules":');
      sink.write(jsonEncode(
          rules.map((StudyRule rule) => rule.toJson()).toList(growable: false)));
      sink.write(',"quietHours":');
      sink.write(jsonEncode(<String, Object?>{
        'enabled': quietHoursEnabled,
        'startHour': quietStartHour,
        'endHour': quietEndHour,
      }));
      sink.write(',"cardsDir":');
      sink.write(jsonEncode(dir));
      sink.write(',"cardIndex":[');
      await sink.flush();
      // 索引分块写并周期性让出事件循环：几万条也不会一次性卡住主线程。
      final StringBuffer buffer = StringBuffer();
      int written = 0;
      for (final String entry in _cardIndexEntries()) {
        if (written > 0) buffer.write(',');
        buffer.write(entry);
        written++;
        if (written % 2000 == 0) {
          sink.write(buffer.toString());
          buffer.clear();
          await sink.flush();
          await Future<void>.delayed(Duration.zero);
        }
      }
      sink.write(buffer.toString());
      sink.write(']}');
      await sink.flush();
      indexEntries = written;
    });
    _perfLog('monitor config ${await file.length()}B '
        '(index=$indexEntries, rules=${rules.length})', sw);
    if (start) {
      await _androidBridge.startMonitoringFromFile(path);
    } else {
      await _androidBridge.updateMonitoringConfigFromFile();
    }
    _monitorConfigDirty = false;
  }

  /// 全局免打扰设置（作用于所有触发模式）。
  Future<void> setQuietHours(
      {bool? enabled, int? startHour, int? endHour}) async {
    quietHoursEnabled = enabled ?? quietHoursEnabled;
    quietStartHour = startHour ?? quietStartHour;
    quietEndHour = endHour ?? quietEndHour;
    await _persist(updateMonitor: true);
    notifyListeners();
  }

  /// 主状态只存索引与设置；卡片正文在分片文件里。
  /// [updateMonitor] 仅在规则/卡片/免打扰变化时置 true，避免普通操作重写大配置。
  Future<void> _persist({bool updateMonitor = false}) async {
    final Stopwatch sw = Stopwatch()..start();
    final Map<String, Object?> state = <String, Object?>{
      'schemaVersion': _schemaVersion,
      'starterDataVersion': _starterDataVersion,
      'cardShards': _cardShards,
      'cardCount': cards.length,
      'nextShardId': _nextShardId,
      'rules':
          rules.map((StudyRule rule) => rule.toJson()).toList(growable: false),
      'reviewedToday': reviewedToday,
      'streakDays': streakDays,
      'reviewedDate': _reviewedDate,
      'notes':
          notes.map((CardNote note) => note.toJson()).toList(growable: false),
      'favorites': favorites.toList(growable: false),
      'cardHits': _cardHits,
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
      await _writeFileAtomically(
          file, (IOSink sink) async => sink.write(encoded));
    } else {
      await _androidBridge.writeAppState(encoded);
    }
    if (updateMonitor) {
      _monitorConfigDirty = true;
      if (await _androidBridge.isMonitoring()) {
        await _writeMonitorConfig();
      }
    }
    _perfLog('persist state ${encoded.length} chars '
        '(cards=${cards.length}, monitor=$updateMonitor)', sw);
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
    await _persist(updateMonitor: true);
    notifyListeners();
  }

  Future<void> removeRule(StudyRule rule) async {
    rules.removeWhere((StudyRule item) => item.id == rule.id);
    await _persist(updateMonitor: true);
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
      final List<String> names = _assignNewShards(<StudyCard>[updated], prepend: true);
      await _writeShardsGrouped(names.toSet());
    } else {
      final int index =
          cards.indexWhere((StudyCard card) => card.id == original.id);
      if (index < 0) {
        throw StateError('要编辑的卡片已不存在');
      }
      cards[index] = updated;
      final String? name = _cardShardById[updated.id];
      if (name != null) await _writeShardsGrouped(<String>{name});
    }
    _cardRevision++;
    await _persist(updateMonitor: true);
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
    final List<String> names = _assignNewShards(newCards, prepend: true);
    await _writeShardsGrouped(names.toSet());
    _cardRevision++;
    await _persist(updateMonitor: true);
    notifyListeners();
  }

  /// 大批量导入时用：先把卡片放进内存，暂不写盘，避免每批都重写整份状态。
  /// 调用方在全部批次结束后必须调用 [persistNow]。
  void appendCardsWithoutPersist(List<StudyCard> newCards) {
    if (newCards.isEmpty) return;
    final Set<int> existingIds = cards.map((StudyCard card) => card.id).toSet();
    for (final StudyCard card in newCards) {
      if (existingIds.contains(card.id)) {
        throw StateError('导入卡片 ID 重复：${card.id}');
      }
      existingIds.add(card.id);
    }
    cards.addAll(newCards);
    _pendingNewCards.addAll(newCards);
  }

  /// 分批导入结束后一次性落盘，并通知界面刷新。
  Future<void> persistNow() async {
    if (_pendingNewCards.isNotEmpty) {
      final List<String> names =
          _assignNewShards(_pendingNewCards, prepend: false);
      _pendingNewCards.clear();
      await _writeShardsGrouped(names.toSet());
    }
    _cardRevision++;
    await _persist(updateMonitor: true);
    notifyListeners();
  }

  Future<void> removeCard(StudyCard card) async {
    await removeCards(<int>{card.id});
  }

  Future<void> removeCards(Set<int> cardIds) async {
    if (cardIds.isEmpty) {
      throw ArgumentError.value(cardIds, 'cardIds', '至少选择一张卡片');
    }
    final Stopwatch sw = Stopwatch()..start();
    final Set<String> affectedShards = <String>{};
    for (final int id in cardIds) {
      _cardHits.remove(id);
      final String? name = _cardShardById.remove(id);
      if (name != null) affectedShards.add(name);
    }
    cards.removeWhere((StudyCard card) => cardIds.contains(card.id));
    // 被删卡片的收藏与笔记一并清掉，否则主状态会一直攒着指向已删卡片的记录。
    final int favoritesBefore = favorites.length;
    favorites.removeWhere(cardIds.contains);
    final bool favoritesChanged = favorites.length != favoritesBefore;
    notes.removeWhere((CardNote note) => cardIds.contains(note.cardId));
    // 规则修正：剩余标签集合只算一次。原来每条卡片集规则都要全量扫描几万张卡，
    // 规则多时是 O(规则数 × 卡片数)。
    final bool hasCollectionRule = rules.any((StudyRule rule) =>
        rule.source == ContentSource.collection &&
        rule.collectionName != '全部卡片');
    final Set<String> remainingTags = hasCollectionRule
        ? cards
            .map((StudyCard card) => card.tag)
            .where((String tag) => tag.isNotEmpty)
            .toSet()
        : const <String>{};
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
          !remainingTags.any((String tag) => rule.matchesTag(tag))) {
        rules[index] = rule.copyWith(
          source: ContentSource.random,
          collectionName: '全部卡片',
          collectionNames: const <String>[],
        );
      }
    }
    _cardRevision++;
    if (favoritesChanged) _favoritesRevision++;
    // 先刷新界面：内存态已经改完，用户立刻看到卡片消失；
    // 分片重写与状态落盘在后面继续（分片在后台 isolate，主状态只有几 KB～几百 KB）。
    notifyListeners();
    _perfLog('remove ${cardIds.length} cards -> memory+ui done '
        '(left=${cards.length}, touchedShards=${affectedShards.length})', sw);
    await _writeShardsGrouped(affectedShards);
    _perfLog('remove -> shards flushed', sw);
    await _persist(updateMonitor: true);
    _perfLog('remove -> state persisted', sw);
  }

  /// 已掌握卡片数，按卡片版本缓存，避免每次构建都全量遍历几万张卡。
  int? _masteredCountCache;
  int _masteredCountRevision = -1;
  int get masteredCount {
    final int? cached = _masteredCountCache;
    if (cached != null && _masteredCountRevision == _cardRevision) return cached;
    final int count = cards.where((StudyCard card) => card.mastered).length;
    _masteredCountCache = count;
    _masteredCountRevision = _cardRevision;
    return count;
  }

  Future<void> markReviewed({int? cardId}) async {
    final String today = _dateKey(DateTime.now());
    final String yesterday =
        _dateKey(DateTime.now().subtract(const Duration(days: 1)));
    if (_reviewedDate != today) {
      streakDays = _reviewedDate == yesterday ? streakDays + 1 : 1;
      _reviewedDate = today;
    }
    reviewedToday++;
    if (cardId != null) {
      markCardHit(cardId, persist: false);
      _cardRevision++;
    }
    await _persist();
    notifyListeners();
  }

  /// 「砍一刀」进度 +1（同一张卡累计记住次数）。
  /// 进度只写进主状态的 cardHits（几百 KB），不再为此重写整个 5MB 分片文件：
  /// 刷题连续滑动时，原来每滑一次都要序列化并落盘一个分片。
  void markCardHit(int cardId, {bool persist = true}) {
    for (int index = 0; index < cards.length; index++) {
      final StudyCard card = cards[index];
      if (card.id != cardId) continue;
      if (card.mastered) return;
      final int hits = card.hits + 1;
      cards[index] = card.copyWith(hits: hits);
      _cardHits[cardId] = hits;
      if (persist) {
        _cardRevision++;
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
    _favoritesRevision++;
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
    final String path = await _resolveConfigPath();
    // 启动/服务重启时复用磁盘上的现有配置，不再无条件全量重写 0.5GB 文件。
    // 只有卡片/规则/免打扰真正变化（_monitorConfigDirty）或文件不是当前格式时才重写。
    if (path.isNotEmpty &&
        !_monitorConfigDirty &&
        await _monitorConfigIsCurrent(path)) {
      await _androidBridge.startMonitoringFromFile(path);
      return;
    }
    await _writeMonitorConfig(start: true);
  }

  /// 磁盘上的监控配置是不是当前格式：只读开头 128 字节看版本号，
  /// 绝不为判断格式去读整个文件（旧格式配置可能有几百 MB）。
  Future<bool> _monitorConfigIsCurrent(String path) async {
    final File file = File(path);
    try {
      if (!await file.exists()) return false;
      if (await file.length() <= 0) return false;
      final RandomAccessFile raf = await file.open();
      try {
        final List<int> head = await raf.read(128);
        return utf8
            .decode(head, allowMalformed: true)
            .contains('"monitorConfigVersion":$monitorConfigVersion');
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// 配置过期（旧格式 / 0 字节 / 半截）时标记为脏：提醒服务正在跑就立刻重写，
  /// 没跑就等下次开启服务时重写，避免启动阶段白白写一遍文件。
  Future<void> _refreshMonitorConfigIfNeeded() async {
    final String path = await _resolveConfigPath();
    if (path.isEmpty) return;
    if (await _monitorConfigIsCurrent(path)) return;
    _monitorConfigDirty = true;
    try {
      if (await _androidBridge.isMonitoring()) {
        await _writeMonitorConfig();
      }
    } catch (_) {
      // 原生接口不可用（例如桌面端调试）时忽略，下次开启服务再补写。
    }
  }

  String _dateKey(DateTime date) {
    final DateTime day = DateTime(date.year, date.month, date.day);
    return '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  }
}

void _startupLog(String phase, Stopwatch sw) {
  if (kDebugMode) {
    debugPrint('[huanri-startup] $phase: ${sw.elapsedMilliseconds}ms');
  }
}

/// 数据写入耗时（删除卡片 / 主状态落盘 / 监控配置重写）。
/// 只在 debug 构建打印，真机用 `adb logcat | findstr huanri-perf` 就能复核卡顿是否消失。
void _perfLog(String phase, Stopwatch sw) {
  if (kDebugMode) {
    debugPrint('[huanri-perf] $phase: ${sw.elapsedMilliseconds}ms');
  }
}

class _ShardLoadArgs {
  const _ShardLoadArgs({required this.dir, required this.shardNames});

  final String dir;
  final List<String> shardNames;
}

/// 后台 isolate：逐个分片读文件并解析成 StudyCard，一次性返回给主 isolate。
Future<Map<String, List<StudyCard>>> _loadShardsInIsolate(
    _ShardLoadArgs args) async {
  final Map<String, List<StudyCard>> result = <String, List<StudyCard>>{};
  for (final String name in args.shardNames) {
    final File file = File('${args.dir}${Platform.pathSeparator}$name');
    if (!await file.exists()) continue;
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map || decoded['cards'] is! List<Object?>) continue;
      final List<StudyCard> parsed = <StudyCard>[];
      for (final Object? item in decoded['cards'] as List<Object?>) {
        if (item is! Map<String, Object?>) continue;
        parsed.add(StudyCard.fromJson(item));
      }
      result[name] = parsed;
    } catch (_) {
      // 单个分片损坏时跳过，不影响其余资料。
    }
  }
  return result;
}

class _ShardWriteArgs {
  const _ShardWriteArgs(
      {required this.dir, required this.name, required this.cards});

  final String dir;
  final String name;
  final List<Map<String, Object?>> cards;
}

/// 后台 isolate：序列化并原子写出一个分片文件（最多 [HuanriStore.shardSize] 张卡）。
Future<int> _writeShardInIsolate(_ShardWriteArgs args) async {
  final Directory dir = Directory(args.dir);
  await dir.create(recursive: true);
  final File file = File('${dir.path}${Platform.pathSeparator}${args.name}');
  await _writeFileAtomically(file, (IOSink sink) async {
    sink.write('{"cards":[');
    bool first = true;
    for (final Map<String, Object?> card in args.cards) {
      if (!first) sink.write(',');
      first = false;
      sink.write(jsonEncode(card));
    }
    sink.write(']}');
  });
  return args.cards.length;
}

class _ShardDeleteArgs {
  const _ShardDeleteArgs({required this.dir, required this.names});

  final String dir;
  final List<String> names;
}

/// 后台 isolate：批量删除已经清空的分片文件（删 3 万条时会一次剩下上百个）。
Future<int> _deleteShardsInIsolate(_ShardDeleteArgs args) async {
  int deleted = 0;
  for (final String name in args.names) {
    final File file = File('${args.dir}${Platform.pathSeparator}$name');
    try {
      if (await file.exists()) {
        await file.delete();
        deleted++;
      }
    } catch (_) {
      // 删不掉只留下一个空分片文件，下次重写会覆盖它，不影响数据正确性。
    }
  }
  return deleted;
}

/// 先写 `<目标名>.tmp` 再 rename 覆盖：写到一半被杀不会留下 0 字节或半截文件
/// （真机上监控配置曾被写成 0 字节，提醒服务因此读不到任何卡片）。
Future<void> _writeFileAtomically(
    File target, Future<void> Function(IOSink sink) write) async {
  final File tmp = File('${target.path}.tmp');
  final IOSink sink = tmp.openWrite();
  try {
    await write(sink);
    await sink.flush();
  } finally {
    await sink.close();
  }
  await tmp.rename(target.path);
}

class _MigrationArgs {
  const _MigrationArgs({this.raw, this.statePath, required this.cardsDir});

  final String? raw;
  final String? statePath;
  final String cardsDir;
}

/// 在 isolate 里把旧版「一张大 JSON 装全部卡片」迁移成分片文件。
/// 结果写回状态文件；只有非文件分支才把新状态返回给调用方。
Future<String> _migrateLegacyState(_MigrationArgs args) async {
  final String raw = args.raw ?? await File(args.statePath!).readAsString();
  final Object? decoded = jsonDecode(raw);
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('本地数据结构错误');
  }
  final Object? rawCards = decoded['cards'];
  final List<Object?> source =
      rawCards is List<Object?> ? rawCards : const <Object?>[];
  final Directory dir = Directory(args.cardsDir);
  await dir.create(recursive: true);
  final List<String> shards = <String>[];
  for (int start = 0; start < source.length; start += HuanriStore.shardSize) {
    final int end = start + HuanriStore.shardSize < source.length
        ? start + HuanriStore.shardSize
        : source.length;
    final String name =
        'cards-${(shards.length + 1).toString().padLeft(8, '0')}.json';
    await File('${dir.path}${Platform.pathSeparator}$name').writeAsString(
      jsonEncode(<String, Object?>{'cards': source.sublist(start, end)}),
      flush: true,
    );
    shards.add(name);
  }
  final Map<String, Object?> next = <String, Object?>{...decoded};
  next['schemaVersion'] = HuanriStore.currentSchemaVersion;
  next['cardShards'] = shards;
  next['cardCount'] = source.length;
  next['nextShardId'] = shards.length + 1;
  next.remove('cards');
  final String encoded = jsonEncode(next);
  if (args.statePath != null) {
    await File(args.statePath!).writeAsString(encoded, flush: true);
    return '';
  }
  return encoded;
}
