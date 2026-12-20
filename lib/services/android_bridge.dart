import 'dart:convert';

import 'package:flutter/services.dart';

class InstalledApplication {
  const InstalledApplication({required this.packageName, required this.label});

  final String packageName;
  final String label;
}

class AndroidBridge {
  static const MethodChannel _channel = MethodChannel('cn.huanri.app/android');
  static Future<Map<Object?, Object?>?> pendingDetail() =>
      _channel.invokeMapMethod<Object?, Object?>('pendingDetail');
  static Future<void> acknowledgeDetail(String requestId) => _channel
      .invokeMethod<void>('acknowledgeDetail', {'requestId': requestId});
  static Future<void> closeDetail(String requestId) =>
      _channel.invokeMethod<void>('closeDetail', {'requestId': requestId});
  static void Function()? onDetailAvailable;
  static Future<Map<Object?, Object?>> photoSettings() async =>
      await _channel.invokeMapMethod<Object?, Object?>('photoSettings') ?? {};
  static Future<void> savePhotoSettings(
          {required bool enabled,
          required String apiKey,
          bool clear = false}) =>
      _channel.invokeMethod<void>('savePhotoSettings',
          {'enabled': enabled, 'apiKey': apiKey, 'clear': clear});

  Future<void> invalidateVocabularyPhotos(List<int> cardIds) async {
    if (cardIds.isEmpty) return;
    try {
      await _channel.invokeMethod<void>(
          'invalidateVocabularyPhotos', {'cardIds': cardIds});
    } on MissingPluginException {
      // The feature is Android-only; desktop tests and other platforms have
      // no native photo cache to invalidate.
    }
  }

  static void registerReviewHandler(
      Future<void> Function(int? cardId) onReviewed,
      {void Function(int ruleId)? onOpenReminder}) {
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'detailAvailable') {
        onDetailAvailable?.call();
        return;
      }
      if (call.method == 'openReminder') {
        final Object? args = call.arguments;
        int ruleId = -1;
        if (args is Map) {
          final Object? raw = args['ruleId'];
          if (raw is int) ruleId = raw;
        }
        onOpenReminder?.call(ruleId);
        return;
      }
      if (call.method != 'reviewed') {
        throw MissingPluginException('不支持的原生回调：${call.method}');
      }
      final Object? args = call.arguments;
      int? cardId;
      if (args is Map) {
        final Object? raw = args['cardId'];
        if (raw is int && raw >= 0) cardId = raw;
      }
      await onReviewed(cardId);
    });
  }

  Future<bool> hasUsageAccess() async => _readBool('hasUsageAccess');

  Future<bool> hasAccessibilityServiceEnabled() async =>
      _readBool('hasAccessibilityServiceEnabled');

  Future<bool> hasOverlayPermission() async =>
      _readBool('hasOverlayPermission');

  Future<bool> hasNotificationPermission() async =>
      _readBool('hasNotificationPermission');

  Future<bool> hasNotificationChannelEnabled() async =>
      _readBool('hasNotificationChannelEnabled');

  Future<bool> isIgnoringBatteryOptimizations() async =>
      _readBool('isIgnoringBatteryOptimizations');

  Future<bool> isMonitoring() async => _readBool('isMonitoring');

  /// 提醒服务是否真的在运行（区别于「用户是否开启过」的偏好状态）。
  Future<bool> isServiceRunning() async => _readBool('isServiceRunning');

  /// 应用状态文件路径（应用私有目录）：大 JSON 直接走文件，绕开 Binder 1MB 上限。
  Future<String> appStatePath() async {
    final String? path = await _channel.invokeMethod<String>('getAppStatePath');
    if (path == null || path.isEmpty) {
      throw StateError('原生接口未返回应用状态文件路径');
    }
    return path;
  }

  /// 监控配置（规则+卡片）文件路径。
  Future<String> monitorConfigPath() async {
    final String? path =
        await _channel.invokeMethod<String>('getMonitorConfigPath');
    if (path == null || path.isEmpty) {
      throw StateError('原生接口未返回监控配置文件路径');
    }
    return path;
  }

  Future<void> startMonitoringFromFile(String path) =>
      _channel.invokeMethod<void>(
        'startMonitoringFromFile',
        <String, Object?>{'path': path},
      );

  Future<void> updateMonitoringConfigFromFile() =>
      _channel.invokeMethod<void>('updateMonitoringConfigFromFile');

  /// 打开系统文件选择器选音频，复制到私有 media 目录并返回文件名（失败返回 null）。
  Future<String?> pickAudioFile() =>
      _channel.invokeMethod<String>('pickAudioFile');

  /// 开机自动启动监控（原生侧持久化，由 BootReceiver 读取）。
  Future<void> setBootAutoStart(bool enabled) async {
    await _channel.invokeMethod<bool>('setBootAutoStart', <String, Object?>{
      'enabled': enabled,
    });
  }

  Future<bool> isBootAutoStart() async {
    final bool? value = await _channel.invokeMethod<bool>('isBootAutoStart');
    return value ?? false;
  }

  /// 立即测试某个广告模式（floating / notification / revive / onOpen / afterMinutes），
  /// 用界面上当前的配置覆盖规则配置，绕过免打扰与随机延迟。
  Future<bool> testAdMode(String mode, Map<String, Object?> config) async {
    final issue = await _channel.invokeMethod<String>('checkCardDatabase');
    if (issue != null) throw StateError(issue);
    final bool? ok = await _channel.invokeMethod<bool>(
      'testAdMode',
      <String, Object?>{
        'mode': mode,
        'config': jsonEncode(config),
      },
    );
    return ok ?? false;
  }

  /// 读取各卡片「已记住」后的复习记录：cardId -> {reviewCount, lastRememberedAt,
  /// intervalMs, nextVisibleAt}。nextVisibleAt 为下次可再次出现的毫秒时间戳，
  /// 供卡片库展示「下次约多久再出现」；旧格式已由原生侧迁移。
  Future<Map<String, Object?>> getRememberedCardRecords() async {
    final String? raw =
        await _channel.invokeMethod<String>('getRememberedCardRecords');
    if (raw == null || raw.trim().isEmpty) return <String, Object?>{};
    final Object? decoded = jsonDecode(raw);
    if (decoded is! Map<Object?, Object?>) return <String, Object?>{};
    return <String, Object?>{
      for (final MapEntry<Object?, Object?> entry in decoded.entries)
        '${entry.key}': entry.value,
    };
  }

  Future<bool> _readBool(String method) async {
    final bool? value = await _channel.invokeMethod<bool>(method);
    if (value == null) throw StateError('原生接口 $method 未返回状态');
    return value;
  }

  Future<void> openUsageSettings() =>
      _channel.invokeMethod<void>('openUsageSettings');

  Future<void> openAccessibilitySettings() =>
      _channel.invokeMethod<void>('openAccessibilitySettings');

  Future<void> openOverlaySettings() =>
      _channel.invokeMethod<void>('openOverlaySettings');

  Future<void> openAdNotificationSettings() =>
      _channel.invokeMethod<void>('openAdNotificationSettings');

  Future<bool> requestNotificationPermission() async =>
      _readBool('requestNotificationPermission');

  Future<void> openBatterySettings() =>
      _channel.invokeMethod<void>('openBatterySettings');

  /// 打开本应用详情页（右上角 ⋮ 里可「允许受限设置 / 解除授权限制」）。
  Future<void> openAppDetailsSettings() =>
      _channel.invokeMethod<void>('openAppDetailsSettings');

  Future<void> stopMonitoring() =>
      _channel.invokeMethod<void>('stopMonitoring');

  Future<List<InstalledApplication>> getInstalledApps() async {
    final List<Object?>? values =
        await _channel.invokeListMethod<Object?>('getInstalledApps');
    if (values == null) throw StateError('原生接口 getInstalledApps 未返回应用列表');
    return values.map<InstalledApplication>((Object? value) {
      if (value is! Map<Object?, Object?>) {
        throw const FormatException('已安装应用数据格式错误');
      }
      final Object? packageName = value['packageName'];
      final Object? label = value['label'];
      if (packageName is! String || label is! String) {
        throw const FormatException('已安装应用缺少包名或名称');
      }
      return InstalledApplication(packageName: packageName, label: label);
    }).toList(growable: false);
  }

  Future<Uint8List> getAppIcon(String packageName) async {
    if (packageName.isEmpty) {
      throw ArgumentError.value(packageName, 'packageName', '应用包名不能为空');
    }
    final Uint8List? icon =
        await _channel.invokeMethod<Uint8List>('getAppIcon', <String, Object?>{
      'packageName': packageName,
    });
    if (icon == null || icon.isEmpty) {
      throw StateError('原生接口 getAppIcon 未返回应用图标');
    }
    return icon;
  }
}
