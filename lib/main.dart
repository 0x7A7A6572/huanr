import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/huanri_store.dart';
import 'services/android_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final HuanriStore store = HuanriStore();
  await store.load();
  AndroidBridge.registerReviewHandler(store.markReviewed);
  runApp(HuanriApp(store: store));
}
