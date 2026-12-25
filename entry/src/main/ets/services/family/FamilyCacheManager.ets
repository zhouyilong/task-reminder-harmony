import { WorkbenchCacheManager } from '../workbench/WorkbenchCacheManager';

export class FamilyCacheManager extends WorkbenchCacheManager {
  init(cacheDir: string): void {
    this.initDirectory(cacheDir + '/family-cache');
  }
}
