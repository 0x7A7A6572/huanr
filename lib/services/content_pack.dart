import 'dart:convert';

import 'package:flutter/services.dart';

import '../domain/models.dart';
import 'law_pack.dart';

/// 内置资料包（bundled 在 assets/packs/*.json）。
class ContentPack {
  ContentPack({
    required this.id,
    required this.name,
    required this.description,
    required this.tag,
    required this.source,
    required this.license,
    List<PackCard>? cards,
    this.countOverride,
    this.isLazy = false,
  }) : cards = cards ?? const <PackCard>[];

  final String id;
  final String name;
  final String description;
  final String tag;
  final String source;
  final String license;
  final List<PackCard> cards;

  /// 大包的市场页只读元信息，卡片在详情页按需分块加载。
  final bool isLazy;

  /// 大包的卡片不在内存里，用元信息里的数量展示。
  final int? countOverride;

  int get count => countOverride ?? cards.length;

  /// 前几个字母段分组，供分批导入使用。
  static const List<String> letterGroups = <String>[
    'A-C',
    'D-G',
    'H-L',
    'M-P',
    'Q-T',
    'U-Z',
  ];

  static List<String> groupOf(String word) {
    final String first = word.isEmpty ? '' : word[0].toUpperCase();
    for (final String group in letterGroups) {
      final List<String> bounds = group.split('-');
      if (first.compareTo(bounds[0]) >= 0 && first.compareTo(bounds[1]) <= 0) {
        return <String>[group];
      }
    }
    return const <String>['其他'];
  }
}

class PackCard {
  PackCard({required this.front, required this.back, required this.tag});

  final String front;

  /// 旧资料包 JSON 里的 back 字段，仅作兼容输入，导入时包进答案区，不落盘旧字段。
  final String back;
  final String tag;

  /// 迁移到新卡片格式后的正文（含答案区）。
  String get content => composeAnswerContent(front, answer: back);
}

class ContentPackLoader {
  static const List<String> packIds = <String>[
    'cet4',
    'cet6',
    'npee',
  ];

  static Future<List<ContentPack>> loadAll() async {
    final List<ContentPack> packs = <ContentPack>[];
    for (final String id in packIds) {
      try {
        final String raw = await rootBundle.loadString('assets/packs/$id.json');
        final Object? decoded = jsonDecode(raw);
        if (decoded is! Map<String, Object?>) continue;
        packs.add(_parse(decoded));
      } catch (_) {
        // 单个包损坏不影响其他包
      }
    }
    // 全量法律包很大，只在市场里展示元信息，进入详情后再分块读取。
    try {
      final LawPackMeta meta = await LawPackLoader.loadMeta();
      packs.add(ContentPack(
        id: meta.id,
        name: meta.name,
        description: meta.description,
        tag: meta.tag,
        source: meta.source,
        license: meta.license,
        cards: const <PackCard>[],
        countOverride: meta.count,
        isLazy: true,
      ));
    } catch (_) {
      // 缺少法律包资源时不影响其他内置包
    }
    return packs;
  }

  static ContentPack _parse(Map<String, Object?> json) {
    final Object? rawCards = json['cards'];
    final List<PackCard> cards = <PackCard>[];
    if (rawCards is List<Object?>) {
      for (final Object? item in rawCards) {
        if (item is! Map) continue;
        // 旧资料包里的 type 字段（flip/knowledge/task）直接忽略。
        final Object? front = item['front'];
        final Object? back = item['back'];
        final Object? tag = item['tag'];
        if (front is! String || front.isEmpty) continue;
        cards.add(PackCard(
          front: front,
          back: back is String ? back : '',
          tag: tag is String ? tag : '未分类',
        ));
      }
    }
    return ContentPack(
      id: json['id'] as String? ?? 'unknown',
      name: json['name'] as String? ?? '未命名资料包',
      description: json['description'] as String? ?? '',
      tag: json['tag'] as String? ?? '未分类',
      source: json['source'] as String? ?? '',
      license: json['license'] as String? ?? '',
      cards: cards,
    );
  }
}
