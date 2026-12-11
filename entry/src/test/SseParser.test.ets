import { describe, expect, it } from '@ohos/hypium';
import { SseLineParser } from '../main/ets/services/sync/sseParser';

export default function sseParserTest(): void {
  describe('SseParser', () => {
    it('reassemblesChineseAndEmojiSplitAtEveryUtf8Byte', 0, () => {
      const parser = new SseLineParser();
      expect(parser.pushText('event: chat\ndata: ').length).assertEqual(0);
      const bytes = new Uint8Array([0xe4, 0xb8, 0xad, 0xe6, 0x96, 0x87, 0xf0, 0x9f, 0x98, 0x80]);
      for (let index = 0; index < bytes.length; index++) {
        expect(parser.pushChunk(bytes.slice(index, index + 1)).length).assertEqual(0);
      }
      const delimiters = new ArrayBuffer(2);
      new Uint8Array(delimiters).fill(10);
      const frames = parser.pushChunk(delimiters);
      expect(frames.length).assertEqual(1);
      expect(frames[0].event).assertEqual('chat');
      expect(frames[0].data).assertEqual('中文😀');
    });

    it('parsesMultilineDataAndMixedLineEndings', 0, () => {
      const parser = new SseLineParser();
      expect(parser.pushText('\uFEFFevent: chat\r').length).assertEqual(0);
      expect(parser.pushText('\ndata:  第一行\r\ndata:第二').length).assertEqual(0);
      const frames = parser.pushText('行\n\ndata: sync\r\r');
      expect(frames.length).assertEqual(2);
      expect(frames[0].event).assertEqual('chat');
      expect(frames[0].data).assertEqual(' 第一行\n第二行');
      expect(frames[1].event).assertEqual('message');
      expect(frames[1].data).assertEqual('sync');
    });

    it('parsesWorkbenchCatalogVersionInASeparateFrame', 0, () => {
      const parser = new SseLineParser();
      expect(parser.pushText('event: workbench\r\ndata: {"catalog').length).assertEqual(0);
      const frames = parser.pushText('Version":42}\r\n\r\nevent: resync\ndata: {}\n\n');
      expect(frames.length).assertEqual(2);
      expect(frames[0].event).assertEqual('workbench');
      expect(frames[0].data).assertEqual('{"catalogVersion":42}');
      expect(frames[1].event).assertEqual('resync');
    });

    it('ignoresHeartbeatsAndClearsBufferedDataAfterReset', 0, () => {
      const parser = new SseLineParser();
      expect(parser.pushText(': heartbeat\n\nevent: ignored\n\n').length).assertEqual(0);
      expect(parser.pushText('event: chat\ndata: unfinished').length).assertEqual(0);
      parser.reset();
      const frames = parser.pushText('id: 7\nretry: 5000\ndata\n\n');
      expect(frames.length).assertEqual(1);
      expect(frames[0].event).assertEqual('message');
      expect(frames[0].data).assertEqual('');
    });

    it('reportsActivityForPingAndPartialUtf8WithoutADataFrame', 0, () => {
      let activityCount = 0;
      const parser = new SseLineParser((): void => {
        activityCount++;
      });
      expect(parser.pushChunk(new Uint8Array([58, 32, 112, 105, 110, 103, 10, 10])).length).assertEqual(0);
      expect(parser.pushChunk(new Uint8Array([0xe4])).length).assertEqual(0);
      expect(parser.pushChunk(new Uint8Array(0)).length).assertEqual(0);
      expect(parser.pushText('').length).assertEqual(0);
      expect(activityCount).assertEqual(2);
    });
  });
}
