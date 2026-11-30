import 'dart:convert';

import 'package:flutter/services.dart';

import '../domain/models.dart';

/// 内置资料包（bundled 在 assets/packs/*.json）。
class ContentPack {
  ContentPack({
    required this.id,
    required this.name,
    required this.description,
    required this.tag,
    required this.source,
    required this.license,
    required this.cards,
  });

  final String id;
  final String name;
  final String description;
  final String tag;
  final String source;
  final String license;
  final List<PackCard> cards;

  int get count => cards.length;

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
  PackCard({required this.type, required this.front, required this.back, required this.tag});

  final StudyCardType type;
  final String front;
  final String back;
  final String tag;
}

class ContentPackLoader {
  static const List<String> packIds = <String>[
    'cet4',
    'cet6',
    'npee',
    'health_tasks',
  ];

  static Future<List<ContentPack>> loadAll() async {
    final List<ContentPack> packs = <ContentPack>[];
    for (final String id in packIds) {
      try {
        final String raw =
            await rootBundle.loadString('assets/packs/$id.json');
        final Object? decoded = jsonDecode(raw);
        if (decoded is! Map<String, Object?>) continue;
        packs.add(_parse(decoded));
      } catch (_) {
        // 单个包损坏不影响其他包
      }
    }
    return packs;
  }

  static ContentPack _parse(Map<String, Object?> json) {
    final Object? rawCards = json['cards'];
    final List<PackCard> cards = <PackCard>[];
    if (rawCards is List<Object?>) {
      for (final Object? item in rawCards) {
        if (item is! Map) continue;
        final Object? type = item['type'];
        final Object? front = item['front'];
        final Object? back = item['back'];
        final Object? tag = item['tag'];
        if (front is! String || front.isEmpty) continue;
        cards.add(PackCard(
          type: StudyCardType.values.firstWhere(
            (StudyCardType value) => value.name == type,
            orElse: () => StudyCardType.flip,
          ),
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
