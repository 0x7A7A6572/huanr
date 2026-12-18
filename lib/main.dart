import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/huanri_store.dart';
import 'services/android_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final HuanriStore store = HuanriStore();
  AndroidBridge.registerReviewHandler(
      (int? cardId) => store.markReviewed(cardId: cardId));
  // 首帧不再等待几万张卡片解析：先渲染首页壳，首帧完成后再开始后台加载。
  runApp(HuanriApp(store: store));
  if (kDebugMode) debugPrint('[huanri-startup] runApp called');
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (kDebugMode) debugPrint('[huanri-startup] first frame done, start load');
    unawaited(store.load().catchError((Object error, StackTrace stack) {
      if (kDebugMode) debugPrint('[huanri-startup] load failed: $error');
    }));
  });
}
