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
    await tester.runAsync(() => repository.update(StudyCard(id: 23, content: '编辑后新正文', hits: 2)));
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.runAsync(() async { await Future<void>.delayed(const Duration(milliseconds: 40)); });
    await tester.pumpAndSettle();
    expect(find.textContaining('编辑后新正文'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('尚无显式'), 300);
    expect(find.textContaining('尚无显式'), findsOneWidget);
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
}
