import 'package:PiliPlus/grpc/ai_reply_filter.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:fixnum/fixnum.dart';

void main() {
  void check(bool ok) {
    if (!ok) throw StateError('Unexpected AI reply decision');
  }

  final defaults = AiReplyWords(defaultAiReplyWords);
  final empty = AiReplyWords('  \n');
  bool matches(
    String text, {
    String author = '',
    String? mention,
    AiReplyWords? words,
  }) {
    final content = Content(message: text);
    if (mention != null) content.atNameToMid[mention] = Int64.ONE;
    return isAiReply(
      ReplyInfo(
        member: Member(name: author),
        content: content,
      ),
      words ?? defaults,
    );
  }

  {
    check(matches('你好', author: '大肥鱼助手'));
    check(matches('', author: '大肥魚'));
    check(matches('請問 @大肥魚 這是什麼', mention: '大肥魚'));
    check(matches('回复 @大肥鱼 : @大肥鱼 再说一次', mention: '大肥鱼'));
  }

  {
    check(matches('主人說鯨魚和大肥魚'));
    for (final word in [
      '大肥魚',
      '肥魚',
      '鯨魚',
      '大肥鯨',
      '鯨魚娘',
      '本鯨',
      '本魚',
      '本肥魚',
      '主人',
    ]) {
      check(defaults.textValue.split('\n').contains(word));
      check(matches('提到$word。'));
      check(matches(word.replaceAll('鯨', '鲸').replaceAll('魚', '鱼')));
    }
    check(matches('鯨鱼'));
    check(!matches('魚、鲸：「正常留言」', author: '小鯨'));
    check(matches('早安', author: '鲸鱼娘'));
    check(!matches('早安', author: '鯨魚娘', words: empty));
    check(matches('回復 @大肥魚: 謝謝', mention: '大肥魚'));
    check(!matches('abc@大肥魚.com', mention: '大肥魚', words: empty));
    check(!matches('回復 @大肥魚: 謝謝', mention: '大肥魚', words: empty));
    check(matches('@大肥鱼，解答', mention: '大肥鱼'));
    check(!(matches('@朋友 看看', mention: '朋友')));
    check(!matches(' 回复 @大肥鱼 : 你好', mention: '大肥鱼', words: empty));
    check(!matches('回覆 @大肥魚：你好', mention: '大肥魚', words: empty));
    check(!matches('@大肥魚粉絲', mention: '大肥魚', words: empty));
    check(!isAiReply(ReplyInfo(), defaults));
    check(!matches('主人和鯨魚', words: empty));
    check(matches('你好', author: '大肥鱼', words: empty));
    check(matches('@大肥魚 請問', mention: '大肥魚', words: empty));
    check(matches('回复 @大肥鱼 : @大肥鱼 再说一次', mention: '大肥鱼', words: empty));
    final custom = AiReplyWords(' 機器人 \r\n机器人\n测试\nA.*B\n\n');
    check(custom.textValue == '機器人\n测试\nA.*B');
    check(matches('你好', author: '小机器人助手', words: custom));
    check(matches('', author: '測試帳號', words: custom));
    check(matches('早安', author: '測试員', words: custom));
    check(!matches('早安', author: '機器人', words: empty));
    check(!matches('早安', author: '普通用戶', words: custom));
    check(matches('机器人', words: custom));
    check(matches('測試', words: custom));
    check(matches('a.*b', words: custom));
    check(!matches('axb', words: custom));
    check(!matches('主人', words: custom));
    check(AiReplyWords(custom.textValue).matches('測试'));
  }

  final updates = <int>[];
  final counter = AiReplyCounter(updates.add);
  final author = Member(name: '大肥魚');
  final reply = ReplyInfo(id: Int64.ONE, member: author);
  check(!counter.matches(ReplyInfo(id: Int64(9)), defaults));
  check(updates.isEmpty);
  check(counter.matches(reply, defaults));
  check(counter.matches(ReplyInfo(id: Int64.ONE, member: author), defaults));
  check(updates.join(',') == '1');
  final call = Content(message: '@大肥鱼 看看');
  call.atNameToMid['大肥鱼'] = Int64.ONE;
  check(counter.matches(ReplyInfo(id: Int64(2), content: call), defaults));
  check(updates.join(',') == '1,2');
  counter.reset();
  check(updates.last == 0);
  check(counter.matches(reply, defaults));
  check(
    counter.matches(
      ReplyInfo(
        id: Int64(3),
        member: Member(name: '鲸鱼娘'),
        content: Content(message: '主人'),
      ),
      defaults,
    ),
  );
  check(updates.join(',') == '1,2,0,1,2');
  check(aiReplyCountLabel(0) == '');
  check(
    aiReplyCountLabel(2) == (useTraditionalReplyText ? '已過濾 2 則' : '已过滤 2 条'),
  );
}
