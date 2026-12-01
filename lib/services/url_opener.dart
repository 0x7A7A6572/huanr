import 'package:url_launcher/url_launcher.dart';

/// 用系统能力打开外部链接（浏览器 / 对应 App）。
Future<bool> openExternalUrl(String url) async {
  final String trimmed = url.trim();
  final Uri? uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme) return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
