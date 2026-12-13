import { WorkbenchCacheManager } from '../workbench/WorkbenchCacheManager';

export class InventoryCacheManager extends WorkbenchCacheManager {
  init(cacheDir: string): void {
    this.initDirectory(cacheDir + '/inventory-cache');
  }
}
