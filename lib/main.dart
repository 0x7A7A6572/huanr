import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/huanri_store.dart';
import 'domain/models.dart';
import 'presentation/screens.dart';
import 'services/android_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final HuanriStore store = HuanriStore();
  await store.load();
  AndroidBridge.registerReviewHandler(
    (int? cardId) => store.markReviewed(cardId: cardId),
    onOpenReminder: (int ruleId) => _openAdCard(store),
  );
  runApp(HuanriApp(store: store));
}

/// 通知栏广告被点击：打开 App 后直接展示一张学习资料。
void _openAdCard(HuanriStore store) {
  final List<StudyCard> cards = store.cards;
  if (cards.isEmpty) return;
  final BuildContext? context = huanriNavigatorKey.currentContext;
  if (context == null) return;
  final StudyCard card = cards[Random().nextInt(cards.length)];
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.24),
    builder: (BuildContext context) =>
        ReminderDialog(store: store, card: card),
  );
}
