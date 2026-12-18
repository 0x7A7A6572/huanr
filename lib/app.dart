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
              child!,
              // 加载未完成时只显示一个轻量提示，首页壳已经可见可滚动。
              if (!store.loaded)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 72,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xCC222222),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 8),
                            Text('正在加载资料…',
                                style: TextStyle(
                                    color: Colors.white, fontSize: 12)),
                          ],
                        ),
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
