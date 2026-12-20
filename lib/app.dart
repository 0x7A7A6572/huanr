import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'data/huanri_store.dart';
import 'presentation/screens.dart';
import 'presentation/card_detail_page.dart';
import 'services/android_bridge.dart';

class HuanriApp extends StatefulWidget {
  const HuanriApp({required this.store, super.key});

  final HuanriStore store;

  @override
  State<HuanriApp> createState() => _HuanriAppState();
}

class _HuanriAppState extends State<HuanriApp> with WidgetsBindingObserver {
  HuanriStore get store => widget.store;
  final navigator = GlobalKey<NavigatorState>();
  bool checking = false;
  bool checkAgain = false;
  final Set<String> opened = {};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.addListener(_checkDetail);
    AndroidBridge.onDetailAvailable = _checkDetail;
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkDetail());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkDetail();
  }

  Future<void> _checkDetail() async {
    if (!store.loaded || navigator.currentState == null) return;
    if (checking) {
      checkAgain = true;
      return;
    }
    checking = true;
    try {
      final request = await AndroidBridge.pendingDetail();
      final id = request?['cardId'];
      final token = request?['requestId'];
      if (!mounted || id is! int || token is! String) return;
      if (opened.add(token)) {
        navigator.currentState!
            .push<void>(MaterialPageRoute(
                builder: (_) => CardDetailPage(store: store, cardId: id)))
            .then((_) async {
          try {
            await AndroidBridge.closeDetail(token);
          } catch (_) {}
        });
      }
      await AndroidBridge.acknowledgeDetail(token);
    } catch (_) {
      // Desktop/test platforms have no Android bridge. Native requests stay pending.
    } finally {
      checking = false;
      if (checkAgain && mounted) {
        checkAgain = false;
        _checkDetail();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(_checkDetail);
    AndroidBridge.onDetailAvailable = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigator,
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
