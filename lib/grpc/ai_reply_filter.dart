import 'dart:io' show Platform;

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:fixnum/fixnum.dart' show Int64;

final useTraditionalReplyText = RegExp(
  r'^zh[-_](Hant|TW|HK|MO)',
  caseSensitive: false,
).hasMatch(Platform.localeName);

class AiReplyCounter {
  AiReplyCounter(this.onChanged);
  final void Function(int) onChanged;
  final _ids = <Int64>{};

  bool matches(ReplyInfo reply) {
    if (!isAiReply(reply)) return false;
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

bool isAiReply(ReplyInfo reply) {
  if (_fishName.hasMatch(reply.member.name)) return true;
  final content = reply.content;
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
