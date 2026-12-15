import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { CacheFileEntry, isSha256Hex } from '../../common/chatFiles';

const NOT_FOUND = 13900002;

export async function sha256Hex(data: ArrayBuffer): Promise<string> {
  const md = cryptoFramework.createMd('SHA256');
  await md.update({ data: new Uint8Array(data) });
  return Array.from((await md.digest()).data).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
}

export async function cacheEntries(cacheDir: string): Promise<CacheFileEntry[]> {
  const entries: CacheFileEntry[] = [];
  if (!await fileIo.access(cacheDir)) {
    return entries;
  }
  for (const name of await fileIo.listFile(cacheDir)) {
    if (isSha256Hex(name)) {
      try {
        const stat = await fileIo.stat(cacheDir + '/' + name);
        if (stat.isFile()) {
          const mtimeMs = stat.mtimeNs === undefined ? stat.mtime * 1000 : Number(stat.mtimeNs) / 1000000;
          entries.push({ name: name, size: stat.size, mtimeMs: mtimeMs });
        }
      } catch (error) {
        if ((error as BusinessError).code !== NOT_FOUND) {
          throw error as Error;
        }
      }
    }
  }
  return entries;
}

export async function ensureDirectory(path: string): Promise<void> {
  if (!await fileIo.access(path)) {
    try {
      await fileIo.mkdir(path, true);
    } catch (error) {
      if (!await fileIo.access(path)) {
        throw error as Error;
      }
    }
  }
}

export async function unlinkIfPresent(path: string): Promise<void> {
  try {
    await fileIo.unlink(path);
  } catch (error) {
    if ((error as BusinessError).code !== NOT_FOUND) {
      throw error as Error;
    }
  }
}
