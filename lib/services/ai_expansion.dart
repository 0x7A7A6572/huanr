import '../domain/models.dart';
import 'llm_service.dart';

/// 「AI 拓展知识」：围绕一条学习资料，补充可迁移的知识网络。
///
/// 复用助手页同一套 OpenAI 兼容接口配置（存在 [HuanriStore.llmConfigJson]），
/// 所以不需要额外的账号或密钥。
class AiExpansionService {
  AiExpansionService._();

  /// 系统提示词：约束输出结构与长度，保证手机上能一屏读完。
  static const String systemPrompt = '''
你是「广告学习法」App 里的学习拓展助手。用户正在复习一条学习资料，你要围绕这条资料补充**可迁移的拓展知识**，帮他把孤立的知识点挂到知识网络上。

输出要求：
1. 用简体中文，Markdown 格式，直接输出正文，不要整段包代码块。
2. 固定分四节，每节一个二级标题（用 `##`）：
   - `## 延伸概念`：2-4 条相关的概念或术语，每条一句话说清它和本条资料的关系。
   - `## 具体例子`：1-2 个贴近日常、考试或工作场景的具体例子。
   - `## 易错点`：1-3 条容易记错、混淆或用错的地方。
   - `## 一句话记忆`：一句好记的总结或口诀。
3. 总长度控制在 400 字以内，手机一屏能读完。
4. 不要写开场白、客套话，也不要写「以下是拓展知识」这类前缀，直接从第一个小标题开始。
5. 资料里没有的信息不要编造；不确定的地方用「通常」「一般来说」这类措辞。
''';

  /// 拼出这条资料的上下文。
  static String buildUserPrompt(StudyCard card) {
    final StringBuffer buffer = StringBuffer();
    buffer.writeln('标签：${card.tag.isEmpty ? '未分类' : card.tag}');
    buffer.writeln('内容：${card.content.trim()}');
    return buffer.toString();
  }

  /// 请求 AI 拓展一条资料。
  ///
  /// [onDelta] 会持续收到流式文本增量，调用方可以边收边渲染。
  static Future<String> expand({
    required LlmConfig config,
    required StudyCard card,
    void Function(String delta)? onDelta,
  }) async {
    final LlmService service = LlmService(config);
    try {
      return await service.send(
        history: <LlmMessage>[LlmMessage.user(buildUserPrompt(card))],
        systemPrompt: systemPrompt,
        tools: const <Map<String, Object?>>[],
        executeTool: (String name, String arguments) async => '',
        onTextDelta: onDelta,
      );
    } finally {
      service.close();
    }
  }
}
