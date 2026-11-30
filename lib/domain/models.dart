import 'package:material_ui/material_ui.dart';

enum StudyCardType { flip, knowledge, task }

enum TriggerType { onOpen, afterMinutes }

enum ContentSource { random, collection, fixed }

enum CloseType { manual, automatic }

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
        StudyCardType.flip => '翻转卡',
        StudyCardType.knowledge => '知识点',
        StudyCardType.task => '轻任务',
      };
}

class StudyRule {
  StudyRule({
    required this.id,
    required this.appName,
    required this.packageName,
    required this.trigger,
    required this.minutes,
    required this.source,
    required this.closeType,
    required this.seconds,
    required this.collectionName,
    this.fixedCardId,
    this.packageNames = const <String>[],
    this.appNames = const <String>[],
    this.triggerNames = const <String>[],
    this.collectionNames = const <String>[],
    this.openCooldownSeconds = 60,
  });

  final int id;

  /// 主目标 App（=packageNames 首个，兼容旧数据与原生服务）。
  final String appName;
  final String packageName;

  /// 全部目标 App 包名 / 显示名。
  final List<String> packageNames;
  final List<String> appNames;

  /// 主触发时机（=triggerNames 首个，兼容旧数据）。
  final TriggerType trigger;
  final int minutes;

  /// 全部触发时机（onOpen / afterMinutes 子集）。
  final List<String> triggerNames;

  final ContentSource source;
  final CloseType closeType;
  final int seconds;

  /// 主卡片集（=collectionNames 首个，兼容旧数据）。
  final String collectionName;

  /// 全部卡片集（source == collection 时生效）。
  final List<String> collectionNames;
  final int? fixedCardId;

  /// 「打开 App 时」同一应用的再次触发冷却（秒），0 表示不限制。
  final int openCooldownSeconds;

  List<String> get effectivePackages =>
      packageNames.isEmpty ? <String>[packageName] : packageNames;
  List<String> get effectiveTriggers =>
      triggerNames.isEmpty ? <String>[trigger.name] : triggerNames;
  List<String> get effectiveCollections =>
      collectionNames.isEmpty ? <String>[collectionName] : collectionNames;

  bool hasTrigger(TriggerType type) => effectiveTriggers.contains(type.name);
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
        'trigger': trigger.name,
        'minutes': minutes,
        'source': source.name,
        'closeType': closeType.name,
        'seconds': seconds,
        'collectionName': collectionName,
        'fixedCardId': fixedCardId,
        'packageNames': effectivePackages,
        'appNames': appNames.isEmpty
            ? effectivePackages
            : appNames,
        'triggerNames': effectiveTriggers,
        'collectionNames': effectiveCollections,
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
      return legacy is String && legacy.isNotEmpty ? <String>[legacy] : const <String>[];
    }

    return StudyRule(
      id: json['id'] as int,
      appName: json['appName'] as String,
      packageName: json['packageName'] as String,
      trigger: TriggerType.values.byName(json['trigger'] as String),
      minutes: json['minutes'] as int,
      source: ContentSource.values.byName(json['source'] as String),
      closeType: CloseType.values.byName(json['closeType'] as String),
      seconds: json['seconds'] as int,
      collectionName: json['collectionName'] as String,
      fixedCardId: json['fixedCardId'] as int?,
      packageNames: readList('packageNames', 'packageName'),
      appNames: readList('appNames', 'appName'),
      triggerNames: readList('triggers', 'trigger'),
      collectionNames: readList('collectionNames', 'collectionName'),
      openCooldownSeconds: (json['openCooldownSeconds'] as int?) ?? 60,
    );
  }

  StudyRule copyWith({
    ContentSource? source,
    String? collectionName,
    List<String>? collectionNames,
    int? fixedCardId,
    bool clearFixedCardId = false,
    int? openCooldownSeconds,
  }) {
    return StudyRule(
      id: id,
      appName: appName,
      packageName: packageName,
      packageNames: packageNames,
      appNames: appNames,
      trigger: trigger,
      triggerNames: triggerNames,
      minutes: minutes,
      source: source ?? this.source,
      closeType: closeType,
      seconds: seconds,
      collectionName: collectionName ?? this.collectionName,
      collectionNames: collectionNames ?? this.collectionNames,
      fixedCardId: clearFixedCardId ? null : fixedCardId ?? this.fixedCardId,
      openCooldownSeconds: openCooldownSeconds ?? this.openCooldownSeconds,
    );
  }

  String get triggerLabel {
    final List<String> parts = <String>[
      if (hasTrigger(TriggerType.onOpen)) '打开时',
      if (hasTrigger(TriggerType.afterMinutes)) '使用满 $minutes 分钟',
    ];
    return parts.isEmpty ? '打开时' : parts.join(' · ');
  }

  String get sourceLabel => switch (source) {
        ContentSource.random => '随机抽取资料库',
        ContentSource.collection => effectiveCollections.join('、'),
        ContentSource.fixed => '固定一张卡片',
      };
  String get closeLabel =>
      closeType == CloseType.manual ? '手动关闭' : '自动 $seconds 秒';
}
