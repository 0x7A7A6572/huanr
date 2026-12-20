import 'dart:convert';
import 'dart:io';
import 'package:sqflite/sqflite.dart';
import '../domain/models.dart';
import 'card_repository.dart';
import 'legacy_json_stream.dart';
import 'legacy_card_adapter.dart';

/// Each completed source unit and its inserts commit together. Existing database
/// rows win on retries; legacy files are never rewritten or deleted.
class LegacyMigration {
  LegacyMigration(this.repository, {required this.progress});
  final CardRepository repository;
  final void Function(String message, double fraction) progress;
  Future<void> run(String statePath) async {
    if (await repository.meta('migrationDone') == '1') return;
    final file = File(statePath);
    if (!await file.exists()) return;
    progress('读取旧数据目录', 0);
    final settings = <String, Object?>{};
    final shards = <String>[];
    var batch = <StudyCard>[];
    var batchNumber = 0;
    var imported = 0;
    Future<void> flush() async {
      if (batch.isEmpty) return;
      await repository.insertBatch(batch,
          prepend: false, migrationUnit: 'inline-${batchNumber++}');
      imported += batch.length;
      batch = [];
      progress('迁移旧卡片 $imported 张', 0.1);
    }

    await for (final entry in readLegacyJson(file)) {
      if (entry.key == 'cards') {
        if (entry.value is! Map) throw const FormatException('旧卡片格式错误');
        batch
            .add(readLegacyCard(Map<String, Object?>.from(entry.value as Map)));
        if (batch.length == 100) await flush();
      } else if (entry.key == 'cardShards') {
        if (entry.value is! String) throw const FormatException('旧分片路径格式错误');
        final name = entry.value as String;
        if (name.contains('/') || name.contains('\\') || name.contains('..')) {
          throw const FormatException('旧分片路径不安全');
        }
        shards.add(name);
      } else if (entry.index != null) {
        (settings.putIfAbsent(entry.key, () => <Object?>[]) as List<Object?>)
            .add(entry.value);
      } else {
        settings[entry.key] = entry.value;
      }
    }
    await flush();
    final version = settings['schemaVersion'];
    if (version is! int || version < 1 || version > 4) {
      throw const FormatException('旧数据版本不受支持');
    }
    for (var i = 0; i < shards.length; i++) {
      final name = shards[i];
      if ((await repository.db.query('migration_units',
              where: 'name=?', whereArgs: ['shard-$name'], limit: 1))
          .isEmpty) {
        final shardFile = File(
            '${file.parent.path}${Platform.pathSeparator}huanri_cards${Platform.pathSeparator}$name');
        // Old v4 shards are bounded at 300 cards. Missing or corrupt files are
        // fatal: never silently mark migration done after losing real data.
        final decoded = jsonDecode(await shardFile.readAsString());
        final raw = decoded is Map ? decoded['cards'] : decoded;
        if (raw is! List || raw.length > 300) {
          throw FormatException('分片格式错误: $name');
        }
        await repository.insertBatch(
            raw
                .map((r) => readLegacyCard(Map<String, Object?>.from(r as Map)))
                .toList(),
            prepend: false,
            migrationUnit: 'shard-$name');
      }
      progress('迁移分片 ${i + 1}/${shards.length}',
          0.1 + 0.75 * (i + 1) / shards.length);
    }
    await repository.db.transaction((txn) async {
      if ((await txn.query('migration_units',
              where: 'name=?', whereArgs: ['settings']))
          .isNotEmpty) {
        return;
      }
      final hits = settings['cardHits'];
      if (hits is Map) {
        for (final entry in hits.entries) {
          final id = int.tryParse('${entry.key}');
          final value = int.tryParse('${entry.value}');
          if (id != null && value != null) {
            await txn.update('cards', {'hits': value},
                where: 'id=?', whereArgs: [id]);
          }
        }
      }
      for (final id in (settings['favorites'] as List? ?? [])) {
        if (id is int) {
          await txn.insert('favorites', {'card_id': id},
              conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      for (final raw in (settings['notes'] as List? ?? [])) {
        final note = CardNote.fromJson(Map<String, Object?>.from(raw as Map));
        await txn.insert(
            'notes',
            {
              'id': note.id,
              'card_id': note.cardId,
              'text': note.text,
              'created_at': note.createdAt.toIso8601String()
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      settings.remove('cardHits');
      settings.remove('favorites');
      settings.remove('notes');
      for (final entry in settings.entries) {
        await repository.putMeta(entry.key, jsonEncode(entry.value),
            executor: txn);
      }
      await txn.insert('migration_units', {'name': 'settings'});
    });
    progress('旧数据已迁入，正在校验', 0.9);
    // The caller imports native review records and seeds before setting done.
  }
}
