// ArkTS 的受限标准库不允许在 .ets 中直接调用 Object.is。
export function isPositiveZero(value: number): boolean {
  return Object.is(value, 0);
}
