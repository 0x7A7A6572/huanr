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
  });

  final int id;
  final StudyCardType type;
  final String front;
  final String back;
  final String tag;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'type': type.name,
        'front': front,
        'back': back,
        'tag': tag,
      };

  factory StudyCard.fromJson(Map<String, Object?> json) {
    return StudyCard(
      id: json['id'] as int,
      type: StudyCardType.values.byName(json['type'] as String),
      front: json['front'] as String,
      back: json['back'] as String,
      tag: json['tag'] as String,
    );
  }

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
  });

  final int id;
  final String appName;
  final String packageName;
  final TriggerType trigger;
  final int minutes;
  final ContentSource source;
  final CloseType closeType;
  final int seconds;
  final String collectionName;
  final int? fixedCardId;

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
      };

  factory StudyRule.fromJson(Map<String, Object?> json) {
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
    );
  }

  StudyRule copyWith({
    ContentSource? source,
    String? collectionName,
    int? fixedCardId,
    bool clearFixedCardId = false,
  }) {
    return StudyRule(
      id: id,
      appName: appName,
      packageName: packageName,
      trigger: trigger,
      minutes: minutes,
      source: source ?? this.source,
      closeType: closeType,
      seconds: seconds,
      collectionName: collectionName ?? this.collectionName,
      fixedCardId: clearFixedCardId ? null : fixedCardId ?? this.fixedCardId,
    );
  }

  String get triggerLabel =>
      trigger == TriggerType.onOpen ? '打开时' : '使用满 $minutes 分钟';
  String get sourceLabel => switch (source) {
        ContentSource.random => '随机抽取卡片库',
        ContentSource.collection => collectionName,
        ContentSource.fixed => '固定一张卡片',
      };
  String get closeLabel =>
      closeType == CloseType.manual ? '手动关闭' : '自动 $seconds 秒';
}
