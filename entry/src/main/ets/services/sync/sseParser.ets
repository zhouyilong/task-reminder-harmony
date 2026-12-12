import { util } from '@kit.ArkTS';

export interface SseFrame {
  event: string;
  data: string;
}

const STREAM_OPTIONS: util.DecodeToStringOptions = { stream: true };

export interface SseDecoder {
  decodeToString(input: Uint8Array, options: util.DecodeToStringOptions): string;
}

function createUtf8Decoder(): SseDecoder {
  return util.TextDecoder.create('utf-8');
}

export class SseLineParser {
  private readonly createDecoder: () => SseDecoder;
  private decoder: SseDecoder;
  private line: string = '';
  private eventName: string = '';
  private dataLines: string[] = [];
  private skipLf: boolean = false;
  private atStart: boolean = true;
  private readonly onActivity?: () => void;

  constructor(onActivity?: () => void, createDecoder: () => SseDecoder = createUtf8Decoder) {
    this.onActivity = onActivity;
    this.createDecoder = createDecoder;
    this.decoder = createDecoder();
  }

  pushChunk(chunk: Uint8Array | ArrayBuffer): SseFrame[] {
    const bytes = chunk instanceof Uint8Array ? chunk : new Uint8Array(chunk);
    if (bytes.length === 0) {
      return [];
    }
    // Count incoming bytes before decoding, including comments and partial UTF-8.
    this.onActivity?.();
    return this.parseText(this.decoder.decodeToString(bytes, STREAM_OPTIONS));
  }

  pushText(text: string): SseFrame[] {
    if (text.length === 0) {
      return [];
    }
    this.onActivity?.();
    return this.parseText(text);
  }

  private parseText(text: string): SseFrame[] {
    const frames: SseFrame[] = [];
    if (text.length === 0) {
      return frames;
    }
    let start = 0;
    if (this.atStart) {
      this.atStart = false;
      start = text.charCodeAt(0) === 0xfeff ? 1 : 0;
    }
    if (start === text.length) {
      return frames;
    }
    if (this.skipLf && text.charAt(start) === '\n') {
      start++;
    }
    this.skipLf = false;
    for (let index = start; index < text.length; index++) {
      const char = text.charAt(index);
      if (char !== '\n' && char !== '\r') {
        continue;
      }
      this.readLine(this.line + text.slice(start, index), frames);
      this.line = '';
      if (char === '\r') {
        if (text.charAt(index + 1) === '\n') {
          index++;
        } else if (index + 1 === text.length) {
          this.skipLf = true;
        }
      }
      start = index + 1;
    }
    this.line += text.slice(start);
    return frames;
  }

  reset(): void {
    this.decoder = this.createDecoder();
    this.line = '';
    this.eventName = '';
    this.dataLines = [];
    this.skipLf = false;
    this.atStart = true;
  }

  private readLine(line: string, frames: SseFrame[]): void {
    if (line.length === 0) {
      if (this.dataLines.length > 0) {
        const frame: SseFrame = { event: this.eventName || 'message', data: this.dataLines.join('\n') };
        frames.push(frame);
      }
      this.eventName = '';
      this.dataLines = [];
      return;
    }
    const colon = line.indexOf(':');
    const field = colon < 0 ? line : line.slice(0, colon);
    let value = colon < 0 ? '' : line.slice(colon + 1);
    if (value.startsWith(' ')) {
      value = value.slice(1);
    }
    if (field === 'event') {
      this.eventName = value;
    } else if (field === 'data') {
      this.dataLines.push(value);
    }
  }
}
