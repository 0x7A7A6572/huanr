import 'package:material_ui/material_ui.dart';

/// 答案区围栏语法：`::: answer` 开头、`:::` 结尾，可在一张卡里出现多次。
const String answerFenceOpen = '::: answer';
const String answerFenceClose = ':::';

final RegExp _answerOpenPattern =
    RegExp(r'^\s*:::\s*answer\b', caseSensitive: false);

/// 正文里是否包含答案区。
bool hasAnswerBlocks(String source) => source
    .split(RegExp(r'\r?\n'))
    .any((String line) => _answerOpenPattern.hasMatch(line));

/// 把一段答案内容包成标准答案区块。
String buildAnswerBlock(String content) {
  final String body = content.trim();
  return body.isEmpty
      ? '$answerFenceOpen\n$answerFenceClose'
      : '$answerFenceOpen\n$body\n$answerFenceClose';
}

/// 新卡片格式的组装入口：正文保持原样，答案写进 `::: answer ... :::` 围栏。
/// 已经带答案区的正文不会重复追加。
String composeAnswerContent(String content, {String answer = ''}) {
  final String body = answer.trim();
  if (body.isEmpty) return content;
  if (hasAnswerBlocks(content)) return content;
  final String block = buildAnswerBlock(body);
  final String main = content.trimRight();
  if (main.trim().isEmpty) return block;
  return '$main\n\n$block';
}

/// 卡片去重键：去掉 `::: answer ... :::` 答案区后的正文（忽略大小写与首尾空白）。
/// 资料库里的正文可能带答案区，导入去重时统一按这个键比较。
String cardDedupeKey(String source) =>
    stripAnswerBlocks(source).trim().toLowerCase();

/// 去掉正文里的答案区（用于列表摘要、分享题目、原生弹幕/通知预览等）。
String stripAnswerBlocks(String source) {
  final List<String> lines = source.replaceAll('\r\n', '\n').split('\n');
  final List<String> out = <String>[];
  bool inAnswer = false;
  for (final String line in lines) {
    final String trimmed = line.trim();
    if (!inAnswer && _answerOpenPattern.hasMatch(trimmed)) {
      inAnswer = true;
      continue;
    }
    if (inAnswer && trimmed == answerFenceClose) {
      inAnswer = false;
      continue;
    }
    if (!inAnswer) out.add(line);
  }
  return out.join('\n').trim();
}

/// 提取正文里所有答案区的内容（用于分享答案）。
String extractAnswerBlocksText(String source) {
  final List<String> lines = source.replaceAll('\r\n', '\n').split('\n');
  final List<String> blocks = <String>[];
  final List<String> current = <String>[];
  bool inAnswer = false;
  for (final String line in lines) {
    final String trimmed = line.trim();
    if (!inAnswer && _answerOpenPattern.hasMatch(trimmed)) {
      inAnswer = true;
      current.clear();
      continue;
    }
    if (inAnswer && trimmed == answerFenceClose) {
      inAnswer = false;
      final String text = current.join('\n').trim();
      if (text.isNotEmpty) blocks.add(text);
      current.clear();
      continue;
    }
    if (inAnswer) current.add(line);
  }
  if (inAnswer) {
    final String text = current.join('\n').trim();
    if (text.isNotEmpty) blocks.add(text);
  }
  return blocks.join('\n\n');
}

/// 触发模式：每一种都是「吸引注意力 + 弹学习卡」的一种形式。
enum TriggerType {
  /// 开屏广告：打开目标 App 时立刻弹出悬浮卡
  onOpen,

  /// 插屏广告：累计使用达到时长后插播一条
  afterMinutes,

  /// 通知栏广告：投放一条诱饵通知，点击打开资料
  notification,

  /// 悬浮广告（占位）：目标 App 内随机飘出悬浮红包，点击打开资料
  floating,

  /// 全屏广告（占位）：用太久就锁定，学够一定的量才能继续用
  revive,

  /// 弹幕广告：目标 App 内飘过一条条知识弹幕
  danmaku,
}

extension TriggerTypeMeta on TriggerType {
  String get label => switch (this) {
        TriggerType.onOpen => '开屏广告',
        TriggerType.afterMinutes => '插屏广告',
        TriggerType.notification => '通知栏广告',
        TriggerType.floating => '悬浮广告',
        TriggerType.revive => '全屏广告',
        TriggerType.danmaku => '弹幕广告',
      };

  String get description => switch (this) {
        TriggerType.onOpen => '一进目标 App，就像被开屏广告拦住',
        TriggerType.afterMinutes => '用了一阵子，插播一条广告',
        TriggerType.notification => '发一条勾人的通知，点击打开资料',
        TriggerType.floating => '目标 App 内随机飘出悬浮红包，点击打开资料',
        TriggerType.revive => '用太久就锁定，学够一定量才能继续用',
        TriggerType.danmaku => '像弹幕一样从屏幕飘过一条条知识',
      };

  IconData get icon => switch (this) {
        TriggerType.onOpen => Icons.open_in_new_rounded,
        TriggerType.afterMinutes => Icons.timer_outlined,
        TriggerType.notification => Icons.notifications_active_outlined,
        TriggerType.floating => Icons.redeem_rounded,
        TriggerType.revive => Icons.lock_clock_rounded,
        TriggerType.danmaku => Icons.subtitles_rounded,
      };

  /// 是否已实现；false 时在界面上展示为「开发中」占位。
  bool get available => switch (this) {
        TriggerType.onOpen ||
        TriggerType.afterMinutes ||
        TriggerType.notification ||
        TriggerType.floating ||
        TriggerType.revive ||
        TriggerType.danmaku =>
          true,
      };

  /// 该模式是否提供「关闭方式」配置。
  ///
  /// 弹幕没有关闭交互；悬浮红包是常驻气泡（可收起/拖拽），都不属于「广告展示页关闭」。
  bool get supportsCloseMethod => switch (this) {
        TriggerType.onOpen ||
        TriggerType.afterMinutes ||
        TriggerType.revive =>
          true,
        TriggerType.notification ||
        TriggerType.floating ||
        TriggerType.danmaku => false,
      };

  /// 该模式默认配置。
  ///
  /// 关闭方式（closeMethod / closeSeconds）只在 [supportsCloseMethod] 的模式上
  /// 按需写入 mode.config，不放进默认值，方便识别旧数据并做迁移。
  Map<String, Object?> get defaultConfig => switch (this) {
        TriggerType.onOpen => <String, Object?>{
            'cooldownSeconds': 60,
            'blurBody': false,
          },
        TriggerType.afterMinutes => <String, Object?>{
            'minutes': 30,
            'cooldownSeconds': 1800,
            'usageStyle': 'cumulative',
            'blurBody': false,
          },
        TriggerType.notification => <String, Object?>{
            'delayMinSeconds': 60,
            'delayMaxSeconds': 300,
            'intervalMinutes': 20,
            'dailyLimit': 8,
          },
        TriggerType.floating => <String, Object?>{
            'delayMinSeconds': 60,
            'delayMaxSeconds': 300,
            'intervalMinutes': 20,
            'dailyLimit': 8,
            // 收起态外观：green 绿色气泡 / pill 余额胶囊 / orangeRound 橙色计时球 / random 全部随机
            'bubbleStyle': 'green',
          },
        TriggerType.revive => <String, Object?>{
            'minutes': 60,
            'cooldownSeconds': 1800,
            'usageStyle': 'continuous',
            'blurBody': false,
          },
        TriggerType.danmaku => <String, Object?>{
            'delayMinSeconds': 30,
            'delayMaxSeconds': 120,
            'intervalMinutes': 10,
            'dailyLimit': 12,
            'count': 1,
            'opacity': 80,
            'fontSize': 18,
            'speed': 2,
            'position': 'bottom',
          },
      };
}

enum ContentSource { random, collection, fixed }

/// 广告展示层的关闭方式（按模式配置，不是全局开关）。
enum CloseMethod {
  /// 手动关闭：关闭按钮立即可用。
  manual,

  /// 倒计时结束自动关闭。
  automatic,

  /// 倒计时结束手动关闭：倒计时结束前关闭按钮不可用，结束后可手动关。
  countdownManual,
}

extension CloseMethodMeta on CloseMethod {
  String get label => switch (this) {
        CloseMethod.manual => '手动关闭',
        CloseMethod.automatic => '倒计时结束自动关闭',
        CloseMethod.countdownManual => '倒计时结束手动关闭',
      };

  String get shortLabel => switch (this) {
        CloseMethod.manual => '手动关闭',
        CloseMethod.automatic => '自动关闭',
        CloseMethod.countdownManual => '倒计时后手动关闭',
      };
}

/// 一个触发模式 + 它自己的配置（配置跟着模式走，不是全局）。
class RuleMode {
  RuleMode({required this.type, Map<String, Object?>? config})
      : config = <String, Object?>{
          ...type.defaultConfig,
          ...?config,
        };

  final TriggerType type;
  final Map<String, Object?> config;

  int intOf(String key, int fallback) {
    final Object? value = config[key];
    return value is int ? value : fallback;
  }

  int get cooldownSeconds => intOf('cooldownSeconds', 60);
  int get minutes => intOf('minutes', 30);

  /// 是否开启正文模糊处理：除标题外的正文全部模糊，点击才展示（一视同仁）。
  bool get blurBody => config['blurBody'] == true;

  /// 该模式的关闭方式；旧数据由 [StudyRule.fromJson] 迁移补齐。
  CloseMethod get closeMethod {
    if (!type.supportsCloseMethod) return CloseMethod.manual;
    final Object? raw = config['closeMethod'];
    if (raw is String) {
      for (final CloseMethod value in CloseMethod.values) {
        if (value.name == raw) return value;
      }
    }
    return switch (type) {
      TriggerType.onOpen => CloseMethod.automatic,
      TriggerType.revive => CloseMethod.countdownManual,
      _ => CloseMethod.manual,
    };
  }

  /// 关闭倒计时秒数；旧数据回退到 skipSeconds / lockSeconds。
  int get closeSeconds {
    final Object? raw = config['closeSeconds'];
    if (raw is int && raw > 0) return raw;
    final int fallback = switch (type) {
      TriggerType.onOpen => (config['skipSeconds'] as int?) ?? 5,
      TriggerType.revive => (config['lockSeconds'] as int?) ?? 15,
      _ => 15,
    };
    return fallback > 0 ? fallback : 15;
  }

  /// 模式卡片上的一行关闭摘要，例如「倒计时 5 秒后可手动关闭」。
  String get closeSummary => switch (closeMethod) {
        CloseMethod.manual => '手动关闭',
        CloseMethod.automatic => '倒计时 $closeSeconds 秒后自动关闭',
        CloseMethod.countdownManual => '倒计时 $closeSeconds 秒后可手动关闭',
      };

  /// 规则列表 pill 用的短标签。
  String get closeShortLabel => switch (closeMethod) {
        CloseMethod.manual => '手动关闭',
        CloseMethod.automatic => '自动 $closeSeconds 秒',
        CloseMethod.countdownManual => '倒计时 $closeSeconds 秒',
      };

  RuleMode withConfig(Map<String, Object?> next) =>
      RuleMode(type: type, config: next);

  RuleMode copyWith({int? cooldownSeconds, int? minutes}) {
    final Map<String, Object?> next = <String, Object?>{...config};
    if (cooldownSeconds != null) next['cooldownSeconds'] = cooldownSeconds;
    if (minutes != null) next['minutes'] = minutes;
    return RuleMode(type: type, config: next);
  }

  Map<String, Object?> toJson() {
    final Map<String, Object?> out = <String, Object?>{...config};
    if (type.supportsCloseMethod) {
      // 落盘时把关闭方式写成该模式自己的配置，兼容旧版全局字段迁移。
      out['closeMethod'] = closeMethod.name;
      out['closeSeconds'] = closeSeconds;
      out.remove('skipSeconds');
      out.remove('lockSeconds');
    }
    return <String, Object?>{
      'type': type.name,
      'config': out,
    };
  }

  factory RuleMode.fromJson(Map<String, Object?> json) {
    final Object? rawType = json['type'];
    final TriggerType type = TriggerType.values.firstWhere(
      (TriggerType value) => value.name == rawType,
      orElse: () => TriggerType.onOpen,
    );
    final Object? rawConfig = json['config'];
    final Map<String, Object?> config = rawConfig is Map
        ? rawConfig.map((Object? key, Object? value) =>
            MapEntry<String, Object?>('$key', value))
        : <String, Object?>{};
    // 清理已移除的「还原答案区」配置残留；旧数据里的答案区不再是独立开关。
    config.remove('restoreAnswerArea');
    // 通知模式不需要关闭方式，读取时一并按通知处理。
    if (!type.supportsCloseMethod) {
      config.remove('closeMethod');
      config.remove('closeSeconds');
    }
    return RuleMode(type: type, config: config);
  }
}

/// 一张学习资料：正文是 Markdown 源文（可包含多个 `::: answer ... :::` 答案区），
/// 没有「知识类型」区分；历史数据由导入入口适配成此单一模型。
class StudyCard {
  StudyCard({
    required this.id,
    required this.content,
    this.tag = '',
    this.hits = 0,
  });

  final int id;

  /// 正文 Markdown 源文（答案区用 `::: answer ... :::` 围栏表示）。
  final String content;
  final String tag;

  /// 「砍一刀」进度：累计记住次数，达到掌握所需次数即视为已掌握。
  final int hits;

  /// 掌握一张卡需要累计记住的次数。
  static const int masteryHits = 3;

  bool get mastered => hits >= masteryHits;

  bool get hasAnswers => hasAnswerBlocks(content);

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'content': content,
        'tag': tag,
        'hits': hits,
      };

  /// 只读取当前正文格式；历史字段只在迁移适配器读取。
  factory StudyCard.fromJson(Map<String, Object?> json) {
    final Object? rawId = json['id'];
    final int id =
        rawId is num ? rawId.toInt() : int.tryParse('${rawId ?? ''}') ?? 0;
    final Object? rawContent = json['content'];
    final Object? rawTag = json['tag'];
    final Object? rawHits = json['hits'];
    return StudyCard(
      id: id,
      content: rawContent is String ? rawContent : '',
      tag: rawTag is String ? rawTag : '',
      hits: rawHits is num ? rawHits.toInt() : 0,
    );
  }

  StudyCard copyWith({int? hits}) => StudyCard(
        id: id,
        content: content,
        tag: tag,
        hits: hits ?? this.hits,
      );
}

/// 短视频式刷题里的「评论」= 本地笔记：只存本机，跟着卡片走。
class CardNote {
  CardNote({
    required this.id,
    required this.cardId,
    required this.text,
    required this.createdAt,
  });

  final int id;
  final int cardId;
  final String text;
  final DateTime createdAt;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'cardId': cardId,
        'text': text,
        'createdAt': createdAt.toIso8601String(),
      };

  factory CardNote.fromJson(Map<String, Object?> json) {
    final Object? rawText = json['text'];
    final Object? rawCreatedAt = json['createdAt'];
    return CardNote(
      id: json['id'] as int,
      cardId: json['cardId'] as int,
      text: rawText is String ? rawText : '',
      createdAt:
          DateTime.tryParse(rawCreatedAt is String ? rawCreatedAt : '') ??
              DateTime.now(),
    );
  }
}

class StudyRule {
  StudyRule({
    required this.id,
    required this.appName,
    required this.packageName,
    required List<RuleMode> modes,
    required this.source,
    required this.collectionName,
    this.fixedCardId,
    this.packageNames = const <String>[],
    this.appNames = const <String>[],
    this.collectionNames = const <String>[],
  }) : modes = List<RuleMode>.unmodifiable(modes);

  final int id;

  /// 主目标 App（=packageNames 首个，兼容旧数据与原生服务）。
  final String appName;
  final String packageName;

  /// 全部目标 App 包名 / 显示名。
  final List<String> packageNames;
  final List<String> appNames;

  /// 全部触发模式，每个模式自带配置（含各自关闭方式）。
  final List<RuleMode> modes;

  final ContentSource source;

  /// 主卡片集（=collectionNames 首个，兼容旧数据）。
  final String collectionName;

  /// 全部卡片集（source == collection 时生效）。
  final List<String> collectionNames;
  final int? fixedCardId;

  RuleMode? modeOf(TriggerType type) {
    for (final RuleMode mode in modes) {
      if (mode.type == type) return mode;
    }
    return null;
  }

  bool hasMode(TriggerType type) => modeOf(type) != null;

  /// 兼容旧接口（原生 JSON / 旧 UI 引用）。
  bool hasTrigger(TriggerType type) => hasMode(type);

  List<String> get effectiveTriggers =>
      modes.map((RuleMode mode) => mode.type.name).toList(growable: false);

  /// 使用时长模式的分钟数（供旧代码与文案使用）。
  int get minutes => modeOf(TriggerType.afterMinutes)?.minutes ?? 30;

  /// 「打开 App 时」模式的冷却秒数。
  int get openCooldownSeconds =>
      modeOf(TriggerType.onOpen)?.cooldownSeconds ?? 60;

  List<String> get effectivePackages =>
      packageNames.isEmpty ? <String>[packageName] : packageNames;
  List<String> get effectiveCollections =>
      collectionNames.isEmpty ? <String>[collectionName] : collectionNames;

  bool matchesPackage(String pkg) => effectivePackages.contains(pkg);
  bool matchesTag(String tag) {
    if (tag.isEmpty) return false;
    return effectiveCollections
        .any((String name) => name.contains(tag) || tag.contains(name));
  }

  IconData get appIcon => iconForPackage(packageName);

  static IconData iconForPackage(String packageName) => switch (packageName) {
        'com.ss.android.ugc.aweme' => Icons.music_note_rounded,
        'tv.danmaku.bili' => Icons.smart_display_rounded,
        'com.xingin.xhs' => Icons.auto_stories_rounded,
        'com.sina.weibo' => Icons.public_rounded,
        'com.zhihu.android' => Icons.forum_outlined,
        _ => Icons.apps_rounded,
      };

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'appName': appName,
        'packageName': packageName,
        'modes': modes.map((RuleMode mode) => mode.toJson()).toList(),
        'source': source.name,
        'collectionName': collectionName,
        'fixedCardId': fixedCardId,
        'packageNames': effectivePackages,
        'appNames': appNames.isEmpty ? effectivePackages : appNames,
        'collectionNames': effectiveCollections,
        // 兼容旧版原生读取的扁平字段
        'trigger':
            modes.isEmpty ? TriggerType.onOpen.name : modes.first.type.name,
        'minutes': minutes,
        'openCooldownSeconds': openCooldownSeconds,
      };

  factory StudyRule.fromJson(Map<String, Object?> json) {
    List<String> readList(String key, String legacyKey) {
      final Object? raw = json[key];
      if (raw is List<Object?>) {
        final List<String> values = raw
            .whereType<String>()
            .where((String value) => value.isNotEmpty)
            .toList();
        if (values.isNotEmpty) return values;
      }
      final Object? legacy = json[legacyKey];
      return legacy is String && legacy.isNotEmpty
          ? <String>[legacy]
          : const <String>[];
    }

    final List<RuleMode> modes = <RuleMode>[];
    final Object? rawModes = json['modes'];
    if (rawModes is List<Object?> && rawModes.isNotEmpty) {
      for (final Object? item in rawModes) {
        if (item is Map) {
          modes.add(RuleMode.fromJson(item.map((Object? key, Object? value) =>
              MapEntry<String, Object?>('$key', value))));
        }
      }
    }
    if (modes.isEmpty) {
      // 旧数据迁移：triggers / trigger + 扁平配置 → modes
      final List<String> legacyTriggers = readList('triggers', 'trigger');
      final int legacyMinutes = (json['minutes'] as int?) ?? 30;
      final int legacyCooldown = (json['openCooldownSeconds'] as int?) ?? 60;
      final List<String> effective = legacyTriggers.isEmpty
          ? <String>[TriggerType.onOpen.name]
          : legacyTriggers;
      for (final String code in effective) {
        final TriggerType type = TriggerType.values.firstWhere(
          (TriggerType value) => value.name == code,
          orElse: () => TriggerType.onOpen,
        );
        modes.add(RuleMode(
          type: type,
          config: type == TriggerType.afterMinutes
              ? <String, Object?>{
                  'minutes': legacyMinutes,
                  'cooldownSeconds': 0,
                }
              : <String, Object?>{'cooldownSeconds': legacyCooldown},
        ));
      }
    }

    // 旧版全局关闭方式（closeType / seconds）迁入各模式的配置。
    final String legacyClose =
        json['closeType'] is String ? json['closeType'] as String : 'manual';
    final int legacySecondsRaw =
        json['seconds'] is int ? json['seconds'] as int : 15;
    final int legacySeconds = legacySecondsRaw > 0 ? legacySecondsRaw : 15;
    final List<RuleMode> migratedModes = modes.map<RuleMode>((RuleMode mode) {
      if (!mode.type.supportsCloseMethod ||
          mode.config.containsKey('closeMethod')) {
        return mode;
      }
      String method;
      int secs;
      switch (mode.type) {
        case TriggerType.onOpen:
          final Object? skip = mode.config['skipSeconds'] ?? json['skipSeconds'];
          final int skipSeconds = skip is int ? skip : 5;
          if (!json.containsKey('closeType') && skip == null && !json.containsKey('skipSeconds')) {
            method = CloseMethod.automatic.name;
            secs = mode.closeSeconds;
          } else if (legacyClose == 'automatic') {
            method = CloseMethod.automatic.name;
            secs = legacySeconds;
          } else if (skipSeconds <= 0) {
            method = CloseMethod.manual.name;
            secs = legacySeconds;
          } else {
            method = CloseMethod.countdownManual.name;
            secs = skipSeconds;
          }
        case TriggerType.revive:
          final Object? lock = mode.config['lockSeconds'];
          final int lockSeconds = lock is int ? lock : 15;
          if (legacyClose == 'automatic') {
            method = CloseMethod.automatic.name;
            secs = legacySeconds;
          } else if (lockSeconds <= 0) {
            method = CloseMethod.manual.name;
            secs = legacySeconds;
          } else {
            method = CloseMethod.countdownManual.name;
            secs = lockSeconds;
          }
        case TriggerType.notification:
          // 通知不需要关闭方式，不写入任何关闭配置。
          return mode;
        case TriggerType.afterMinutes ||
              TriggerType.floating ||
              TriggerType.danmaku:
          method = legacyClose == 'automatic'
              ? CloseMethod.automatic.name
              : CloseMethod.manual.name;
          secs = legacySeconds;
      }
      return mode.withConfig(<String, Object?>{
        ...mode.config,
        'closeMethod': method,
        'closeSeconds': secs,
      });
    }).toList(growable: false);

    return StudyRule(
      id: json['id'] as int,
      appName: json['appName'] as String,
      packageName: json['packageName'] as String,
      modes: migratedModes,
      source: ContentSource.values.byName(json['source'] as String),
      collectionName: json['collectionName'] as String,
      fixedCardId: json['fixedCardId'] as int?,
      packageNames: readList('packageNames', 'packageName'),
      appNames: readList('appNames', 'appName'),
      collectionNames: readList('collectionNames', 'collectionName'),
    );
  }

  StudyRule copyWith({
    ContentSource? source,
    String? collectionName,
    List<String>? collectionNames,
    int? fixedCardId,
    bool clearFixedCardId = false,
  }) {
    return StudyRule(
      id: id,
      appName: appName,
      packageName: packageName,
      packageNames: packageNames,
      appNames: appNames,
      modes: modes,
      source: source ?? this.source,
      collectionName: collectionName ?? this.collectionName,
      collectionNames: collectionNames ?? this.collectionNames,
      fixedCardId: clearFixedCardId ? null : fixedCardId ?? this.fixedCardId,
    );
  }

  String get triggerLabel {
    if (modes.isEmpty) return '开屏广告';
    return modes
        .map((RuleMode mode) => mode.type == TriggerType.afterMinutes
            ? '${mode.type.label} ${mode.minutes} 分钟'
            : mode.type.label)
        .join(' · ');
  }

  String get sourceLabel => switch (source) {
        ContentSource.random => '随机抽取资料库',
        ContentSource.collection => effectiveCollections.join('、'),
        ContentSource.fixed => '固定一张卡片',
      };

  /// 各适用模式关闭方式的汇总标签。
  String get closeLabel {
    final List<String> labels = <String>[];
    for (final RuleMode mode in modes) {
      if (!mode.type.supportsCloseMethod) continue;
      final String label = mode.closeShortLabel;
      if (!labels.contains(label)) labels.add(label);
    }
    if (labels.isEmpty) return '手动关闭';
    if (labels.length > 2) return '按模式关闭';
    return labels.join(' / ');
  }
}
