import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../services/android_bridge.dart';

/// 权限引导（横向轮播版）。
/// 弹的时机：首次进 App 且关键权限没给时弹一次（本地标记，之后不再弹）；
/// 用户主动点「开启提醒」或点设置页的「开启步骤」时也会弹。
/// 文案集中在本文件，方便按反馈改；第 1 页已配真机截图（通用路径文案，
/// 不绑定某一家 ROM），权限页先用大图标占位，后续换成对应 ROM 截图即可。
/// 无障碍备用触发暂不进第一版引导。
class PermissionSnapshot {
  const PermissionSnapshot({
    required this.usageAccess,
    required this.accessibility,
    required this.overlay,
    required this.notification,
  });

  final bool usageAccess;
  final bool accessibility;
  final bool overlay;
  final bool notification;

  static Future<PermissionSnapshot> read(AndroidBridge bridge) async {
    final List<bool> values = await Future.wait<bool>(<Future<bool>>[
      bridge.hasUsageAccess(),
      bridge.hasAccessibilityServiceEnabled(),
      bridge.hasOverlayPermission(),
      bridge.hasNotificationPermission(),
    ]);
    return PermissionSnapshot(
      usageAccess: values[0],
      accessibility: values[1],
      overlay: values[2],
      notification: values[3],
    );
  }

  bool granted(String key) {
    switch (key) {
      case 'overlay':
        return overlay;
      case 'usage':
        return usageAccess;
      case 'notification':
        return notification;
      case 'accessibility':
        return accessibility;
      default:
        return false;
    }
  }

  List<PermissionStep> get missing => kPermissionSteps
      .where((PermissionStep step) => !granted(step.key))
      .toList(growable: false);

  bool get hasMissing => missing.isNotEmpty;
}

class PermissionStep {
  const PermissionStep({
    required this.key,
    required this.title,
    required this.why,
    required this.impact,
  });

  final String key;
  final String title;
  final String why;
  final String impact;
}

const List<PermissionStep> kPermissionSteps = <PermissionStep>[
  PermissionStep(
    key: 'overlay',
    title: '悬浮窗',
    why: '学习卡片要能盖在别的 App 上，必须有它。',
    impact: '不开：卡片弹不出来，提醒等于没有。',
  ),
  PermissionStep(
    key: 'usage',
    title: '应用使用情况',
    why: '用来知道你打开了哪个 App、用了多久，好挑合适的时候弹卡。',
    impact: '不开：定时提醒、打开 App 时提醒都不会触发。',
  ),
  PermissionStep(
    key: 'notification',
    title: '通知',
    why: '把学习内容发到通知栏，点开就能看。',
    impact: '不开：通知栏那一种提醒收不到。',
  ),
];

Future<void> _openStep(AndroidBridge bridge, String key) async {
  if (key == 'overlay') {
    await bridge.openOverlaySettings();
  } else if (key == 'usage') {
    await bridge.openUsageSettings();
  } else if (key == 'notification') {
    await bridge.requestNotificationPermission();
  }
}

/// 「首次引导已展示」标记：写在应用私有目录，跟 appState 同一个文件夹，不引新依赖。
class PermissionGuidePrefs {
  PermissionGuidePrefs(this._bridge);

  final AndroidBridge _bridge;
  static const String _flagFileName = 'permission_guide_shown.flag';
  static bool _memoryFallback = false;

  Future<File> _flagFile() async {
    final String statePath = await _bridge.appStatePath();
    return File('${File(statePath).parent.path}/$_flagFileName');
  }

  Future<bool> wasShown() async {
    try {
      return await (await _flagFile()).exists();
    } catch (_) {
      return _memoryFallback;
    }
  }

  Future<void> markShown() async {
    _memoryFallback = true;
    try {
      final File file = await _flagFile();
      await file.parent.create(recursive: true);
      await file.writeAsString('1', flush: true);
    } catch (_) {
      // 写不进去时至少保证本次进程内不再重复弹。
    }
  }
}

/// 首次进 App：关键权限没给就弹一次横向轮播引导；弹过就不再弹。
Future<void> maybeShowFirstRunPermissionGuide(
  BuildContext context, {
  required AndroidBridge bridge,
}) async {
  final PermissionGuidePrefs prefs = PermissionGuidePrefs(bridge);
  if (await prefs.wasShown()) return;
  final PermissionSnapshot snapshot = await PermissionSnapshot.read(bridge);
  if (!snapshot.hasMissing) return;
  if (!context.mounted) return;
  // 先写标记再弹，避免弹窗期间重复触发导致弹两次。
  await prefs.markShown();
  if (!context.mounted) return;
  await showPermissionGuide(context, bridge: bridge, snapshot: snapshot);
}

/// 横向轮播引导：第 1 页「先解除限制」配两张真机截图；之后每个缺失权限一页；
/// 最后一页汇总还缺什么并可重新检测。滑动、圆点、上下步按钮都能翻页。
/// 返回 true 表示重新检测后必需权限都已开启（外部调用签名保持不变）。
Future<bool> showPermissionGuide(
  BuildContext context, {
  required AndroidBridge bridge,
  required PermissionSnapshot snapshot,
}) async {
  final bool? rechecked = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => _PermissionGuideCarousel(
      bridge: bridge,
      initialSnapshot: snapshot,
    ),
  );
  return rechecked ?? !snapshot.hasMissing;
}

IconData _iconFor(String key) {
  switch (key) {
    case 'overlay':
      return Icons.picture_in_picture_rounded;
    case 'usage':
      return Icons.query_stats_rounded;
    case 'notification':
      return Icons.notifications_rounded;
    default:
      return Icons.check_circle_outline_rounded;
  }
}

class _PermissionGuideCarousel extends StatefulWidget {
  const _PermissionGuideCarousel({
    required this.bridge,
    required this.initialSnapshot,
  });

  final AndroidBridge bridge;
  final PermissionSnapshot initialSnapshot;

  @override
  State<_PermissionGuideCarousel> createState() =>
      _PermissionGuideCarouselState();
}

class _PermissionGuideCarouselState extends State<_PermissionGuideCarousel> {
  late final PageController _controller;
  late PermissionSnapshot _snapshot;
  late List<PermissionStep> _missing;
  int _page = 0;
  bool _checking = false;
  bool _allGranted = false;

  /// 0 = 解锁页；1..N = 各缺失权限；_lastPage = 重新检测页。
  int get _lastPage => _missing.length + 1;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialSnapshot;
    _missing = _snapshot.missing;
    _allGranted = !_snapshot.hasMissing;
    _controller = PageController(initialPage: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    _controller.animateToPage(
      index.clamp(0, _lastPage),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
    );
  }

  Future<void> _recheck() async {
    if (_checking) return;
    setState(() => _checking = true);
    final PermissionSnapshot fresh =
        await PermissionSnapshot.read(widget.bridge);
    if (!mounted) return;
    if (!fresh.hasMissing) {
      Navigator.of(context).pop(true);
      return;
    }
    // 还是缺：更新页面列表，留在弹窗里（不关闭）。
    setState(() {
      _checking = false;
      _snapshot = fresh;
      _missing = fresh.missing;
      _page = _page.clamp(0, _lastPage);
    });
    if (_controller.page?.round() != _page) {
      _controller.jumpToPage(_page);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 1080x2400 的屏上给内容留足高度，同时小屏也不至于顶出去。
    final double pageHeight =
        (MediaQuery.sizeOf(context).height * 0.48).clamp(280.0, 420.0).toDouble();
    final bool isLast = _page >= _lastPage;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 10, 6),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: Text('开启步骤',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: ink)),
                  ),
                  Text('${_page + 1}/${_lastPage + 1}',
                      style: const TextStyle(fontSize: 12, color: muted)),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18, color: muted),
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints.tightFor(width: 32, height: 32),
                    onPressed: () => Navigator.of(context).pop(_allGranted),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: pageHeight,
              child: PageView(
                controller: _controller,
                onPageChanged: (int index) => setState(() => _page = index),
                children: <Widget>[
                  _unlockPage(),
                  for (final PermissionStep step in _missing)
                    _permissionPage(step),
                  _finishPage(),
                ],
              ),
            ),
            const SizedBox(height: 8),
            _dots(),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Row(
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(_allGranted),
                    child: const Text('先跳过'),
                  ),
                  const Spacer(),
                  if (_page > 0)
                    TextButton(
                      onPressed: () => _goTo(_page - 1),
                      child: const Text('上一步'),
                    ),
                  const SizedBox(width: 4),
                  isLast
                      ? FilledButton(
                          onPressed: _checking ? null : _recheck,
                          child: Text(_checking ? '检测中…' : '我已开启，重新检测'),
                        )
                      : FilledButton(
                          onPressed: () => _goTo(_page + 1),
                          child: const Text('下一步'),
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dots() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        for (int i = 0; i <= _lastPage; i++)
          GestureDetector(
            onTap: () => _goTo(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: i == _page ? 16 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: i == _page ? orcaPrimary : orcaBorder,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
      ],
    );
  }

  Widget _unlockPage() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('第 1 步 · 只做一次',
              style: TextStyle(fontSize: 11, color: muted)),
          const SizedBox(height: 4),
          const Text('先解除限制',
              style: TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w600, color: ink)),
          const SizedBox(height: 6),
          const Text(
            '广告学习法是从外部安装的，手机先把敏感开关锁住了。'
            '设置 → 应用 → 广告学习法 → 右上角 ⋮ → '
            '「允许受限设置 / 允许应用获取权限」。'
            '不同品牌叫法不一样，有的叫「解除所有授权限制」。',
            style: TextStyle(fontSize: 12, color: muted, height: 1.5),
          ),
          const SizedBox(height: 10),
          _screenshot(
            'assets/permission_guide/step1_unlock.jpg',
            '① 被锁住的样子：开关是灰的、点不动',
          ),
          const SizedBox(height: 8),
          _screenshot(
            'assets/permission_guide/step2_permissions.jpg',
            '② 应用详情页右上角「⋮」→ 允许应用获取权限',
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => widget.bridge.openAppDetailsSettings(),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: const Text('去应用详情',
                style: TextStyle(fontSize: 12)),
          ),
          const SizedBox(height: 6),
          const Text(
            '补充：权限页里的「短信、附近设备」等是系统全量清单，'
            '广告学习法没申请也不使用，不用打开。',
            style: TextStyle(fontSize: 11, color: muted, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _screenshot(String asset, String caption) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(orcaRadiusSm),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: orcaSecondary,
              border: Border.all(color: orcaBorder),
              borderRadius: BorderRadius.circular(orcaRadiusSm),
            ),
            child: Image.asset(asset, fit: BoxFit.contain, height: 128),
          ),
        ),
        const SizedBox(height: 3),
        Text(caption,
            style: const TextStyle(fontSize: 11, color: muted, height: 1.35)),
      ],
    );
  }

  Widget _permissionPage(PermissionStep step) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('第 2 步 · 还缺这一项',
              style: TextStyle(fontSize: 11, color: muted)),
          const SizedBox(height: 4),
          Text(step.title,
              style: const TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w600, color: ink)),
          const SizedBox(height: 10),
          _iconCard(_iconFor(step.key), step.title),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Icon(Icons.help_outline_rounded, size: 16, color: muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text('为什么需要：${step.why}',
                    style: const TextStyle(fontSize: 12, color: ink, height: 1.5)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Icon(Icons.warning_amber_rounded,
                  size: 16, color: orcaWarning),
              const SizedBox(width: 8),
              Expanded(
                child: Text('不开会怎样：${step.impact}',
                    style: const TextStyle(fontSize: 12, color: ink, height: 1.5)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton(
              onPressed: () => _openStep(widget.bridge, step.key),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text('去开启', style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _finishPage() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('最后一步 · 检查一下',
              style: TextStyle(fontSize: 11, color: muted)),
          const SizedBox(height: 4),
          Text(_missing.isEmpty ? '都开好了' : '还差这些没开',
              style: const TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w600, color: ink)),
          const SizedBox(height: 10),
          if (_missing.isEmpty)
            _iconCard(Icons.check_circle_outline_rounded,
                '必需权限都已开启，可以直接开始提醒了。',
                color: orcaSuccess)
          else ...<Widget>[
            const Text('下面这些还没检测到，按前面的方法再开一次：',
                style: TextStyle(fontSize: 12, color: muted)),
            const SizedBox(height: 8),
            for (final PermissionStep step in _missing)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: <Widget>[
                    Icon(_iconFor(step.key), size: 18, color: orcaWarning),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(step.title,
                          style: const TextStyle(fontSize: 12, color: ink)),
                    ),
                    TextButton(
                      onPressed: () => _openStep(widget.bridge, step.key),
                      child: const Text('去开启',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 6),
          const Text(
            '开完回到这里点「我已开启，重新检测」；检测通过会自动关掉这个窗口。',
            style: TextStyle(fontSize: 11, color: muted, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _iconCard(IconData icon, String caption, {Color? color}) {
    return Container(
      width: double.infinity,
      height: 118,
      decoration: BoxDecoration(
        color: orcaSecondary,
        border: Border.all(color: orcaBorder),
        borderRadius: BorderRadius.circular(orcaRadiusSm),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(icon, size: 52, color: color ?? orcaPrimary),
          const SizedBox(height: 6),
          Text(caption,
              style: const TextStyle(fontSize: 12, color: muted)),
        ],
      ),
    );
  }
}
