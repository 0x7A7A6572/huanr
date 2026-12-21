import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:huanri/data/card_repository.dart';
import 'package:huanri/data/legacy_card_adapter.dart';
import 'package:huanri/domain/models.dart';
import 'package:huanri/presentation/markdown_view.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  sqfliteFfiInit();
  test('v3 review history migration is forward-only and event ids deduplicate',
      () async {
    final dir = await Directory(r'D:\AI\temp').createTemp('huanr-review-v4-');
    final path = '${dir.path}/v3.db';
    var repo = await CardRepository.open(path, factory: databaseFactoryFfi);
    await repo.insertBatch([StudyCard(id: 91, content: '旧资料', hits: 2)]);
    await repo.db.insert('review_records', {
      'card_id': 91,
      'review_count': 7,
      'last_remembered_at': 100,
      'interval_ms': 200,
      'next_visible_at': 300
    });
    await repo.db.execute('DROP TABLE review_events');
    await repo.db
        .delete('meta', where: 'key=?', whereArgs: ['reviewHistoryStartedAt']);
    await repo.db.setVersion(3);
    await repo.close();
    repo = await CardRepository.open(path, factory: databaseFactoryFfi);
    expect(await repo.reviewEvents(91), isEmpty);
    expect((await repo.detailStatistics(91))['review_count'], 7);
    expect((await repo.detailStatistics(91))['review_history_started_at'],
        isA<int>());
    for (var i = 0; i < 2; i++) {
      await repo.db.rawInsert(
          'INSERT OR IGNORE INTO review_events(event_id,card_id,remembered_at,next_visible_at) VALUES(?,?,?,?)',
          ['one-session', 91, 500, 900]);
    }
    expect((await repo.reviewEvents(91)).length, 1);
    expect((await repo.byId(91))!.hits, 2);
    await repo.deleteIds({91});
    expect(await repo.reviewEvents(91), isEmpty);
    await repo.close();
    await dir.delete(recursive: true);
  });
  test('review history opens on latest nodes and pages older nodes in order',
      () async {
    final repo = await CardRepository.open(inMemoryDatabasePath,
        factory: databaseFactoryFfi);
    await repo.insertBatch([StudyCard(id: 92, content: '真实历史')]);
    for (var i = 0; i < 65; i++) {
      await repo.db.insert('review_events', {
        'event_id': 'event-$i',
        'card_id': 92,
        'remembered_at': 1000 + i,
        'next_visible_at': 2000 + i,
      });
    }
    final latest = await repo.reviewEvents(92);
    expect(latest, hasLength(30));
    expect(latest.first['event_id'], 'event-35');
    expect(latest.last['event_id'], 'event-64');
    final older = await repo.reviewEvents(92, offset: latest.length);
    expect(older, hasLength(30));
    expect(older.first['event_id'], 'event-5');
    expect(older.last['event_id'], 'event-34');
    final oldest = await repo.reviewEvents(92, offset: 60);
    expect(oldest.map((row) => row['event_id']),
        <String>['event-0', 'event-1', 'event-2', 'event-3', 'event-4']);
    await repo.close();
  });
  test('v2 upgrade starts exposure statistics without inventing history',
      () async {
    final dir = await Directory(r'D:\AI\temp').createTemp('huanr-detail-v2-');
    final path = '${dir.path}/v2.db';
    var repo = await CardRepository.open(path, factory: databaseFactoryFfi);
    await repo.insertBatch([StudyCard(id: 84, content: '保留原资料', hits: 3)]);
    await repo.db.execute('DROP TABLE knowledge_exposures');
    await repo.db.execute('DROP TABLE review_events');
    await repo.db
        .delete('meta', where: 'key=?', whereArgs: ['reviewHistoryStartedAt']);
    await repo.db
        .delete('meta', where: 'key=?', whereArgs: ['exposureStartedAt']);
    await repo.db.setVersion(2);
    await repo.close();
    repo = await CardRepository.open(path, factory: databaseFactoryFfi);
    expect((await repo.byId(84))!.content, '保留原资料');
    expect((await repo.byId(84))!.hits, 3);
    final stats = await repo.detailStatistics(84);
    expect(stats['exposure_count'], 0);
    expect(stats['first_visible_at'], isNull);
    expect(stats['started_at'], isA<int>());
    await repo.close();
    await dir.delete(recursive: true);
  });
  test('splash defaults auto, explicit and legacy user settings survive', () {
    expect(
        RuleMode(type: TriggerType.onOpen).closeMethod, CloseMethod.automatic);
    expect(RuleMode(type: TriggerType.onOpen).closeSeconds, 5);
    for (final method in CloseMethod.values) {
      final mode = RuleMode(
          type: TriggerType.onOpen,
          config: {'closeMethod': method.name, 'closeSeconds': 12});
      expect(mode.closeMethod, method);
      expect(RuleMode.fromJson(mode.toJson()).closeMethod, method);
      expect(mode.toJson()['config'], containsPair('closeSeconds', 12));
    }
    StudyRule rule(Map<String, Object?> extra) => StudyRule.fromJson({
          'id': 1,
          'appName': 'test',
          'packageName': 'test',
          'source': 'random',
          'collectionName': '全部卡片',
          'modes': [
            {'type': 'onOpen', 'config': <String, Object?>{}}
          ],
          ...extra,
        });
    expect(rule({}).modeOf(TriggerType.onOpen)!.closeMethod,
        CloseMethod.automatic);
    expect(
        rule({'closeType': 'automatic', 'seconds': 9})
            .modeOf(TriggerType.onOpen)!
            .closeSeconds,
        9);
    expect(
        rule({'closeType': 'manual'}).modeOf(TriggerType.onOpen)!.closeMethod,
        CloseMethod.countdownManual);
    expect(
        rule({
          'modes': [
            {
              'type': 'onOpen',
              'config': {'skipSeconds': 0}
            }
          ]
        }).modeOf(TriggerType.onOpen)!.closeMethod,
        CloseMethod.manual);
    expect(
        rule({
          'modes': [
            {
              'type': 'onOpen',
              'config': {'closeMethod': 'countdownManual', 'closeSeconds': 21}
            }
          ]
        }).modeOf(TriggerType.onOpen)!.closeMethod,
        CloseMethod.countdownManual);
    expect(RuleMode(type: TriggerType.revive).closeMethod,
        CloseMethod.countdownManual);
  });
  testWidgets(
      'Flutter renders content and generic hidden answers without rewriting',
      (tester) async {
    const source = '# 民法典🙂\n\n正文𠮷\n\n::: answer\n隐藏答案\n:::\n\n结尾';
    final card = StudyCard(id: 1, content: source);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(child: MarkdownView(card.content)))));
    expect(find.textContaining('民法典🙂'), findsOneWidget);
    expect(find.textContaining('正文𠮷'), findsOneWidget);
    expect(find.textContaining('隐藏答案'), findsOneWidget);
    expect(find.textContaining('结尾'), findsOneWidget);
    expect(card.content, source);
    expect(tester.takeException(), isNull);
  });
  test('v1 SQLite migration preserves exact bytes and all related state',
      () async {
    final dir = await Directory(r'D:\AI\temp').createTemp('huanr-content-');
    final path = '${dir.path}/migration.db';
    final content =
        '  # 法律𠮷🙂\r\n${List.filled(40000, '正文e\u0301🙂').join()}\n::: answer\n隐藏\n:::\n尾部  ';
    var db = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, _) async {
              await db.execute(
                  'CREATE TABLE cards(id INTEGER PRIMARY KEY, front TEXT NOT NULL, tag TEXT NOT NULL DEFAULT "", hits INTEGER NOT NULL DEFAULT 0, sort_index INTEGER NOT NULL, dedupe_key TEXT NOT NULL)');
              for (final sql in [
                'CREATE INDEX cards_sort ON cards(sort_index,id)',
                'CREATE INDEX cards_tag_sort ON cards(tag,sort_index,id)',
                'CREATE INDEX cards_hits ON cards(hits)',
                'CREATE INDEX cards_dedupe ON cards(dedupe_key)',
                'CREATE TABLE favorites(card_id INTEGER PRIMARY KEY)',
                'CREATE TABLE notes(id INTEGER PRIMARY KEY,card_id INTEGER,text TEXT,created_at TEXT)',
                'CREATE TABLE review_records(card_id INTEGER PRIMARY KEY,review_count INTEGER,last_remembered_at INTEGER,interval_ms INTEGER,next_visible_at INTEGER)',
                'CREATE TABLE meta(key TEXT PRIMARY KEY,value TEXT)',
                'CREATE TABLE migration_units(name TEXT PRIMARY KEY)',
              ]) {
                await db.execute(sql);
              }
              await db.insert('cards', {
                'id': 73,
                'front': content,
                'tag': '',
                'hits': 2,
                'sort_index': -9,
                'dedupe_key': CardRepository.dedupe(content)
              });
              await db.insert('favorites', {'card_id': 73});
              await db.insert('notes', {
                'id': 99,
                'card_id': 73,
                'text': '笔记🙂',
                'created_at': '2026-12-19'
              });
              await db.insert('review_records', {
                'card_id': 73,
                'review_count': 7,
                'last_remembered_at': 123,
                'interval_ms': 456,
                'next_visible_at': 789
              });
              await db.insert(
                  'meta', {'key': 'rules', 'value': '[{"fixedCardId":73}]'});
            }));
    final tables = ['favorites', 'notes', 'review_records', 'meta'];
    final before = {for (final t in tables) t: await db.query(t)};
    await db.close();
    final repo = await CardRepository.open(path, factory: databaseFactoryFfi);
    expect((await repo.byId(73))!.content, content);
    expect(utf8.encode((await repo.byId(73))!.content), utf8.encode(content));
    expect((await repo.byId(73))!.hits, 2);
    expect((await repo.page(search: '尾部')).single.id, 73);
    expect(await repo.containsContent(content), true);
    for (final t in tables) {
      expect(
          await repo.db.query(t,
              where: t == 'meta' ? 'key NOT IN (?,?)' : null,
              whereArgs: t == 'meta'
                  ? ['exposureStartedAt', 'reviewHistoryStartedAt']
                  : null),
          before[t]);
    }
    expect((await repo.detailStatistics(73))['exposure_count'], 0);
    expect((await repo.detailStatistics(73))['review_count'], 7);
    expect((await repo.detailStatistics(73))['started_at'], isA<int>());
    for (var i = 0; i < 2; i++) {
      await repo.db.rawInsert(
          'INSERT OR IGNORE INTO knowledge_exposures(session_id,card_id,ad_type,visible_at) VALUES(?,?,?,?)',
          ['same-session', 73, 'splash', 1234]);
    }
    expect((await repo.detailStatistics(73))['exposure_count'], 1);
    expect((await repo.detailStatistics(73))['first_visible_at'], 1234);
    expect((await repo.byId(73))!.hits, 2);
    expect(
        (await repo.db.rawQuery('PRAGMA table_info(cards)'))
            .map((r) => r['name']),
        isNot(contains('front')));
    expect(
        (await repo.db.query('cards', columns: ['sort_index']))
            .single['sort_index'],
        -9);
    await repo.close();
    final reopened =
        await CardRepository.open(path, factory: databaseFactoryFfi);
    expect((await reopened.byId(73))!.content, content);
    await reopened.close();
    await dir.delete(recursive: true);
  });
  test('only historical boundary reads old fields; no delimiter inference', () {
    final card = readLegacyCard(
        {'id': 4, 'front': '正文\r\n', 'back': '答案', 'tag': '原标签', 'hits': 2});
    expect(card.content, composeAnswerContent('正文\r\n', answer: '答案'));
    expect(card.toJson().keys, isNot(contains('front')));
    expect(
        readLegacyCard({'content': '原文  ', 'front': '不得覆盖', 'back': '不得添加'})
            .content,
        '原文  ');
    expect(StudyCard.fromJson({'content': 'a | b\n词：释义'}).hasAnswers, false);
    expect(StudyCard.fromJson({'front': 'not runtime'}).content, '');
    expect(
        readLegacyCard({'front': '::: answer\n原答案\n:::', 'back': '重复'}).content,
        '::: answer\n原答案\n:::');
  });
  test('vocabulary photo settings and native bridges are fully removed', () {
    expect(File('lib/presentation/photo_settings_page.dart').existsSync(),
        isFalse);
    final screens = File('lib/presentation/screens.dart').readAsStringSync();
    expect(screens, isNot(contains('PhotoSettingsPage')));
    expect(screens, isNot(contains('词汇配图')));
    final bridge =
        File('lib/services/android_bridge.dart').readAsStringSync();
    expect(bridge, isNot(contains('photoSettings')));
    expect(bridge, isNot(contains('savePhotoSettings')));
    expect(bridge, isNot(contains('invalidateVocabularyPhotos')));
    final store = File('lib/data/huanri_store.dart').readAsStringSync();
    expect(store, isNot(contains('invalidateVocabularyPhotos')));
    final mainActivity = File(
            'android/app/src/main/kotlin/com/huanri/huanri/MainActivity.kt')
        .readAsStringSync();
    expect(mainActivity, isNot(contains('photoSettings')));
    expect(mainActivity, isNot(contains('savePhotoSettings')));
    expect(mainActivity, isNot(contains('invalidateVocabularyPhotos')));
  });
  test('notification has no close-method config and blur body replaces restore-answer', () {
    expect(TriggerType.notification.supportsCloseMethod, isFalse);
    expect(TriggerType.onOpen.supportsCloseMethod, isTrue);
    final RuleMode notification = RuleMode(type: TriggerType.notification);
    expect(notification.closeMethod, CloseMethod.manual);
    expect((notification.toJson()['config'] as Map).containsKey('closeMethod'),
        isFalse);
    final RuleMode legacy = RuleMode.fromJson(<String, Object?>{
      'type': 'notification',
      'config': <String, Object?>{
        'closeMethod': 'automatic',
        'closeSeconds': 15,
        'restoreAnswerArea': true,
      },
    });
    expect(legacy.config.containsKey('closeMethod'), isFalse);
    expect(legacy.config.containsKey('closeSeconds'), isFalse);
    expect(legacy.config.containsKey('restoreAnswerArea'), isFalse);
    final RuleMode onOpen = RuleMode(type: TriggerType.onOpen);
    expect(onOpen.blurBody, isFalse);
    expect(onOpen.config.containsKey('restoreAnswerArea'), isFalse);
    final RuleMode blurred = RuleMode.fromJson(<String, Object?>{
      'type': 'onOpen',
      'config': <String, Object?>{'blurBody': true},
    });
    expect(blurred.blurBody, isTrue);
    expect((blurred.toJson()['config'] as Map)['blurBody'], true);
    final screens = File('lib/presentation/screens.dart').readAsStringSync();
    expect(screens, isNot(contains('隐藏答案')));
    expect(screens, isNot(contains('_insertAnswerBlock')));
    expect(screens, isNot(contains('还原答案区')));
    expect(screens, contains('正文模糊处理'));
    expect(screens, contains('(权限说明)'));
    expect(screens, isNot(contains('为什么要这些权限')));
    final guide = File('lib/presentation/permission_guide.dart').readAsStringSync();
    expect(guide, isNot(contains('广告学习法是从外部安装的')));
    expect(guide, isNot(contains('补充：权限页里的')));
    expect(guide, isNot(contains('step1_unlock.jpg')));
    expect(guide, contains('未登记的应用手机厂商可能会默认限制应用获取权限'));
  });
  test('boot auto-start is fully removed while battery whitelist entry stays', () {
    expect(
        File('android/app/src/main/kotlin/com/huanri/huanri/BootReceiver.kt')
            .existsSync(),
        isFalse);
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, isNot(contains('BOOT_COMPLETED')));
    expect(manifest, isNot(contains('RECEIVE_BOOT_COMPLETED')));
    expect(manifest, isNot(contains('QUICKBOOT_POWERON')));
    expect(manifest, isNot(contains('BootReceiver')));
    expect(manifest, contains('REQUEST_IGNORE_BATTERY_OPTIMIZATIONS'));
    final bridge =
        File('lib/services/android_bridge.dart').readAsStringSync();
    expect(bridge, isNot(contains('setBootAutoStart')));
    expect(bridge, isNot(contains('isBootAutoStart')));
    expect(bridge, contains('openBatterySettings'));
    final screens = File('lib/presentation/screens.dart').readAsStringSync();
    expect(screens, isNot(contains('开机自动启动')));
    expect(screens, isNot(contains('bootAutoStart')));
    expect(screens, contains('电池优化白名单'));
    final activity = File(
            'android/app/src/main/kotlin/com/huanri/huanri/MainActivity.kt')
        .readAsStringSync();
    expect(activity, isNot(contains('setBootAutoStart')));
    expect(activity, isNot(contains('isBootAutoStart')));
    expect(activity, contains('openBatterySettings'));
  });
}
