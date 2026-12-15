import { fileIo } from '@kit.CoreFileKit';
import { ApiError } from './http/ApiClient';

export async function copyFile(src: string, dest: string): Promise<void> {
  const source = await fileIo.open(src, fileIo.OpenMode.READ_ONLY);
  try {
    const mode = fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC | fileIo.OpenMode.CREATE;
    const target = await fileIo.open(dest, mode);
    try {
      const buffer = new ArrayBuffer(256 * 1024);
      for (let length = await fileIo.read(source.fd, buffer); length > 0;
        length = await fileIo.read(source.fd, buffer)) {
        await writeAll(target.fd, buffer, length);
      }
    } finally {
      await fileIo.close(target);
    }
  } finally {
    await fileIo.close(source);
  }
}

export async function writeAll(fd: number, data: ArrayBuffer, length: number = data.byteLength): Promise<void> {
  let written = 0;
  while (written < length) {
    const buffer = written === 0 ? data : data.slice(written, length);
    const count = await fileIo.write(fd, buffer, { length: length - written });
    if (count <= 0) {
      throw new ApiError(0, 'chat_file_write_failed', '写入文件失败');
    }
    written += count;
  }
}
