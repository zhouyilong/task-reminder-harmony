import { describe, expect, it } from '@ohos/hypium';
import { SseLineParser } from '../../../main/ets/services/sync/sseParser';

export default function sseParserTest(): void {
  describe('SseParserDevice', (): void => {
    it('reassemblesChineseAndEmojiSplitAtEveryUtf8Byte', 0, (): void => {
      // 使用生产环境默认解码器，连同 SSE 字段和换行一起逐字节送入。
      const parser = new SseLineParser();
      const bytes = new Uint8Array([
        0x65, 0x76, 0x65, 0x6e, 0x74, 0x3a, 0x20, 0x63, 0x68, 0x61, 0x74, 0x0a,
        0x64, 0x61, 0x74, 0x61, 0x3a, 0x20,
        0xe4, 0xb8, 0xad, 0xe6, 0x96, 0x87, 0xf0, 0x9f, 0x98, 0x80, 0x0a, 0x0a
      ]);
      for (let index = 0; index < bytes.length - 1; index++) {
        expect(parser.pushChunk(bytes.slice(index, index + 1)).length).assertEqual(0);
      }
      const frames = parser.pushChunk(bytes.slice(-1).buffer as ArrayBuffer);
      expect(frames.length).assertEqual(1);
      expect(frames[0].event).assertEqual('chat');
      expect(frames[0].data).assertEqual('中文😀');
    });
  });
}
