import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { ensureInventoryDirectory, inventoryFileExists, removeInventoryFile, writeInventoryFileAtomically } from '../inventory/inventoryFiles';

export class WorkbenchCacheManager {
  private root = '';
  private queue: Promise<void> = Promise.resolve();

  protected initDirectory(path: string): void {
    this.root = path;
  }

  async load(userId: string, key: string): Promise<string | null> {
    const path = this.path(userId, key);
    await this.queue;
    try {
      return await fileIo.readText(path);
    } catch (error) {
      if (!await inventoryFileExists(path)) {
        return null;
      }
      throw error as Error;
    }
  }

  save(userId: string, key: string, json: string): Promise<void> {
    const path = this.path(userId, key);
    return this.enqueue(async (): Promise<void> => {
      await ensureInventoryDirectory(this.root + '/' + userId);
      await writeInventoryFileAtomically(path, util.TextEncoder.create().encodeInto(json).buffer as ArrayBuffer);
    });
  }

  remove(userId: string, key: string): Promise<void> {
    const path = this.path(userId, key);
    return this.enqueue((): Promise<void> => removeInventoryFile(path));
  }

  private path(userId: string, key: string): string {
    if (this.root === '' || !/^[a-zA-Z0-9-]+$/.test(userId) || !/^[a-zA-Z0-9-]+$/.test(key)) {
      throw new Error('工作台缓存标识无效');
    }
    return this.root + '/' + userId + '/' + key + '.json';
  }

  private enqueue(operation: () => Promise<void>): Promise<void> {
    const next = this.queue.then(operation);
    this.queue = next.catch(() => {});
    return next;
  }
}
