import 'package:material_ui/material_ui.dart';
import '../services/android_bridge.dart';
import '../app_theme.dart';

/// Credentials never pass through app-state exports or monitor configuration.
class PhotoSettingsPage extends StatefulWidget {
  const PhotoSettingsPage({super.key});
  @override
  State<PhotoSettingsPage> createState() => _PhotoSettingsPageState();
}

class _PhotoSettingsPageState extends State<PhotoSettingsPage> {
  final keyInput = TextEditingController();
  bool enabled = false, configured = false, saving = false;
  String? status;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final settings = await AndroidBridge.photoSettings();
      if (mounted) {
        setState(() {
          enabled = settings['enabled'] == true;
          configured = settings['configured'] == true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => status = '无法读取本机配置');
    }
  }

  @override
  void dispose() {
    keyInput.dispose();
    super.dispose();
  }

  Future<void> _save({bool clear = false}) async {
    setState(() => saving = true);
    try {
      await AndroidBridge.savePhotoSettings(
          enabled: clear ? false : enabled,
          apiKey: keyInput.text.trim(),
          clear: clear);
      keyInput.clear();
      await _load();
      if (mounted) {
        setState(() => status = clear
            ? '已清除本机Key与配图缓存'
            : !configured
                ? '未配置Key，配图保持无图；其余功能不受影响'
                : !enabled
                    ? '已关闭配图并清除缓存'
                    : '已保存；后台有界预取，未缓存时自动无图显示');
      }
    } catch (_) {
      if (mounted) setState(() => status = '保存失败，请重试');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('词汇配图')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SwitchListTile(
            title: const Text('启用词汇配图'),
            subtitle: const Text('仅具体英文词汇；无合适图片自动无图'),
            value: enabled,
            onChanged:
                saving ? null : (value) => setState(() => enabled = value)),
        const SizedBox(height: 16),
        TextField(
            controller: keyInput,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
                labelText: 'Pexels API Key（仅本机保存）',
                hintText: configured ? '已配置；留空保留原Key' : '请自行在Pexels申请Key')),
        const SizedBox(height: 16),
        const Text(
            '仅向 Pexels 发送经过匹配的英文单词与具体释义线索，不发送整段资料。API需要联网；广告出现时不等待网络。默认关闭，关闭即停止使用缓存。',
            style: TextStyle(fontSize: 13, color: muted)),
        const SizedBox(height: 12),
        const Text(
            'Photos provided by Pexels · 图片作者与来源链接随图展示。图片仅作词义辅助，不代表释义证明；没有适配图不强行配图。',
            style: TextStyle(fontSize: 12, color: muted)),
        if (status != null)
          Padding(
              padding: const EdgeInsets.only(top: 12), child: Text(status!)),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: saving ? null : () => _save(),
            child: const Text('保存本机设置')),
        TextButton(
            onPressed: saving ? null : () => _save(clear: true),
            child: const Text('清除Key与图片缓存')),
      ]));
}
