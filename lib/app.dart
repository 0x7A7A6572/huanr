import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'data/huanri_store.dart';
import 'presentation/screens.dart';

class HuanriApp extends StatelessWidget {
  const HuanriApp({required this.store, super.key});

  final HuanriStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '广告学习法',
      debugShowCheckedModeBanner: false,
      theme: buildOrcaTheme(),
      home: HomePage(store: store),
    );
  }
}
