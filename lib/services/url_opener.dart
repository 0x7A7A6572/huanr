import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// 项目 GitHub 仓库地址（「我的」页 GitHub 入口使用）。
const String huanriGitHubUrl = 'https://github.com/0x7A7A6572/huanr';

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

/// 跳转外部链接前先提示，用户确认后再离开 App。
Future<bool> confirmAndOpenUrl(BuildContext context, String url) async {
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      title: const Text('即将打开外部链接'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            url,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: mediaMuted),
          ),
          const SizedBox(height: 10),
          const Text('将离开「广告学习法」，用浏览器或对应 App 打开。',
              style: TextStyle(fontSize: 13)),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('打开'),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  return openExternalUrl(url);
}

const Color mediaMuted = Color(0xFF8A9B99);
