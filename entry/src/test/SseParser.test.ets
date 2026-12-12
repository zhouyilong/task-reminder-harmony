import { describe, expect, it } from '@ohos/hypium';
import { util } from '@kit.ArkTS';
import { InventoryEventPayload } from '../main/ets/models/inventoryModels';
import { SseDecoder, SseLineParser } from '../main/ets/services/sync/sseParser';

// 本地运行器的系统 TextDecoder 返回空串。只替代字节解码，让解析器仍处理真实分片和换行。
class LocalUtf8Decoder implements SseDecoder {
  private pending: string = '';
  private remaining: number = 0;

  decodeToString(input: Uint8Array, options: util.DecodeToStringOptions): string {
    let output = '';
    for (const byte of input) {
      if (this.remaining === 0) {
        this.remaining = byte < 0x80 ? 1 : byte < 0xe0 ? 2 : byte < 0xf0 ? 3 : 4;
      }
      this.pending += '%' + byte.toString(16).padStart(2, '0');
      if (--this.remaining === 0) {
        output += decodeURIComponent(this.pending);
        this.pending = '';
      }
    }
    if (!options.stream && this.remaining > 0) {
      throw new Error('UTF-8 分片未完整解码');
    }
    return output;
  }
}

function localDecoder(): SseDecoder {
  return new LocalUtf8Decoder();
}

export default function sseParserTest(): void {
  describe('SseParser', () => {
    it('reassemblesChineseAndEmojiSplitAtEveryUtf8Byte', 0, () => {
      const parser = new SseLineParser(undefined, localDecoder);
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

    it('discardsIncompleteUtf8WhenResettingTheStream', 0, () => {
      const parser = new SseLineParser(undefined, localDecoder);
      expect(parser.pushChunk(new Uint8Array([0xf0, 0x9f])).length).assertEqual(0);
      parser.reset();
      parser.pushText('data: ');
      const frames = parser.pushChunk(new Uint8Array([0x41, 0xc2, 0xa2, 0x0a, 0x0a]));
      expect(frames.length).assertEqual(1);
      expect(frames[0].data).assertEqual('A¢');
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

    it('parses split inventory frames and preserves null spaceId for invitations', 0, (): void => {
      const parser = new SseLineParser();
      expect(parser.pushText('event: inventory\ndata: {"spaceId":"family-').length).assertEqual(0);
      const frames = parser.pushText('1","seq":7,"kind":"data"}\n\nevent: inventory\n' +
        'data: {"spaceId":null,"seq":0,"kind":"invite"}\n\n');
      expect(frames.length).assertEqual(2);
      expect(frames[0].event).assertEqual('inventory');
      const changed = JSON.parse(frames[0].data) as InventoryEventPayload;
      expect(changed.spaceId).assertEqual('family-1');
      expect(changed.seq).assertEqual(7);
      expect(changed.kind).assertEqual('data');
      expect(frames[1].event).assertEqual('inventory');
      const invited = JSON.parse(frames[1].data) as InventoryEventPayload;
      expect(invited.spaceId).assertNull();
      expect(invited.kind).assertEqual('invite');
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
      }, localDecoder);
      expect(parser.pushChunk(new Uint8Array([58, 32, 112, 105, 110, 103, 10, 10])).length).assertEqual(0);
      expect(parser.pushChunk(new Uint8Array([0xe4])).length).assertEqual(0);
      expect(parser.pushChunk(new Uint8Array(0)).length).assertEqual(0);
      expect(parser.pushText('').length).assertEqual(0);
      expect(activityCount).assertEqual(2);
    });
  });
}
