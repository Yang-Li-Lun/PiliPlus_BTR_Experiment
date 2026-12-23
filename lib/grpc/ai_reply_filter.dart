import 'dart:io' show Platform;

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/utils/opencc_characters.dart' show foldChinese;
import 'package:fixnum/fixnum.dart' show Int64;

final useTraditionalReplyText = RegExp(
  r'^zh[-_](Hant|TW|HK|MO)',
  caseSensitive: false,
).hasMatch(Platform.localeName);

const defaultAiReplyWords = '大肥魚\n肥魚\n鯨魚\n大肥鯨\n鯨魚娘\n本鯨\n本魚\n本肥魚\n主人';

class AiReplyWords {
  AiReplyWords(String text) {
    final unique = <String, String>{};
    for (final line in text.split('\n')) {
      final word = line.trim();
      if (word.isNotEmpty) unique.putIfAbsent(foldChinese(word), () => word);
    }
    textValue = unique.values.join('\n');
    _terms = unique.keys.toList(growable: false);
  }

  late final String textValue;
  late final List<String> _terms;

  bool matches(String message) {
    if (message.isEmpty || _terms.isEmpty) return false;
    final folded = foldChinese(message);
    return _terms.any(folded.contains);
  }
}

class AiReplyCounter {
  AiReplyCounter(this.onChanged);
  final void Function(int) onChanged;
  final _ids = <Int64>{};

  bool matches(ReplyInfo reply, AiReplyWords words) {
    if (!isAiReply(reply, words)) return false;
    if (_ids.add(reply.id)) onChanged(_ids.length);
    return true;
  }

  void reset() {
    if (_ids.isEmpty) return;
    _ids.clear();
    onChanged(0);
  }
}

String aiReplyCountLabel(int count) {
  if (count == 0) return '';
  return useTraditionalReplyText ? '已過濾 $count 則' : '已过滤 $count 条';
}

final _fishName = RegExp('肥[鱼魚]');
final _emailChar = RegExp(r'[\w.+-]');
final _nameChar = RegExp(r'[\w\u3400-\u9fff-]');
final _replyPrefix = RegExp(r'^\s*回[复覆復]\s*@[^:：\n]{1,40}[:：]\s*');

bool isAiReply(ReplyInfo reply, AiReplyWords words) {
  final author = reply.member.name;
  if (_fishName.hasMatch(author) || words.matches(author)) return true;
  final content = reply.content;
  // The cup rules inspect the full text. Only the separate @ rule skips quotes.
  if (words.matches(content.message)) return true;
  if (content.atNameToMid.isEmpty) return false;
  final body = content.message.replaceFirst(_replyPrefix, '');
  for (final name in content.atNameToMid.keys) {
    if (!_fishName.hasMatch(name)) continue;
    final mention = '@$name';
    var start = body.indexOf(mention);
    while (start >= 0) {
      final end = start + mention.length;
      if ((start == 0 || !_emailChar.hasMatch(body[start - 1])) &&
          (end == body.length || !_nameChar.hasMatch(body[end]))) {
        return true;
      }
      start = body.indexOf(mention, end);
    }
  }
  return false;
}
