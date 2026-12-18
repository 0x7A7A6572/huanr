import 'dart:convert';
import 'dart:io';

/// Streaming top-level JSON decoder. Array elements are decoded one at a time;
/// even legacy inline cards never become one giant String or List.
class LegacyJsonEntry {
  LegacyJsonEntry(this.key, this.value, this.index);
  final String key;
  final Object? value;
  final int? index;
}

Stream<LegacyJsonEntry> readLegacyJson(File file) async* {
  String key = '';
  StringBuffer token = StringBuffer();
  var phase = 0; // 0 key, 1 colon, 2 value, 3 array elements, 4 separator
  var depth = 0;
  var quoted = false;
  var escaped = false;
  var started = false;
  var arrayIndex = 0;
  await for (final chunk in file.openRead().transform(utf8.decoder)) {
    for (final unit in chunk.codeUnits) {
      final ch = String.fromCharCode(unit);
      if (phase == 0) {
        if (!started) {
          if (ch == '"') {
            started = true;
            token.write(ch);
            quoted = true;
          }
          continue;
        }
        token.write(ch);
        if (escaped) {
          escaped = false;
          continue;
        }
        if (ch == '\\') {
          escaped = true;
          continue;
        }
        if (ch == '"') {
          key = jsonDecode(token.toString()) as String;
          token = StringBuffer();
          started = false;
          quoted = false;
          phase = 1;
        }
        continue;
      }
      if (phase == 1) {
        if (ch == ':') phase = 2;
        continue;
      }
      if (phase == 4) {
        if (ch == ',') phase = 0;
        continue;
      }
      if (!started) {
        if (ch.trim().isEmpty) continue;
        if (phase == 2 && ch == '[') {
          phase = 3;
          arrayIndex = 0;
          continue;
        }
        if (phase == 3 && ch == ']') {
          phase = 4;
          continue;
        }
        if (phase == 3 && ch == ',') continue;
        started = true;
        depth = 0;
        quoted = false;
        escaped = false;
      }
      // Delimiters outside nested values terminate scalars or array elements.
      if (!quoted && depth == 0 && (ch == ',' || ch == ']' || ch == '}')) {
        final raw = token.toString().trim();
        if (raw.isNotEmpty) {
          yield LegacyJsonEntry(
              key, jsonDecode(raw), phase == 3 ? arrayIndex++ : null);
        }
        token = StringBuffer();
        started = false;
        if (phase == 2) {
          phase = ch == ',' ? 0 : 4;
        } else if (ch == ']') {
          phase = 4;
        }
        continue;
      }
      token.write(ch);
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (ch == '\\') {
          escaped = true;
        } else if (ch == '"') {
          quoted = false;
        }
      } else {
        if (ch == '"') {
          quoted = true;
        } else if (ch == '{' || ch == '[') {
          depth++;
        } else if (ch == '}' || ch == ']') {
          depth--;
        }
      }
    }
  }
  if (quoted || depth != 0 || token.toString().trim().isNotEmpty) {
    throw const FormatException('旧JSON文件不完整，保留原文件并停止迁移');
  }
}
