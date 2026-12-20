import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../domain/models.dart';
import '../services/android_bridge.dart';
import 'card_repository.dart';
import 'legacy_migration.dart';
import 'starter_cards.dart';

class HuanriStore extends ChangeNotifier {
  final AndroidBridge _androidBridge = AndroidBridge();
  late CardRepository repository;
  final List<StudyRule> rules = [];
  Map<String, int> tagCounts = {};
  int cardCount = 0, masteredCount = 0, favoritesCount = 0;
  int reviewedToday = 0, streakDays = 0, _nextId = 1;
  String _reviewedDate = '';
  String llmConfigJson = '', chatHistoryJson = '', chatSummary = '';
  bool quietHoursEnabled = true, loaded = false;
  int quietStartHour = 23, quietEndHour = 8;
  int cardRevision = 0, favoritesRevision = 0;
  double migrationProgress = 0;
  String migrationMessage = '打开数据库';
  String? loadError;
  String _dbPath = '';
  static const currentSchemaVersion = 5;
  static const monitorConfigVersion = 3;
  final Map<int, bool> _favoriteCache = {};
  final Map<int, int> _noteCounts = {};
  List<String> get tags =>
      tagCounts.keys.where((t) => t.isNotEmpty).toList()..sort();
  Future<void> load() async {
    loadError = null;
    try {
      _dbPath = p.join(await getDatabasesPath(), 'huanri.db');
      repository = await CardRepository.open(_dbPath);
      if (await repository.meta('migrationDone') != '1') {
        final statePath = await _androidBridge.appStatePath();
        await LegacyMigration(repository, progress: (message, fraction) {
          migrationMessage = message;
          migrationProgress = fraction;
          notifyListeners();
        }).run(statePath);
        final records = await _androidBridge.getRememberedCardRecords();
        await repository.db.transaction((txn) async {
          for (final entry in records.entries) {
            if (entry.value is! Map) continue;
            final record = entry.value as Map;
            final id = int.tryParse(entry.key);
            if (id == null) continue;
            await txn.insert(
                'review_records',
                {
                  'card_id': id,
                  'review_count': record['reviewCount'] ?? 1,
                  'last_remembered_at': record['lastRememberedAt'] ?? 0,
                  'interval_ms': record['intervalMs'] ?? 0,
                  'next_visible_at': record['nextVisibleAt'] ?? 0,
                },
                conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        });
        final starterVersion =
            jsonDecode(await repository.meta('starterDataVersion') ?? '0')
                as int;
        final initial = StarterCards();
        if (await repository.count() == 0 && starterVersion < 1) {
          await repository.insertBatch(initial.initial(),
              prepend: false, migrationUnit: 'starter-initial');
        }
        if (starterVersion < 2) {
          final max = Sqflite.firstIntValue(
                  await repository.db.rawQuery('SELECT MAX(id) FROM cards')) ??
              0;
          await repository.insertBatch(initial.additional(max + 1),
              prepend: false, migrationUnit: 'starter-additional');
        }
        await repository.putMeta('starterDataVersion', '2');
        await repository.putMeta('migrationDone', '1');
      }
      final rawRules =
          jsonDecode(await repository.meta('rules') ?? '[]') as List;
      rules
        ..clear()
        ..addAll(rawRules.map(
            (r) => StudyRule.fromJson(Map<String, Object?>.from(r as Map))));
      Future<T> setting<T>(String key, T fallback) async {
        final raw = await repository.meta(key);
        return raw == null ? fallback : jsonDecode(raw) as T;
      }

      llmConfigJson = await setting('llmConfig', '');
      chatHistoryJson = await setting('chatHistory', '');
      chatSummary = await setting('chatSummary', '');
      _reviewedDate = await setting('reviewedDate', '');
      reviewedToday = await setting('reviewedToday', 0);
      streakDays = await setting('streakDays', 0);
      final quiet = await setting<Map<String, Object?>>('quietHours', {});
      quietHoursEnabled = quiet['enabled'] as bool? ?? true;
      quietStartHour = quiet['startHour'] as int? ?? 23;
      quietEndHour = quiet['endHour'] as int? ?? 8;
      if (_reviewedDate != _dateKey(DateTime.now())) reviewedToday = 0;
      if (_reviewedDate != _dateKey(DateTime.now()) &&
          _reviewedDate !=
              _dateKey(DateTime.now().subtract(const Duration(days: 1)))) {
        streakDays = 0;
      }
      final max = Sqflite.firstIntValue(await repository.db.rawQuery(
              'SELECT MAX(n) FROM (SELECT MAX(id) n FROM cards UNION ALL SELECT MAX(id) n FROM notes)')) ??
          0;
      _nextId =
          rules.fold(max, (value, rule) => rule.id > value ? rule.id : value) +
              1;
      await _writeMonitorConfig();
      await refreshCounts();
      loaded = true;
      migrationProgress = 1;
      notifyListeners();
    } catch (error) {
      loadError = '$error';
      notifyListeners();
      rethrow;
    }
  }

  int nextId() => _nextId++;
  Future<void> refreshCounts() async {
    cardCount = await repository.count();
    masteredCount = await repository.count(mastered: true);
    favoritesCount = await repository.count(favoritesOnly: true);
    tagCounts = await repository.tags();
  }

  Future<List<StudyCard>> page(
      {String search = '',
      String? tag,
      bool favoritesOnly = false,
      int offset = 0,
      int limit = 30}) async {
    final cards = await repository.page(
        search: search,
        tag: tag,
        favoritesOnly: favoritesOnly,
        offset: offset,
        limit: limit);
    await hydrate(cards);
    return cards;
  }

  Future<void> hydrate(List<StudyCard> cards) async {
    if (cards.isEmpty) return;
    final ids = cards.map((c) => c.id).toList();
    final marks = List.filled(ids.length, '?').join(',');
    if (_favoriteCache.length > 180) _favoriteCache.clear();
    if (_noteCounts.length > 180) _noteCounts.clear();
    for (final id in ids) {
      _favoriteCache[id] = false;
      _noteCounts[id] = 0;
    }
    for (final row in await repository.db.rawQuery(
        'SELECT card_id FROM favorites WHERE card_id IN ($marks)', ids)) {
      _favoriteCache[row['card_id'] as int] = true;
    }
    for (final row in await repository.db.rawQuery(
        'SELECT card_id,COUNT(*) n FROM notes WHERE card_id IN ($marks) GROUP BY card_id',
        ids)) {
      _noteCounts[row['card_id'] as int] = row['n'] as int;
    }
  }

  Future<List<StudyCard>> randomCards(
      {String? tag, bool favoritesOnly = false, int limit = 20}) async {
    final cards = await repository.random(
        tag: tag, favoritesOnly: favoritesOnly, limit: limit);
    await hydrate(cards);
    return cards;
  }

  Future<StudyCard?> cardById(int id) => repository.byId(id);
  Future<bool> containsContent(String content) =>
      repository.containsContent(content);
  Future<void> _changed() async {
    cardRevision++;
    await refreshCounts();
    notifyListeners();
  }

  Future<void> saveCard(StudyCard? original, StudyCard updated) async {
    if (original == null) {
      await repository.insertBatch([updated]);
    } else {
      await repository.update(updated);
      await _androidBridge.invalidateVocabularyPhotos([original.id]);
    }
    await _changed();
  }

  Future<void> saveCards(List<StudyCard> cards) async {
    for (var start = 0; start < cards.length; start += 100) {
      await repository.insertBatch(cards.skip(start).take(100).toList());
    }
    await _changed();
  }

  Future<void> appendCardsWithoutPersist(List<StudyCard> cards) async {
    for (var start = 0; start < cards.length; start += 100) {
      await repository.insertBatch(cards.skip(start).take(100).toList(),
          prepend: false);
    }
  }

  Future<void> persistNow() => _changed();
  Future<void> removeCard(StudyCard card) => removeCards({card.id});
  Future<void> removeCards(Set<int> ids) async {
    await repository.deleteIds(ids);
    await _androidBridge.invalidateVocabularyPhotos(ids.toList());
    favoritesRevision++;
    await refreshCounts();
    for (var i = 0; i < rules.length; i++) {
      final rule = rules[i];
      if (rule.source == ContentSource.fixed &&
          ids.contains(rule.fixedCardId)) {
        rules[i] =
            rule.copyWith(source: ContentSource.random, clearFixedCardId: true);
      } else if (rule.source == ContentSource.collection &&
          rule.collectionName != '全部卡片' &&
          !tags.any(rule.matchesTag)) {
        rules[i] = rule.copyWith(
            source: ContentSource.random,
            collectionName: '全部卡片',
            collectionNames: []);
      }
    }
    await _persist(updateMonitor: true);
    await _changed();
  }

  Future<void> deleteMatching({String search = '', String? tag}) async {
    final updatedRules = List<StudyRule>.of(rules);
    final invalidatedPhotoIds =
        await repository.matchingIds(search: search, tag: tag);
    await repository.deleteMatching(
        search: search,
        tag: tag,
        afterDelete: (txn) async {
          final remainingTags =
              (await txn.rawQuery('SELECT DISTINCT tag FROM cards'))
                  .map((row) => row['tag'] as String)
                  .toList();
          for (var i = 0; i < updatedRules.length; i++) {
            final rule = updatedRules[i];
            if (rule.source == ContentSource.fixed &&
                (await txn.query('cards',
                        columns: ['id'],
                        where: 'id=?',
                        whereArgs: [rule.fixedCardId ?? -1],
                        limit: 1))
                    .isEmpty) {
              updatedRules[i] = rule.copyWith(
                  source: ContentSource.random, clearFixedCardId: true);
            } else if (rule.source == ContentSource.collection &&
                !rule.effectiveCollections.contains('全部卡片')) {
              final surviving = rule.effectiveCollections
                  .where((name) => remainingTags.any((value) => name == '未分类'
                      ? value.isEmpty
                      : value.isNotEmpty &&
                          (name.contains(value) || value.contains(name))))
                  .toList();
              updatedRules[i] = surviving.isEmpty
                  ? rule.copyWith(
                      source: ContentSource.random,
                      collectionName: '全部卡片',
                      collectionNames: [])
                  : rule.copyWith(
                      collectionName: surviving.first,
                      collectionNames: surviving);
            }
          }
          await repository.putMeta('rules',
              jsonEncode(updatedRules.map((rule) => rule.toJson()).toList()),
              executor: txn);
        });
    await _androidBridge.invalidateVocabularyPhotos(invalidatedPhotoIds);
    rules
      ..clear()
      ..addAll(updatedRules);
    favoritesRevision++;
    await _writeMonitorConfig();
    await _changed();
  }

  int referenceCountFor(StudyCard card) => rules
      .where((r) =>
          r.source == ContentSource.random ||
          (r.source == ContentSource.fixed && r.fixedCardId == card.id) ||
          (r.source == ContentSource.collection && r.matchesTag(card.tag)))
      .length;
  Future<void> saveRule(StudyRule? original, StudyRule updated) async {
    if (original == null) {
      rules.insert(0, updated);
    } else {
      final i = rules.indexWhere((r) => r.id == original.id);
      if (i < 0) throw StateError('规则不存在');
      rules[i] = updated;
    }
    await _persist(updateMonitor: true);
    notifyListeners();
  }

  Future<void> removeRule(StudyRule rule) async {
    rules.removeWhere((r) => r.id == rule.id);
    await _persist(updateMonitor: true);
    notifyListeners();
  }

  Future<void> markReviewed({int? cardId}) async {
    await repository.db.transaction((txn) async {
      Future<Object?> value(String key, String fallback) async {
        final rows = await txn.query('meta',
            columns: ['value'], where: 'key=?', whereArgs: [key]);
        return jsonDecode(
            rows.isEmpty ? fallback : rows.single['value'] as String);
      }

      final previous = await value('reviewedDate', '""') as String;
      final count = await value('reviewedToday', '0') as int;
      final streak = await value('streakDays', '0') as int;
      final today = _dateKey(DateTime.now());
      final yesterday =
          _dateKey(DateTime.now().subtract(const Duration(days: 1)));
      await repository.putMeta('reviewedDate', jsonEncode(today),
          executor: txn);
      await repository.putMeta(
          'reviewedToday', '${previous == today ? count + 1 : 1}',
          executor: txn);
      await repository.putMeta(
          'streakDays',
          '${previous == today ? streak : previous == yesterday ? streak + 1 : 1}',
          executor: txn);
      if (cardId != null) {
        await txn.rawUpdate(
            'UPDATE cards SET hits=hits+1 WHERE id=? AND hits<3', [cardId]);
      }
    });
    await refreshNativeReview();
  }

  /// Native reminders commit their progress even while Flutter is stopped.
  /// The callback refreshes that committed state without counting it twice.
  Future<void> refreshNativeReview() async {
    if (!loaded) return;
    _reviewedDate =
        jsonDecode(await repository.meta('reviewedDate') ?? '""') as String;
    reviewedToday =
        jsonDecode(await repository.meta('reviewedToday') ?? '0') as int;
    streakDays = jsonDecode(await repository.meta('streakDays') ?? '0') as int;
    repository.invalidate();
    await _changed();
  }

  Future<void> markCardHit(int id, {bool persist = true}) async {
    await repository.hit(id);
    await _changed();
  }

  Future<List<CardNote>> notesOf(int cardId, {int offset = 0}) =>
      repository.notes(cardId, offset: offset);
  int noteCountOf(int id) => _noteCounts[id] ?? 0;
  bool isFavorite(int id) => _favoriteCache[id] ?? false;
  Future<void> toggleFavorite(int id) async {
    await repository.db.transaction((txn) async {
      final n =
          await txn.delete('favorites', where: 'card_id=?', whereArgs: [id]);
      if (n == 0) await txn.insert('favorites', {'card_id': id});
      _favoriteCache[id] = n == 0;
    });
    favoritesRevision++;
    await refreshCounts();
    notifyListeners();
  }

  Future<CardNote> addNote(int cardId, String text) async {
    if (text.trim().isEmpty) throw ArgumentError('笔记不能为空');
    final note = CardNote(
        id: nextId(),
        cardId: cardId,
        text: text.trim(),
        createdAt: DateTime.now());
    await repository.db.insert('notes', {
      'id': note.id,
      'card_id': cardId,
      'text': note.text,
      'created_at': note.createdAt.toIso8601String()
    });
    _noteCounts[cardId] = (_noteCounts[cardId] ?? 0) + 1;
    notifyListeners();
    return note;
  }

  Future<void> removeNote(int id) async {
    await repository.db.delete('notes', where: 'id=?', whereArgs: [id]);
    _noteCounts.clear();
    notifyListeners();
  }

  Future<void> saveLlmConfig(String json) async {
    llmConfigJson = json;
    await _persist();
    notifyListeners();
  }

  Future<void> saveChatState(String history, String summary) async {
    chatHistoryJson = history;
    chatSummary = summary;
    await _persist();
  }

  Future<void> setQuietHours(
      {bool? enabled, int? startHour, int? endHour}) async {
    quietHoursEnabled = enabled ?? quietHoursEnabled;
    quietStartHour = startHour ?? quietStartHour;
    quietEndHour = endHour ?? quietEndHour;
    await _persist(updateMonitor: true);
    notifyListeners();
  }

  Future<void> _persist({bool updateMonitor = false}) async {
    final values = <String, Object?>{
      'rules': rules.map((r) => r.toJson()).toList(),
      'llmConfig': llmConfigJson,
      'chatHistory': chatHistoryJson,
      'chatSummary': chatSummary,
      'quietHours': {
        'enabled': quietHoursEnabled,
        'startHour': quietStartHour,
        'endHour': quietEndHour
      }
    };
    await repository.db.transaction((txn) async {
      for (final e in values.entries) {
        await repository.putMeta(e.key, jsonEncode(e.value), executor: txn);
      }
    });
    if (updateMonitor) await _writeMonitorConfig();
  }

  String get monitorConfigJson => jsonEncode({
        'monitorConfigVersion': monitorConfigVersion,
        'rules': rules.map((r) => r.toJson()).toList(),
        'quietHours': {
          'enabled': quietHoursEnabled,
          'startHour': quietStartHour,
          'endHour': quietEndHour
        },
        'db': {'path': _dbPath, 'schemaVersion': CardRepository.schemaVersion}
      });
  String? get monitorReadinessIssue {
    if (!loaded) return '本地数据尚未加载完成';
    if (rules.isEmpty) return '先创建至少一条学习提醒规则。';
    if (cardCount == 0) return '先创建至少一张学习卡片。';
    return null;
  }

  Future<void> _writeMonitorConfig({bool start = false}) async {
    final path = await _androidBridge.monitorConfigPath();
    final tmp = File('$path.tmp');
    await tmp.writeAsString(monitorConfigJson, flush: true);
    await tmp.rename(path);
    if (start) {
      await _androidBridge.startMonitoringFromFile(path);
    } else {
      await _androidBridge.updateMonitoringConfigFromFile();
    }
  }

  Future<void> startMonitoring() => _writeMonitorConfig(start: true);
  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}
