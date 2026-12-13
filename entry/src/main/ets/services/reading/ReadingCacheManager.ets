import { WorkbenchCacheManager } from '../workbench/WorkbenchCacheManager';

export class ReadingCacheManager extends WorkbenchCacheManager {
  init(cacheDir: string): void {
    this.initDirectory(cacheDir + '/reading-cache');
  }
}
