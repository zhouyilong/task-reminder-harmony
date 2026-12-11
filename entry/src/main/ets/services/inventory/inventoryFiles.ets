import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { generateUuidV4 } from '../../common/time';

export async function inventoryFileExists(path: string): Promise<boolean> {
  try {
    return await fileIo.access(path);
  } catch (error) {
    if ((error as BusinessError).code === 13900002) {
      return false;
    }
    throw error as Error;
  }
}

export async function ensureInventoryDirectory(path: string): Promise<void> {
  if (!await inventoryFileExists(path)) {
    try {
      await fileIo.mkdir(path, true);
    } catch (error) {
      if (!await inventoryFileExists(path)) {
        throw error as Error;
      }
    }
  }
}

export async function removeInventoryFile(path: string): Promise<void> {
  try {
    await fileIo.unlink(path);
  } catch (error) {
    if (await inventoryFileExists(path)) {
      throw error as Error;
    }
  }
}

export async function writeInventoryFile(path: string, data: ArrayBuffer, create: boolean): Promise<void> {
  const flags = fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC | (create ? fileIo.OpenMode.CREATE : 0);
  const file = await fileIo.open(path, flags);
  try {
    let written = 0;
    while (written < data.byteLength) {
      const count = await fileIo.write(file.fd, written === 0 ? data : data.slice(written));
      if (count <= 0) {
        throw new Error('写入收纳文件失败');
      }
      written += count;
    }
  } finally {
    await fileIo.close(file);
  }
}

export async function writeInventoryFileAtomically(path: string, data: ArrayBuffer): Promise<void> {
  const temp = path + '.' + generateUuidV4() + '.tmp';
  try {
    await writeInventoryFile(temp, data, true);
    await fileIo.rename(temp, path);
  } finally {
    await removeInventoryFile(temp).catch(() => {});
  }
}
