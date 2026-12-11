// JSON 格式化（v3.2.8）：自带解析器校验并定位错误；按原文重新排版，
// 保留键的顺序和数字的原始写法（不经 JSON.parse，避免大整数丢精度、数字键被重排）。

import { utf8Length } from '../jsonFields';

interface WorkbenchJsonEntry {
  key: string;
  node: WorkbenchJsonNode;
}

type WorkbenchJsonNodeKind = 'object' | 'array' | 'literal';

interface WorkbenchJsonNode {
  type: WorkbenchJsonNodeKind;
  entries?: WorkbenchJsonEntry[];
  items?: WorkbenchJsonNode[];
  raw?: string;
}

export interface JsonError {
  message: string;
  /** 从 0 开始的字符位置。 */
  offset: number;
  /** 从 1 开始的行、列。 */
  line: number;
  column: number;
}

export interface JsonResult {
  ok: boolean;
  output?: string;
  lines?: number;
  error?: JsonError;
}

class WorkbenchJsonParseError extends Error {
  readonly offset: number;

  constructor(message: string, offset: number) {
    super(message);
    this.offset = offset;
  }
}

class WorkbenchJsonParser {
  private pos = 0;

  private readonly text: string;

  constructor(text: string) {
    this.text = text;
  }

  parse(): WorkbenchJsonNode {
    this.skipSpace();
    if (this.pos >= this.text.length) {
      throw new WorkbenchJsonParseError("内容为空", 0);
    }
    const value = this.value();
    this.skipSpace();
    if (this.pos < this.text.length) {
      throw new WorkbenchJsonParseError("JSON 已结束，后面还有多余内容", this.pos);
    }
    return value;
  }

  private skipSpace(): void {
    while (this.pos < this.text.length && " \t\n\r﻿".includes(this.text[this.pos])) this.pos += 1;
  }

  private value(): WorkbenchJsonNode {
    const ch = this.text[this.pos];
    if (ch === "{") {
      return this.object();
    }
    if (ch === "[") {
      return this.array();
    }
    if (ch === '"') {
      return { type: "literal", raw: this.string() };
    }
    if (ch === "-" || (ch >= "0" && ch <= "9")) {
      return { type: "literal", raw: this.number() };
    }
    for (const word of ["true", "false", "null"]) {
      if (this.text.startsWith(word, this.pos)) {
        this.pos += word.length;
        return { type: "literal", raw: word };
      }
    }
    if (ch === undefined) {
      throw new WorkbenchJsonParseError("内容不完整，缺少值", this.pos);
    }
    if (ch === "'") {
      throw new WorkbenchJsonParseError("字符串要用双引号", this.pos);
    }
    throw new WorkbenchJsonParseError(`这里不能出现 ${JSON.stringify(ch)}`, this.pos);
  }

  private object(): WorkbenchJsonNode {
    const entries: WorkbenchJsonEntry[] = [];
    this.pos += 1;
    this.skipSpace();
    if (this.text[this.pos] === "}") {
      this.pos += 1;
      return { type: "object", entries: entries };
    }
    while (true) {
      this.skipSpace();
      if (this.text[this.pos] !== '"') {
        if (this.text[this.pos] === "}") {
          throw new WorkbenchJsonParseError("最后一项后面多了逗号", this.pos);
        }
        throw new WorkbenchJsonParseError("这里应是用双引号括起的键名", this.pos);
      }
      const key = this.string();
      this.skipSpace();
      if (this.text[this.pos] !== ":") {
        throw new WorkbenchJsonParseError("键名后缺少冒号", this.pos);
      }
      this.pos += 1;
      this.skipSpace();
      entries.push({ key: key, node: this.value() });
      this.skipSpace();
      const ch = this.text[this.pos];
      if (ch === ",") {
        this.pos += 1;
        continue;
      }
      if (ch === "}") {
        this.pos += 1;
        return { type: "object", entries: entries };
      }
      throw new WorkbenchJsonParseError(ch === undefined ? "对象没有结束，缺少 }" : "缺少逗号或 }", this.pos);
    }
  }

  private array(): WorkbenchJsonNode {
    const items: WorkbenchJsonNode[] = [];
    this.pos += 1;
    this.skipSpace();
    if (this.text[this.pos] === "]") {
      this.pos += 1;
      return { type: "array", items: items };
    }
    while (true) {
      this.skipSpace();
      if (this.text[this.pos] === "]") {
        throw new WorkbenchJsonParseError("最后一项后面多了逗号", this.pos);
      }
      items.push(this.value());
      this.skipSpace();
      const ch = this.text[this.pos];
      if (ch === ",") {
        this.pos += 1;
        continue;
      }
      if (ch === "]") {
        this.pos += 1;
        return { type: "array", items: items };
      }
      throw new WorkbenchJsonParseError(ch === undefined ? "数组没有结束，缺少 ]" : "缺少逗号或 ]", this.pos);
    }
  }

  private string(): string {
    const start = this.pos;
    this.pos += 1;
    while (this.pos < this.text.length) {
      const ch = this.text[this.pos];
      if (ch === '"') {
        this.pos += 1;
        return this.text.slice(start, this.pos);
      }
      if (ch === "\\") {
        const next = this.text[this.pos + 1];
        if (next === "u") {
          if (!/^[0-9a-fA-F]{4}$/.test(this.text.slice(this.pos + 2, this.pos + 6))) {
            throw new WorkbenchJsonParseError("\\u 后应是 4 位十六进制数", this.pos);
          }
          this.pos += 6;
          continue;
        }
        if (next === undefined || !'"\\/bfnrt'.includes(next)) {
          throw new WorkbenchJsonParseError("无效的转义字符", this.pos);
        }
        this.pos += 2;
        continue;
      }
      if (ch < " ") {
        throw new WorkbenchJsonParseError("字符串里不能直接换行或包含控制字符", this.pos);
      }
      this.pos += 1;
    }
    throw new WorkbenchJsonParseError("字符串没有结束，缺少双引号", start);
  }

  private number(): string {
    const match = /^-?(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?/.exec(this.text.slice(this.pos));
    if (!match) {
      throw new WorkbenchJsonParseError("数字格式不正确", this.pos);
    }
    const end = this.pos + match[0].length;
    if (/[0-9.eE]/.test(this.text[end] ?? "")) {
      throw new WorkbenchJsonParseError("数字格式不正确", end);
    }
    this.pos = end;
    return match[0];
  }
}

function describeError(text: string, error: WorkbenchJsonParseError): JsonError {
  const before = text.slice(0, error.offset);
  return {
    message: error.message,
    offset: error.offset,
    line: before.split('\n').length,
    column: error.offset - before.lastIndexOf('\n')
  };
}

function print(node: WorkbenchJsonNode, indent: string, depth: number): string {
  if (node.type === 'literal') {
    return node.raw ?? '';
  }
  const pretty = indent.length > 0;
  const inner = pretty ? '\n' + indent.repeat(depth + 1) : '';
  const outer = pretty ? '\n' + indent.repeat(depth) : '';
  if (node.type === 'array') {
    const items = node.items ?? [];
    return items.length === 0 ? '[]' :
      '[' + items.map<string>((item: WorkbenchJsonNode): string => inner + print(item, indent, depth + 1)).join(',') +
        outer + ']';
  }
  const entries = node.entries ?? [];
  const separator = pretty ? ': ' : ':';
  return entries.length === 0 ? '{}' :
    '{' + entries.map<string>((entry: WorkbenchJsonEntry): string =>
      inner + entry.key + separator + print(entry.node, indent, depth + 1)).join(',') + outer + '}';
}

export type JsonIndent = '2' | '4' | 'tab';

function reformat(text: string, indent: string): JsonResult {
  try {
    const output = print(new WorkbenchJsonParser(text).parse(), indent, 0);
    return { ok: true, output: output, lines: output.split('\n').length };
  } catch (error) {
    if (error instanceof WorkbenchJsonParseError) {
      return { ok: false, error: describeError(text, error) };
    }
    throw error as Error;
  }
}

export function formatJson(text: string, indent: JsonIndent = '2'): JsonResult {
  return reformat(text, indent === 'tab' ? '\t' : ' '.repeat(Number(indent)));
}

export function minifyJson(text: string): JsonResult {
  return reformat(text, '');
}

export function validateJson(text: string): JsonError | null {
  try {
    new WorkbenchJsonParser(text).parse();
    return null;
  } catch (error) {
    if (error instanceof WorkbenchJsonParseError) {
      return describeError(text, error);
    }
    throw error as Error;
  }
}

export function jsonByteLength(text: string): number {
  return utf8Length(text);
}
