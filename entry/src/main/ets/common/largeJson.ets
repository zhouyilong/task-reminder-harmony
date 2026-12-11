import { taskpool } from '@kit.ArkTS';

const LARGE_JSON_THRESHOLD = 256 * 1024;

@Concurrent
function decodeLargeJson(text: string): Object | null {
  return JSON.parse(text) as Object | null;
}

/** 小响应直接解析，大快照交给 TaskPool。 */
export async function parseLargeJson<T>(text: string): Promise<T> {
  if (text.length < LARGE_JSON_THRESHOLD) {
    return JSON.parse(text) as T;
  }
  const task = new taskpool.Task(decodeLargeJson, text);
  return await taskpool.execute(task) as T;
}
