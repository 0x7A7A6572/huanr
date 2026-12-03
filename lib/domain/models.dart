import 'package:material_ui/material_ui.dart';

enum StudyCardType { flip, knowledge, task }

/// 触发模式：每一种都是「吸引注意力 + 弹学习卡」的一种形式。
enum TriggerType {
  /// 开屏广告：打开目标 App 时立刻弹出悬浮卡
  onOpen,

  /// 中场广告：累计使用达到时长后插播一条
  afterMinutes,

  /// 通知栏广告：投放一条诱饵通知，点击打开资料
  notification,

  /// 悬浮广告（占位）：目标 App 内随机飘出悬浮红包，点击打开资料
  floating,

  /// 看广告复活（占位）：用太久就锁定，学够一定的量才能继续用
  revive,

  /// 弹幕广告：目标 App 内飘过一条条知识弹幕
  danmaku,
}

extension TriggerTypeMeta on TriggerType {
  String get label => switch (this) {
        TriggerType.onOpen => '开屏广告',
        TriggerType.afterMinutes => '中场广告',
        TriggerType.notification => '通知栏广告',
        TriggerType.floating => '悬浮广告',
        TriggerType.revive => '看广告复活',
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

  /// 该模式默认配置。
  Map<String, Object?> get defaultConfig =>
      switch (this) {
        TriggerType.onOpen => <String, Object?>{
            'cooldownSeconds': 60,
            'skipSeconds': 5,
          },
        TriggerType.afterMinutes => <String, Object?>{
            'minutes': 30,
            'cooldownSeconds': 1800,
            'usageStyle': 'cumulative',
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
          },
        TriggerType.revive => <String, Object?>{
            'minutes': 60,
            'lockSeconds': 15,
            'cooldownSeconds': 1800,
            'usageStyle': 'continuous',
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

enum CloseType { manual, automatic }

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

  RuleMode withConfig(Map<String, Object?> next) =>
      RuleMode(type: type, config: next);

  RuleMode copyWith({int? cooldownSeconds, int? minutes}) {
    final Map<String, Object?> next = <String, Object?>{...config};
    if (cooldownSeconds != null) next['cooldownSeconds'] = cooldownSeconds;
    if (minutes != null) next['minutes'] = minutes;
    return RuleMode(type: type, config: next);
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'type': type.name,
        'config': config,
      };

  factory RuleMode.fromJson(Map<String, Object?> json) {
    final Object? rawType = json['type'];
    final TriggerType type = TriggerType.values.firstWhere(
      (TriggerType value) => value.name == rawType,
      orElse: () => TriggerType.onOpen,
    );
    final Object? rawConfig = json['config'];
    return RuleMode(
      type: type,
      config: rawConfig is Map
          ? rawConfig.map((Object? key, Object? value) =>
              MapEntry<String, Object?>('$key', value))
          : null,
    );
  }
}

class StudyCard {
  StudyCard({
    required this.id,
    required this.type,
    required this.front,
    this.back = '',
    this.tag = '',
    this.hits = 0,
  });

  final int id;
  final StudyCardType type;
  final String front;
  final String back;
  final String tag;

  /// 「砍一刀」进度：累计记住次数，达到掌握所需次数即视为已掌握。
  final int hits;

  /// 掌握一张卡需要累计记住的次数。
  static const int masteryHits = 3;

  bool get mastered => hits >= masteryHits;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'type': type.name,
        'front': front,
        'back': back,
        'tag': tag,
        'hits': hits,
      };

  factory StudyCard.fromJson(Map<String, Object?> json) {
    return StudyCard(
      id: json['id'] as int,
      type: StudyCardType.values.byName(json['type'] as String),
      front: json['front'] as String,
      back: json['back'] as String,
      tag: json['tag'] as String,
      hits: (json['hits'] as int?) ?? 0,
    );
  }

  StudyCard copyWith({int? hits}) => StudyCard(
        id: id,
        type: type,
        front: front,
        back: back,
        tag: tag,
        hits: hits ?? this.hits,
      );

  String get typeLabel => switch (type) {
        StudyCardType.flip => '回忆卡',
        StudyCardType.knowledge => '知识点',
        StudyCardType.task => '轻任务',
      };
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
      createdAt: DateTime.tryParse(rawCreatedAt is String ? rawCreatedAt : '') ??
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
    required this.closeType,
    required this.seconds,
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

  /// 全部触发模式，每个模式自带配置。
  final List<RuleMode> modes;

  final ContentSource source;
  final CloseType closeType;
  final int seconds;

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
        'closeType': closeType.name,
        'seconds': seconds,
        'collectionName': collectionName,
        'fixedCardId': fixedCardId,
        'packageNames': effectivePackages,
        'appNames': appNames.isEmpty ? effectivePackages : appNames,
        'collectionNames': effectiveCollections,
        // 兼容旧版原生读取的扁平字段
        'trigger': modes.isEmpty ? TriggerType.onOpen.name : modes.first.type.name,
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
          modes.add(RuleMode.fromJson(item.map(
              (Object? key, Object? value) => MapEntry<String, Object?>('$key', value))));
        }
      }
    }
    if (modes.isEmpty) {
      // 旧数据迁移：triggers / trigger + 扁平配置 → modes
      final List<String> legacyTriggers = readList('triggers', 'trigger');
      final int legacyMinutes = (json['minutes'] as int?) ?? 30;
      final int legacyCooldown = (json['openCooldownSeconds'] as int?) ?? 60;
      final List<String> effective =
          legacyTriggers.isEmpty ? <String>[TriggerType.onOpen.name] : legacyTriggers;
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

    return StudyRule(
      id: json['id'] as int,
      appName: json['appName'] as String,
      packageName: json['packageName'] as String,
      modes: modes,
      source: ContentSource.values.byName(json['source'] as String),
      closeType: CloseType.values.byName(json['closeType'] as String),
      seconds: json['seconds'] as int,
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
      closeType: closeType,
      seconds: seconds,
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
  String get closeLabel =>
      closeType == CloseType.manual ? '手动关闭' : '自动 $seconds 秒';
}
