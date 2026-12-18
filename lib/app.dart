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
      home: AnimatedBuilder(
        animation: store,
        child: HomePage(store: store),
        builder: (BuildContext context, Widget? child) {
          return Stack(
            children: <Widget>[
              if (store.loaded) child!,
              // 加载未完成时只显示一个轻量提示，首页壳已经可见可滚动。
              if (!store.loaded)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 72,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xCC222222),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(height: 8),
                          Text(
                              store.loadError ??
                                  '${store.migrationMessage} ${(store.migrationProgress * 100).round()}%',
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 12)),
                          if (store.loadError != null)
                            TextButton(
                                onPressed: () async {
                                  try {
                                    await store.load();
                                  } catch (_) {}
                                },
                                child: const Text('重试迁移')),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
