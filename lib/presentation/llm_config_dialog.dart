import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../data/huanri_store.dart';
import '../services/llm_service.dart';
import 'orca_input.dart';

/// 读取本机保存的模型配置（助手页与「AI 拓展知识」共用同一份）。
LlmConfig readLlmConfig(HuanriStore store) {
  if (store.llmConfigJson.isEmpty) return LlmConfig.empty();
  try {
    final Object? decoded = jsonDecode(store.llmConfigJson);
    if (decoded is Map<String, Object?>) return LlmConfig.fromJson(decoded);
  } catch (_) {}
  return LlmConfig.empty();
}

/// 模型配置弹窗：助手页与「AI 拓展知识」共用一套，配置只存在本机。
Future<void> showLlmConfigDialog(
    BuildContext context, HuanriStore store) async {
  final LlmConfig current = readLlmConfig(store);
  final TextEditingController baseUrl =
      TextEditingController(text: current.baseUrl);
  final TextEditingController apiKey =
      TextEditingController(text: current.apiKey);
  final TextEditingController model =
      TextEditingController(text: current.model);
  final bool? saved = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: const Text('模型配置'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('接口地址（OpenAI 兼容）',
              style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 6),
          OrcaInput(
            controller: baseUrl,
            hintText: 'https://api.example.com/v1',
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 12),
          const Text('API Key',
              style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 6),
          OrcaInput(
            controller: apiKey,
            obscureText: true,
            hintText: '本地 Ollama 可留空',
          ),
          const SizedBox(height: 12),
          const Text('模型名称',
              style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 6),
          OrcaInput(
            controller: model,
            hintText: '例如 deepseek-chat',
          ),
          const SizedBox(height: 8),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text('配置只保存在本机。接口需兼容 OpenAI /chat/completions 协议。',
                style: TextStyle(fontSize: 12, color: muted)),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消')),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存')),
      ],
    ),
  );
  final LlmConfig updated = LlmConfig(
    baseUrl: baseUrl.text.trim(),
    apiKey: apiKey.text.trim(),
    model: model.text.trim(),
  );
  baseUrl.dispose();
  apiKey.dispose();
  model.dispose();
  if (saved != true) return;
  await store.saveLlmConfig(jsonEncode(updated.toJson()));
}
