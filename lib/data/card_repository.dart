import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'package:sqflite/sqflite.dart';
import '../domain/models.dart';

/// Only bounded pages cross the platform channel. No collection of all bodies.
class CardRepository {
  CardRepository(this.db);
  final Database db;
  static const schemaVersion = 4;
  static const maxPageSize = 60;
  static const cacheByteLimit = 2 * 1024 * 1024;
  final LinkedHashMap<int, StudyCard> _cache = LinkedHashMap();
  int _cacheBytes = 0;
  int get cachedBytes => _cacheBytes;
  int get cachedCount => _cache.length;

  static Future<CardRepository> open(String path,
      {DatabaseFactory? factory}) async {
    final db = await (factory ?? databaseFactory).openDatabase(path,
        options: OpenDatabaseOptions(
            version: schemaVersion,
            onConfigure: (db) async {
              await db.execute('PRAGMA journal_mode=WAL');
              await db.rawQuery('PRAGMA busy_timeout=5000');
              await db.execute('PRAGMA cache_size=-4096');
              await db.execute('PRAGMA foreign_keys=ON');
            },
            onCreate: (db, _) async {
              for (final sql in _schema) {
                await db.execute(sql);
              }
              await _createExposureSchema(db);
              await _createReviewEvents(db);
            },
            onUpgrade: (db, old, version) async {
              if (old < 2) {
                // Copy inside sqflite's upgrade transaction. Only the column name
                // changes: SQLite copies the original TEXT bytes, all ids and
                // dependent tables remain untouched. Works on older Android SQLite.
                await db.execute('ALTER TABLE cards RENAME TO cards_v1');
                await db.execute(_schema.first);
                await db.execute(
                    'INSERT INTO cards(id,content,tag,hits,sort_index,dedupe_key) SELECT id,front,tag,hits,sort_index,dedupe_key FROM cards_v1');
                await db.execute('DROP TABLE cards_v1');
                for (final sql in _schema.skip(1).take(4)) {
                  await db.execute(sql);
                }
              }
              if (old < 3) await _createExposureSchema(db);
              if (old < 4) await _createReviewEvents(db);
            },
            onDowngrade: (db, old, version) async {
              throw StateError('数据库版本 $old 高于当前支持版本 $version');
            }));
    return CardRepository(db);
  }

  static const _schema = <String>[
    'CREATE TABLE cards(id INTEGER PRIMARY KEY, content TEXT NOT NULL, tag TEXT NOT NULL DEFAULT "", hits INTEGER NOT NULL DEFAULT 0, sort_index INTEGER NOT NULL, dedupe_key TEXT NOT NULL)',
    'CREATE INDEX cards_sort ON cards(sort_index,id)',
    'CREATE INDEX cards_tag_sort ON cards(tag,sort_index,id)',
    'CREATE INDEX cards_hits ON cards(hits)',
    'CREATE INDEX cards_dedupe ON cards(dedupe_key)',
    'CREATE TABLE favorites(card_id INTEGER PRIMARY KEY)',
    'CREATE TABLE notes(id INTEGER PRIMARY KEY, card_id INTEGER NOT NULL, text TEXT NOT NULL, created_at TEXT NOT NULL)',
    'CREATE INDEX notes_card ON notes(card_id,created_at DESC)',
    'CREATE TABLE review_records(card_id INTEGER PRIMARY KEY, review_count INTEGER NOT NULL, last_remembered_at INTEGER NOT NULL, interval_ms INTEGER NOT NULL, next_visible_at INTEGER NOT NULL)',
    'CREATE TABLE meta(key TEXT PRIMARY KEY,value TEXT NOT NULL)',
    'CREATE TABLE migration_units(name TEXT PRIMARY KEY)',
  ];

  static Future<void> _createExposureSchema(DatabaseExecutor db) async {
    await db.execute(
        'CREATE TABLE knowledge_exposures(session_id TEXT PRIMARY KEY, card_id INTEGER NOT NULL, ad_type TEXT NOT NULL, visible_at INTEGER NOT NULL)');
    await db.execute(
        'CREATE INDEX exposures_card_time ON knowledge_exposures(card_id,visible_at)');
    await db.insert(
        'meta',
        {
          'key': 'exposureStartedAt',
          'value': '${DateTime.now().millisecondsSinceEpoch}'
        },
        conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<Map<String, Object?>> detailStatistics(int id) async {
    final exposure = (await db.rawQuery(
            'SELECT COUNT(*) exposure_count, MIN(visible_at) first_visible_at, MAX(visible_at) last_visible_at FROM knowledge_exposures WHERE card_id=?',
            [id]))
        .single;
    final review =
        await db.query('review_records', where: 'card_id=?', whereArgs: [id]);
    return {
      ...exposure,
      if (review.isNotEmpty) ...review.single,
      'started_at': int.tryParse(await meta('exposureStartedAt') ?? ''),
      'review_history_started_at':
          int.tryParse(await meta('reviewHistoryStartedAt') ?? ''),
    };
  }

  static Future<void> _createReviewEvents(DatabaseExecutor db) async {
    await db.execute(
        'CREATE TABLE review_events(event_id TEXT PRIMARY KEY, card_id INTEGER NOT NULL, remembered_at INTEGER NOT NULL, next_visible_at INTEGER NOT NULL)');
    await db.execute(
        'CREATE INDEX review_events_card_time ON review_events(card_id,remembered_at)');
    await db.insert(
        'meta',
        {
          'key': 'reviewHistoryStartedAt',
          'value': '${DateTime.now().millisecondsSinceEpoch}'
        },
        conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<Map<String, Object?>>> reviewEvents(int id,
      {int offset = 0}) async {
    if (offset < 0) throw ArgumentError.value(offset, 'offset');
    // Open on the latest real events, then let the caller page further back.
    // Each returned page is chronological so nodes always read left-to-right.
    final rows = await db.query('review_events',
        where: 'card_id=?',
        whereArgs: [id],
        orderBy: 'remembered_at DESC,event_id DESC',
        limit: 30,
        offset: offset);
    return rows.reversed.toList(growable: false);
  }

  void invalidate() {
    _cache.clear();
    _cacheBytes = 0;
  }

  void _remember(StudyCard card) {
    final old = _cache.remove(card.id);
    if (old != null) _cacheBytes -= old.content.length * 2;
    final bytes = card.content.length * 2;
    if (bytes > cacheByteLimit) return;
    _cache[card.id] = card;
    _cacheBytes += bytes;
    while (_cache.length > 64 || _cacheBytes > cacheByteLimit) {
      final removed = _cache.remove(_cache.keys.first)!;
      _cacheBytes -= removed.content.length * 2;
    }
  }

  Future<StudyCard?> byId(int id) async {
    final cached = _cache.remove(id);
    if (cached != null) {
      _cache[id] = cached;
      return cached;
    }
    final rows = await db.query('cards',
        columns: ['id', 'tag', 'hits'],
        where: 'id=?',
        whereArgs: [id],
        limit: 1);
    if (rows.isEmpty) return null;
    final card = await _complete(rows.first);
    _remember(card);
    return card;
  }

  /// Read UTF-8 bytes in small rows so an individual body never has to fit
  /// Android's CursorWindow. Decode once after joining to preserve characters
  /// split across byte boundaries. No source text is truncated.
  Future<String> _body(int id) async {
    final bytes = BytesBuilder(copy: false);
    var offset = 1;
    while (true) {
      final rows = await db.rawQuery(
          'SELECT substr(CAST(content AS BLOB),?,65536) part FROM cards WHERE id=?',
          [offset, id]);
      if (rows.isEmpty) throw StateError('读取期间卡片已被删除：$id');
      final part = rows.single['part'] as List<int>;
      bytes.add(part);
      if (part.length < 65536) break;
      offset += part.length;
    }
    return utf8.decode(bytes.takeBytes());
  }

  Future<StudyCard> _complete(Map<String, Object?> row) async =>
      StudyCard.fromJson({...row, 'content': await _body(row['id'] as int)});

  Future<List<StudyCard>> _completeRows(List<Map<String, Object?>> rows) async {
    final result = <StudyCard>[];
    for (final row in rows) {
      result.add(await _complete(row));
    }
    return result;
  }

  Future<String?> meta(String key) async {
    final rows = await db.query('meta',
        columns: ['value'], where: 'key=?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> putMeta(String key, String value,
      {DatabaseExecutor? executor}) async {
    await (executor ?? db).insert('meta', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  String where({String search = '', String? tag, bool favoritesOnly = false}) =>
      [
        if (search.isNotEmpty)
          "(content LIKE ? ESCAPE '\\' COLLATE NOCASE OR tag LIKE ? ESCAPE '\\' COLLATE NOCASE)",
        if (tag != null) 'tag=?',
        if (favoritesOnly) 'id IN (SELECT card_id FROM favorites)',
      ].join(' AND ');
  List<Object?> args({String search = '', String? tag}) => [
        if (search.isNotEmpty)
          '%${search.replaceAll('\\', '\\\\').replaceAll('%', '\\%').replaceAll('_', '\\_')}%',
        if (search.isNotEmpty)
          '%${search.replaceAll('\\', '\\\\').replaceAll('%', '\\%').replaceAll('_', '\\_')}%',
        if (tag != null) tag,
      ];
  Future<List<StudyCard>> page(
      {String search = '',
      String? tag,
      bool favoritesOnly = false,
      int offset = 0,
      int limit = 30}) async {
    final clause =
        where(search: search, tag: tag, favoritesOnly: favoritesOnly);
    final rows = await db.query('cards',
        columns: ['id', 'tag', 'hits'],
        where: clause.isEmpty ? null : clause,
        whereArgs: args(search: search, tag: tag),
        orderBy: 'sort_index,id',
        offset: offset,
        limit: limit.clamp(1, maxPageSize));
    return _completeRows(rows);
  }

  Future<int> count(
      {String search = '',
      String? tag,
      bool favoritesOnly = false,
      bool mastered = false}) async {
    final parts = [
      where(search: search, tag: tag, favoritesOnly: favoritesOnly),
      if (mastered) 'hits>=3'
    ].where((s) => s.isNotEmpty).join(' AND ');
    return Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM cards${parts.isEmpty ? '' : ' WHERE $parts'}',
            args(search: search, tag: tag))) ??
        0;
  }

  Future<Map<String, int>> tags() async => {
        for (final row in await db
            .rawQuery('SELECT tag,COUNT(*) n FROM cards GROUP BY tag'))
          row['tag'] as String: row['n'] as int
      };
  Future<List<StudyCard>> random(
      {String? tag, bool favoritesOnly = false, int limit = 20}) async {
    final clause = where(tag: tag, favoritesOnly: favoritesOnly);
    final rows = await db.rawQuery(
        'SELECT id,tag,hits FROM cards WHERE id IN (SELECT id FROM cards${clause.isEmpty ? '' : ' WHERE $clause'} ORDER BY RANDOM() LIMIT ?)',
        [...args(tag: tag), limit.clamp(1, maxPageSize)]);
    return _completeRows(rows);
  }

  static String normalizedContent(String content) =>
      stripAnswerBlocks(content).trim().toLowerCase();
  // Two compact fingerprints keep the index small. A fingerprint is only a
  // candidate lookup: equality is always checked against the original text.
  static String dedupe(String content) {
    final text = normalizedContent(content);
    var first = 2166136261;
    var second = 5381;
    for (final unit in text.codeUnits) {
      first = ((first ^ unit) * 16777619) & 0xffffffff;
      second = ((second * 33) ^ unit) & 0xffffffff;
    }
    return '${text.length}:${first.toRadixString(16)}:${second.toRadixString(16)}';
  }

  Future<bool> containsContent(String content) async {
    final normalized = normalizedContent(content);
    var afterId = -1;
    while (true) {
      final candidates = await db.query('cards',
          columns: ['id'],
          where: 'dedupe_key=? AND id>?',
          whereArgs: [dedupe(content), afterId],
          orderBy: 'id',
          limit: 1);
      if (candidates.isEmpty) return false;
      final candidate = candidates.single;
      if (normalizedContent(await _body(candidate['id'] as int)) ==
          normalized) {
        return true;
      }
      afterId = candidate['id'] as int;
    }
  }

  Future<void> insertBatch(List<StudyCard> cards,
      {bool prepend = true, String? migrationUnit}) async {
    if (cards.length > 300) throw ArgumentError('每批最多300张卡片');
    await db.transaction((txn) async {
      if (migrationUnit != null &&
          (await txn.query('migration_units',
                  where: 'name=?', whereArgs: [migrationUnit]))
              .isNotEmpty) {
        return;
      }
      final rows = await txn.rawQuery(
          'SELECT COALESCE(${prepend ? 'MIN' : 'MAX'}(sort_index),0) n FROM cards');
      int order = rows.first['n'] as int;
      if (prepend) order -= cards.length;
      final batch = txn.batch();
      for (final card in cards) {
        batch.insert(
            'cards',
            {
              ...card.toJson(),
              'sort_index': order++,
              'dedupe_key': dedupe(card.content)
            },
            conflictAlgorithm: migrationUnit == null
                ? ConflictAlgorithm.abort
                : ConflictAlgorithm.ignore);
      }
      if (migrationUnit != null) {
        batch.insert('migration_units', {'name': migrationUnit});
      }
      await batch.commit(noResult: true);
    });
    invalidate();
  }

  Future<void> update(StudyCard card) async {
    final n = await db.update(
        'cards',
        {
          'content': card.content,
          'tag': card.tag,
          'dedupe_key': dedupe(card.content)
        },
        where: 'id=?',
        whereArgs: [card.id]);
    if (n == 0) throw StateError('卡片已不存在');
    invalidate();
  }

  Future<List<int>> matchingIds({String search = '', String? tag}) async {
    final clause = where(search: search, tag: tag);
    final rows = await db.query('cards',
        columns: ['id'],
        where: clause.isEmpty ? null : clause,
        whereArgs: args(search: search, tag: tag));
    return rows.map((row) => row['id'] as int).toList(growable: false);
  }

  Future<void> deleteIds(Set<int> ids) async {
    final values = ids.toList();
    await db.transaction((txn) async {
      for (var start = 0; start < values.length; start += 300) {
        final chunk = values.skip(start).take(300).toList();
        final marks = List.filled(chunk.length, '?').join(',');
        for (final table in [
          'favorites',
          'notes',
          'review_records',
          'review_events',
          'knowledge_exposures',
          'cards'
        ]) {
          await txn.delete(table,
              where: '${table == 'cards' ? 'id' : 'card_id'} IN ($marks)',
              whereArgs: chunk);
        }
      }
    });
    invalidate();
  }

  Future<void> deleteMatching(
      {String search = '',
      String? tag,
      Future<void> Function(Transaction txn)? afterDelete}) async {
    final clause = where(search: search, tag: tag);
    final selection =
        'SELECT id FROM cards${clause.isEmpty ? '' : ' WHERE $clause'}';
    final values = args(search: search, tag: tag);
    await db.transaction((txn) async {
      for (final table in [
        'favorites',
        'notes',
        'review_records',
        'review_events',
        'knowledge_exposures'
      ]) {
        await txn.rawDelete(
            'DELETE FROM $table WHERE card_id IN ($selection)', values);
      }
      await txn.rawDelete(
          'DELETE FROM cards${clause.isEmpty ? '' : ' WHERE $clause'}', values);
      if (afterDelete != null) await afterDelete(txn);
    });
    invalidate();
  }

  Future<void> hit(int id) async {
    await db
        .rawUpdate('UPDATE cards SET hits=hits+1 WHERE id=? AND hits<3', [id]);
    invalidate();
  }

  Future<List<CardNote>> notes(int id, {int offset = 0}) async =>
      (await db.query('notes',
              where: 'card_id=?',
              whereArgs: [id],
              orderBy: 'created_at DESC',
              offset: offset,
              limit: 30))
          .map((r) => CardNote.fromJson({
                'id': r['id'],
                'cardId': r['card_id'],
                'text': r['text'],
                'createdAt': r['created_at']
              }))
          .toList();
  Future<void> close() => db.close();
}
