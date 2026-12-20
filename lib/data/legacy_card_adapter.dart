import '../domain/models.dart';

/// Historical application backups used front/back; only this migration boundary
/// understands them. Preserve the old reader's exact behavior for hidden answers.
StudyCard readLegacyCard(Map<String, Object?> json) {
  if (json['content'] is String) return StudyCard.fromJson(json);
  final source = json['front'];
  final answer = json['back'];
  return StudyCard.fromJson({
    ...json,
    'content': composeAnswerContent(source is String ? source : '',
        answer: answer is String ? answer : ''),
  });
}
