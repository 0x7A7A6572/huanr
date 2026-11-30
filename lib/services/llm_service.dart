import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 助手使用的 LLM 连接配置（OpenAI 兼容 /chat/completions 协议）。
class LlmConfig {
  LlmConfig({required this.baseUrl, required this.apiKey, required this.model});

  /// 服务根地址，需含版本段，例如 `https://api.example.com/v1`
  /// 或本地 Ollama 的 `http://127.0.0.1:11434/v1`。
  final String baseUrl;
  final String apiKey;
  final String model;

  bool get isReady =>
      baseUrl.startsWith('http') && model.trim().isNotEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
      };

  factory LlmConfig.fromJson(Map<String, Object?> json) => LlmConfig(
        baseUrl: json['baseUrl'] as String? ?? '',
        apiKey: json['apiKey'] as String? ?? '',
        model: json['model'] as String? ?? '',
      );

  static LlmConfig empty() => LlmConfig(baseUrl: '', apiKey: '', model: '');
}

/// 一条对话消息。
class LlmMessage {
  LlmMessage.user(this.content) : role = 'user';
  LlmMessage.assistant(this.content) : role = 'assistant';
  final String role;
  final String content;
}

class LlmException implements Exception {
  LlmException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _ToolCallBuilder {
  String id = '';
  final StringBuffer name = StringBuffer();
  final StringBuffer arguments = StringBuffer();
}

class _ToolCall {
  _ToolCall(this.id, this.name, this.arguments);
  final String id;
  final String name;
  final String arguments;
}

class _StreamResult {
  _StreamResult(this.text, this.toolCalls);
  final String text;
  final List<_ToolCall> toolCalls;
}

/// 极简 OpenAI 兼容客户端：SSE 流式输出 + 函数调用（工具）循环。
/// 不依赖第三方 SDK，兼容各家中转与 Ollama 的 OpenAI 兼容端点。
class LlmService {
  LlmService(this.config);

  final LlmConfig config;
  HttpClient? _httpClient;
  bool closed = false;

  HttpClient get _http =>
      _httpClient ??= HttpClient()
        ..connectionTimeout = const Duration(seconds: 20);

  void close() {
    closed = true;
    _httpClient?.close();
    _httpClient = null;
  }

  Uri get _endpoint {
    final String base = config.baseUrl.endsWith('/')
        ? config.baseUrl.substring(0, config.baseUrl.length - 1)
        : config.baseUrl;
    return Uri.parse('$base/chat/completions');
  }

  /// 发送整段对话并返回助手最终回复。
  ///
  /// 过程中模型可请求调用工具：由 [executeTool] 在本地执行并回填结果，
  /// 最多循环 [maxToolRounds] 轮。[onTextDelta] 持续回调回复文本增量，
  /// [onToolCall] 用于向 UI 报告工具调用。
  Future<String> send({
    required List<LlmMessage> history,
    required String systemPrompt,
    required List<Map<String, Object?>> tools,
    required Future<String> Function(String name, String argumentsJson)
        executeTool,
    void Function(String delta)? onTextDelta,
    void Function(String toolName)? onToolCall,
    int maxToolRounds = 20,
  }) async {
    final List<Map<String, Object?>> messages = <Map<String, Object?>>[
      <String, Object?>{'role': 'system', 'content': systemPrompt},
      ...history.map((LlmMessage message) => <String, Object?>{
              'role': message.role,
              'content': message.content,
            }),
    ];
    for (int round = 0; round < maxToolRounds; round++) {
      final _StreamResult result =
          await _streamOnce(messages, tools, onTextDelta);
      if (result.toolCalls.isEmpty) {
        return result.text;
      }
      for (final _ToolCall call in result.toolCalls) {
        onToolCall?.call(call.name);
      }
      messages.add(<String, Object?>{
        'role': 'assistant',
        'content': result.text,
        'tool_calls': result.toolCalls
            .map((call) => <String, Object?>{
                  'id': call.id,
                  'type': 'function',
                  'function': <String, Object?>{
                    'name': call.name,
                    'arguments': call.arguments,
                  },
                })
            .toList(growable: false),
      });
      for (final _ToolCall call in result.toolCalls) {
        String output;
        try {
          output = await executeTool(call.name, call.arguments);
        } catch (error) {
          output = '工具执行失败：$error';
        }
        messages.add(<String, Object?>{
          'role': 'tool',
          'tool_call_id': call.id,
          'content': output,
        });
      }
    }
    throw LlmException('工具调用轮数超出上限（$maxToolRounds），已中止。');
  }

  /// 非流式单轮补全（供对话压缩等内部任务使用）。
  Future<String> complete({
    required String systemPrompt,
    required String userPrompt,
  }) async {
    final HttpClientRequest request = await _http.openUrl('POST', _endpoint);
    final List<int> bodyBytes = utf8.encode(jsonEncode(<String, Object?>{
      'model': config.model,
      'messages': <Map<String, Object?>>[
        <String, Object?>{'role': 'system', 'content': systemPrompt},
        <String, Object?>{'role': 'user', 'content': userPrompt},
      ],
      'stream': false,
    }));
    request.headers.set(HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8');
    request.headers.set(HttpHeaders.authorizationHeader,
        'Bearer ${config.apiKey}');
    request.headers.set(HttpHeaders.contentLengthHeader, bodyBytes.length);
    request.add(bodyBytes);
    final HttpClientResponse response = await request.close();
    final String body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw LlmException(
          '接口返回 ${response.statusCode}：${_briefError(body)}');
    }
    final Object? decoded = jsonDecode(body);
    if (decoded is! Map<String, Object?>) {
      throw LlmException('响应格式无法解析。');
    }
    final Object? choices = decoded['choices'];
    if (choices is List<Object?> &&
        choices.isNotEmpty &&
        choices.first is Map<String, Object?>) {
      final Object? message =
          (choices.first as Map<String, Object?>)['message'];
      if (message is Map<String, Object?> && message['content'] is String) {
        return message['content']! as String;
      }
    }
    throw LlmException('响应中没有回复内容。');
  }

  Future<_StreamResult> _streamOnce(List<Map<String, Object?>> messages,
      List<Map<String, Object?>> tools, void Function(String delta)? onTextDelta) async {
    final HttpClientRequest request = await _http.openUrl('POST', _endpoint);
    // dart:io 的 request.write 默认 Latin-1，中文会抛
    // "Contains invalid characters"——必须显式按 UTF-8 字节写入。
    final List<int> bodyBytes =
        utf8.encode(jsonEncode(<String, Object?>{
      'model': config.model,
      'messages': messages,
      'stream': true,
      if (tools.isNotEmpty) 'tools': tools,
    }));
    request.headers.set(HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8');
    request.headers.set(HttpHeaders.authorizationHeader,
        'Bearer ${config.apiKey}');
    request.headers.set(HttpHeaders.contentLengthHeader, bodyBytes.length);
    request.add(bodyBytes);
    final HttpClientResponse response = await request.close();
    if (response.statusCode != 200) {
      final String body =
          await response.transform(utf8.decoder).join();
      throw LlmException(
          '接口返回 ${response.statusCode}：${_briefError(body)}');
    }
    final StringBuffer textBuffer = StringBuffer();
    final List<_ToolCallBuilder> toolBuilders = <_ToolCallBuilder>[];
    await for (final String line
        in response.transform(utf8.decoder).transform(const LineSplitter())) {
      if (closed) throw LlmException('请求已取消');
      final String trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final String payload = trimmed.substring(5).trim();
      if (payload == '[DONE]') break;
      Object? decoded;
      try {
        decoded = jsonDecode(payload);
      } catch (_) {
        continue;
      }
      if (decoded is! Map<String, Object?>) continue;
      final Object? choices = decoded['choices'];
      if (choices is! List<Object?> || choices.isEmpty) continue;
      final Object? deltaObject =
          (choices.first as Map<String, Object?>)['delta'];
      if (deltaObject is! Map<String, Object?>) continue;
      final Object? content = deltaObject['content'];
      if (content is String && content.isNotEmpty) {
        textBuffer.write(content);
        onTextDelta?.call(content);
      }
      final Object? toolDeltas = deltaObject['tool_calls'];
      if (toolDeltas is List<Object?>) {
        for (final Object? item in toolDeltas) {
          if (item is! Map<String, Object?>) continue;
          final int index = (item['index'] as num?)?.toInt() ?? 0;
          while (toolBuilders.length <= index) {
            toolBuilders.add(_ToolCallBuilder());
          }
          final _ToolCallBuilder builder = toolBuilders[index];
          final Object? id = item['id'];
          if (id is String && id.isNotEmpty) builder.id = id;
          final Object? function = item['function'];
          if (function is Map<String, Object?>) {
            final Object? name = function['name'];
            if (name is String && name.isNotEmpty) builder.name.write(name);
            final Object? arguments = function['arguments'];
            if (arguments is String) builder.arguments.write(arguments);
          }
        }
      }
    }
    final List<_ToolCall> toolCalls = <_ToolCall>[
      for (final _ToolCallBuilder builder in toolBuilders)
        if (builder.name.isNotEmpty)
          _ToolCall(
            builder.id.isEmpty ? 'call_${builder.hashCode}' : builder.id,
            builder.name.toString(),
            builder.arguments.toString(),
          ),
    ];
    return _StreamResult(textBuffer.toString(), toolCalls);
  }

  String _briefError(String body) {
    final String compact = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.length > 220 ? '${compact.substring(0, 220)}…' : compact;
  }
}
