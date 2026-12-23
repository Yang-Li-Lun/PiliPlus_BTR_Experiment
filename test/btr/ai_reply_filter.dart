import 'package:PiliPlus/grpc/ai_reply_filter.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:fixnum/fixnum.dart';

void main() {
  void check(bool ok) {
    if (!ok) throw StateError('Unexpected AI reply decision');
  }

  bool matches(String text, {String author = '', String? mention}) {
    final content = Content(message: text);
    if (mention != null) content.atNameToMid[mention] = Int64.ONE;
    return isAiReply(
      ReplyInfo(
        member: Member(name: author),
        content: content,
      ),
    );
  }

  {
    check(matches('你好', author: '大肥鱼助手'));
    check(matches('', author: '大肥魚'));
    check(matches('請問 @大肥魚 這是什麼', mention: '大肥魚'));
    check(matches('回复 @大肥鱼 : @大肥鱼 再说一次', mention: '大肥鱼'));
  }

  {
    check(!(matches('主人說鯨魚和大肥魚')));
    check(!matches('abc@大肥魚.com', mention: '大肥魚'));
    check(!matches('回復 @大肥魚: 謝謝', mention: '大肥魚'));
    check(matches('@大肥鱼，解答', mention: '大肥鱼'));
    check(!(matches('@朋友 看看', mention: '朋友')));
    check(!(matches(' 回复 @大肥鱼 : 你好', mention: '大肥鱼')));
    check(!(matches('回覆 @大肥魚：你好', mention: '大肥魚')));
    check(!(matches('@大肥魚粉絲', mention: '大肥魚')));
    check(!(isAiReply(ReplyInfo())));
  }
}
