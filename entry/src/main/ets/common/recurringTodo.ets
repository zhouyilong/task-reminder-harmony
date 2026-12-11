import { formatDateTime } from './time';

export const TODO_DUE_HOUR = 17;
export const TODO_DUE_MINUTE = 30;

const ID_NAMESPACE = 'taskreminder:recurring-todo:v1';
const SHA256_ROUND_CONSTANTS: number[] = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
];

function utf8Bytes(text: string): number[] {
  const bytes: number[] = [];
  for (let index = 0; index < text.length; index++) {
    const point = text.codePointAt(index) ?? 0;
    if (point < 0x80) {
      bytes.push(point);
    } else if (point < 0x800) {
      bytes.push(0xc0 | (point >>> 6), 0x80 | (point & 0x3f));
    } else if (point <= 0xffff) {
      const scalar = point >= 0xd800 && point <= 0xdfff ? 0xfffd : point;
      bytes.push(0xe0 | (scalar >>> 12), 0x80 | ((scalar >>> 6) & 0x3f), 0x80 | (scalar & 0x3f));
    } else {
      bytes.push(0xf0 | (point >>> 18), 0x80 | ((point >>> 12) & 0x3f), 0x80 | ((point >>> 6) & 0x3f),
        0x80 | (point & 0x3f));
      index++;
    }
  }
  return bytes;
}

function rotateRight(word: number, bits: number): number {
  return (word >>> bits) | (word << (32 - bits));
}

function sha256(input: number[]): Uint8Array {
  const padded = new Uint8Array(Math.ceil((input.length + 9) / 64) * 64);
  padded.set(input);
  padded[input.length] = 0x80;
  const blocks = new DataView(padded.buffer);
  const bitLength = input.length * 8;
  blocks.setUint32(padded.length - 8, Math.floor(bitLength / 0x100000000));
  blocks.setUint32(padded.length - 4, bitLength >>> 0);
  const state: number[] = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
  ];
  const words = new Uint32Array(64);
  for (let offset = 0; offset < padded.length; offset += 64) {
    for (let i = 0; i < 16; i++) {
      words[i] = blocks.getUint32(offset + i * 4);
    }
    for (let i = 16; i < 64; i++) {
      const left = words[i - 15];
      const right = words[i - 2];
      const sigma0 = rotateRight(left, 7) ^ rotateRight(left, 18) ^ (left >>> 3);
      const sigma1 = rotateRight(right, 17) ^ rotateRight(right, 19) ^ (right >>> 10);
      words[i] = (words[i - 16] + sigma0 + words[i - 7] + sigma1) >>> 0;
    }
    let a = state[0];
    let b = state[1];
    let c = state[2];
    let d = state[3];
    let e = state[4];
    let f = state[5];
    let g = state[6];
    let h = state[7];
    for (let i = 0; i < 64; i++) {
      const sum1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25);
      const choose = (e & f) ^ (~e & g);
      const temp1 = (h + sum1 + choose + SHA256_ROUND_CONSTANTS[i] + words[i]) >>> 0;
      const sum0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22);
      const majority = (a & b) ^ (a & c) ^ (b & c);
      const temp2 = (sum0 + majority) >>> 0;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
    }
    const working: number[] = [a, b, c, d, e, f, g, h];
    for (let i = 0; i < state.length; i++) {
      state[i] = (state[i] + working[i]) >>> 0;
    }
  }
  const digest = new Uint8Array(32);
  const output = new DataView(digest.buffer);
  for (let i = 0; i < state.length; i++) {
    output.setUint32(i * 4, state[i]);
  }
  return digest;
}

export function sha256Utf8Bytes(text: string): Uint8Array {
  return sha256(utf8Bytes(text));
}

export function recurringTodoId(recurringId: string, dateYmd: string): string {
  const bytes = sha256Utf8Bytes(ID_NAMESPACE + '\n' + recurringId + '\n' + dateYmd);
  bytes[6] = (bytes[6] & 0x0f) | 0x80;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  let hex = '';
  for (let i = 0; i < 16; i++) {
    if (i === 4 || i === 6 || i === 8 || i === 10) {
      hex += '-';
    }
    hex += bytes[i].toString(16).padStart(2, '0');
  }
  return hex;
}

export function recurringTodoDue(occurrence: Date): Date {
  const due = new Date(occurrence.getTime());
  due.setHours(TODO_DUE_HOUR, TODO_DUE_MINUTE, 0, 0);
  if (occurrence.getTime() >= due.getTime()) {
    due.setDate(due.getDate() + 1);
  }
  return due;
}

export function recurringTodoDueString(occurrence: Date): string {
  return formatDateTime(recurringTodoDue(occurrence));
}
