import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:huanri/data/card_repository.dart';
import 'package:huanri/data/huanri_store.dart';
import 'package:huanri/domain/models.dart';
import 'package:huanri/presentation/card_detail_page.dart';
import 'package:huanri/presentation/screens.dart' show CardFormPage;

void main() {
  sqfliteFfiInit();
  testWidgets('landscape body uses half viewport and scrolls independently',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = (await tester.runAsync(() => CardRepository.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi)))!;
    final store = HuanriStore()
      ..repository = repo
      ..loaded = true;
    await tester.runAsync(() => repo.insertBatch(
        [StudyCard(id: 27, content: List.filled(70, '长正文独立滚动').join('\n\n'))]));
    await tester.pumpWidget(
        MaterialApp(home: CardDetailPage(store: store, cardId: 27)));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    final body = find.byKey(const ValueKey('detail-body-scroll'));
    expect(
        tester.getSize(find.byKey(const ValueKey('detail-body-card'))).height,
        152);
    expect(tester.getSize(body).height, lessThan(180));
    final outer = tester.state<ScrollableState>(find
        .descendant(
            of: find.byKey(const ValueKey('detail-scroll')),
            matching: find.byType(Scrollable))
        .first);
    final before = outer.position.pixels;
    await tester.drag(body, const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(outer.position.pixels, before);
    expect(tester.takeException(), isNull);
    await tester.runAsync(repo.close);
  });
  testWidgets('short body keeps half-height card and compact statistics',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = (await tester.runAsync(() => CardRepository.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi)))!;
    final store = HuanriStore()
      ..repository = repo
      ..loaded = true;
    await tester.runAsync(
        () => repo.insertBatch([StudyCard(id: 28, content: 'apple\n苹果')]));
    await tester.pumpWidget(
        MaterialApp(home: CardDetailPage(store: store, cardId: 28)));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await tester.pumpAndSettle();
    expect(
        tester.getSize(find.byKey(const ValueKey('detail-body-card'))).height,
        272);
    await tester.scrollUntilVisible(find.text('正文曝光'), 300,
        scrollable: find
            .descendant(
                of: find.byKey(const ValueKey('detail-scroll')),
                matching: find.byType(Scrollable))
            .first);
    expect(find.text('显式已记住'), findsOneWidget);
    expect(find.text('掌握进度'), findsOneWidget);
    expect(find.text('0'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.runAsync(repo.close);
  });
  testWidgets('detail keeps full content, unknown history and deleted exact id',
      (tester) async {
    final repository = (await tester.runAsync(() => CardRepository.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi)))!;
    final store = HuanriStore()
      ..repository = repository
      ..loaded = true;
    await tester.runAsync(() => repository.insertBatch([
          StudyCard(
              id: 23, content: '# 正文\n完整尾部\n::: answer\n隐藏答案\n:::', hits: 2)
        ]));
    await tester.pumpWidget(
        MaterialApp(home: CardDetailPage(store: store, cardId: 23)));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('完整尾部'), findsOneWidget);
    expect(find.textContaining('隐藏答案'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(CardFormPage), findsOneWidget);
    await tester.runAsync(
        () => repository.update(StudyCard(id: 23, content: '编辑后新正文', hits: 2)));
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('编辑后新正文'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('尚无本版真实'), 200,
        scrollable: find
            .descendant(
                of: find.byKey(const ValueKey('detail-scroll')),
                matching: find.byType(Scrollable))
            .first);
    expect(find.textContaining('尚无本版真实'), findsOneWidget);
    expect(
        (await tester.runAsync(
            () => repository.detailStatistics(23)))!['exposure_count'],
        0);
    await tester.pumpWidget(MaterialApp(
        home: CardDetailPage(
            key: const ValueKey('deleted'), store: store, cardId: 999)));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('已删除或不存在'), findsOneWidget);
    expect(await tester.runAsync(() => repository.byId(999)), isNull);
    await tester.runAsync(repository.close);
  });
  testWidgets('store edits work without the removed native photo bridge',
      (tester) async {
    final repo = (await tester.runAsync(() => CardRepository.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi)))!;
    final store = HuanriStore()
      ..repository = repo
      ..loaded = true;
    await tester.runAsync(() => store.saveCard(null, StudyCard(id: 41, content: '原文')));
    expect((await tester.runAsync(() => repo.byId(41)))!.content, '原文');
    final original = await tester.runAsync(() => repo.byId(41));
    await tester.runAsync(() => store.saveCard(original, StudyCard(id: 41, content: '改后')));
    expect((await tester.runAsync(() => repo.byId(41)))!.content, '改后');
    expect(tester.takeException(), isNull);
    await tester.runAsync(repo.close);
  });
}
