import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

/// 中国法律法规全量资料包的元信息（assets/law_pack/china_laws_meta.json）。
class LawPackMeta {
  const LawPackMeta({
    required this.id,
    required this.name,
    required this.description,
    required this.tag,
    required this.source,
    required this.license,
    required this.count,
    required this.chunkCount,
    required this.categories,
  });

  final String id;
  final String name;
  final String description;
  final String tag;
  final String source;
  final String license;
  final int count;
  final int chunkCount;
  final List<String> categories;

  factory LawPackMeta.fromJson(Object? value) {
    if (value is! Map<String, Object?>) {
      throw const FormatException('法律资料包元信息格式错误');
    }
    final Object? rawCount = value['count'];
    final Object? rawChunks = value['chunkCount'];
    final Object? rawCategories = value['categories'];
    final List<String> categories = rawCategories is List<Object?>
        ? rawCategories.whereType<String>().toList(growable: false)
        : const <String>[];
    if (rawCount is! int || rawChunks is! int || rawChunks < 1) {
      throw const FormatException('法律资料包元信息缺少必要字段');
    }
    return LawPackMeta(
      id: value['id'] as String? ?? 'china_laws',
      name: value['name'] as String? ?? '中国法律法规（全量）',
      description: value['description'] as String? ?? '',
      tag: value['tag'] as String? ?? '法律法规',
      source: value['source'] as String? ?? '',
      license: value['license'] as String? ?? '',
      count: rawCount,
      chunkCount: rawChunks,
      categories: categories,
    );
  }
}

/// 一张法律卡片：一个 Markdown 文件对应一张，content 为 `# 标题 + 正文`。
class LawCard {
  const LawCard({required this.category, required this.content});

  final String category;
  final String content;
}

/// 从 assets 里的 gzip 分块读取全量法律资料包。
///
/// 每个分块独立解压后立刻释放，避免一次把 500 MB 原文全部读进内存。
/// 二进制格式：`[4B 卡片数][2B 分类索引][4B UTF-8 长度][正文] ...`，小端序。
class LawPackLoader {
  static const String metaAsset = 'assets/law_pack/china_laws_meta.json';
  static const String _chunkPrefix = 'assets/law_pack/chunk_';
  static const String _chunkSuffix = '.bin.gz';

  static LawPackMeta? _cachedMeta;

  static Future<LawPackMeta> loadMeta() async {
    final LawPackMeta? cached = _cachedMeta;
    if (cached != null) return cached;
    final String raw = await rootBundle.loadString(metaAsset);
    final LawPackMeta meta = LawPackMeta.fromJson(jsonDecode(raw));
    _cachedMeta = meta;
    return meta;
  }

  static Future<List<LawCard>> loadChunk(int index) async {
    final String name = index.toString().padLeft(2, '0');
    final ByteData data =
        await rootBundle.load('$_chunkPrefix$name$_chunkSuffix');
    final Uint8List compressed = Uint8List.view(
      data.buffer,
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final Uint8List raw = Uint8List.fromList(gzip.decode(compressed));
    final ByteData view =
        ByteData.view(raw.buffer, raw.offsetInBytes, raw.lengthInBytes);
    final LawPackMeta meta = await loadMeta();
    final List<LawCard> cards = <LawCard>[];
    if (raw.lengthInBytes < 4) return cards;
    int offset = 0;
    final int count = view.getUint32(offset, Endian.little);
    offset += 4;
    for (int i = 0; i < count; i++) {
      if (offset + 6 > raw.lengthInBytes) break;
      final int categoryIndex = view.getUint16(offset, Endian.little);
      offset += 2;
      final int length = view.getUint32(offset, Endian.little);
      offset += 4;
      if (length < 0 || offset + length > raw.lengthInBytes) break;
      final String content = utf8.decode(
        raw.sublist(offset, offset + length),
        allowMalformed: true,
      );
      offset += length;
      if (content.trim().isEmpty) continue;
      final String category =
          categoryIndex >= 0 && categoryIndex < meta.categories.length
              ? meta.categories[categoryIndex]
              : '未分类';
      cards.add(LawCard(category: category, content: content));
    }
    return cards;
  }
}
