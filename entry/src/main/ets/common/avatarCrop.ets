import { detectImageMime } from './chatFiles';
import { AVATAR_OUTPUT_SIZE } from './constants';

export const AVATAR_SIZE: number = AVATAR_OUTPUT_SIZE;
export const AVATAR_MAX_ZOOM: number = 4;

export interface AvatarCropState {
  zoom: number;
  x: number;
  y: number;
}

export interface AvatarImageSize {
  width: number;
  height: number;
}

export interface AvatarCropRegion {
  x: number;
  y: number;
  size: number;
}

export interface AvatarPixelRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export function avatarCoverScale(imageSize: AvatarImageSize, frame: number): number {
  return frame / Math.min(imageSize.width, imageSize.height);
}

function clampZoom(zoom: number): number {
  return Math.min(AVATAR_MAX_ZOOM, Math.max(1, zoom));
}

function clampOffset(offset: number, overflow: number): number {
  const limit = Math.max(0, overflow / 2);
  return limit === 0 ? 0 : Math.min(limit, Math.max(-limit, offset));
}

export function clampAvatarCrop(imageSize: AvatarImageSize, frame: number, crop: AvatarCropState): AvatarCropState {
  const zoom = clampZoom(crop.zoom);
  const scale = avatarCoverScale(imageSize, frame) * zoom;
  return {
    zoom: zoom,
    x: clampOffset(crop.x, imageSize.width * scale - frame),
    y: clampOffset(crop.y, imageSize.height * scale - frame)
  };
}

// 偏移和缩放锚点都以取景框中心为原点。
export function zoomAvatarCrop(imageSize: AvatarImageSize, frame: number, crop: AvatarCropState, zoom: number,
  cx: number = 0, cy: number = 0): AvatarCropState {
  const next = clampZoom(zoom);
  const ratio = next / crop.zoom;
  return clampAvatarCrop(imageSize, frame, {
    zoom: next, x: cx + (crop.x - cx) * ratio, y: cy + (crop.y - cy) * ratio
  });
}

export function avatarCropSource(imageSize: AvatarImageSize, frame: number, crop: AvatarCropState): AvatarCropRegion {
  const scale = avatarCoverScale(imageSize, frame) * crop.zoom;
  const size = frame / scale;
  return {
    x: (imageSize.width - size) / 2 - crop.x / scale,
    y: (imageSize.height - size) / 2 - crop.y / scale,
    size: size
  };
}

export function resolveAvatarSourceRect(imageSize: AvatarImageSize, frame: number,
  crop: AvatarCropState): AvatarPixelRect {
  const width = Math.floor(imageSize.width);
  const height = Math.floor(imageSize.height);
  if (!Number.isFinite(width) || !Number.isFinite(height) || width < 1 || height < 1 ||
    !Number.isFinite(frame) || frame <= 0 || !Number.isFinite(crop.zoom) ||
    !Number.isFinite(crop.x) || !Number.isFinite(crop.y)) {
    throw new Error('头像裁剪参数无效');
  }
  const region = avatarCropSource(imageSize, frame, clampAvatarCrop(imageSize, frame, crop));
  const edge = Math.max(1, Math.min(width, height, Math.round(region.size)));
  return {
    x: Math.max(0, Math.min(width - edge, Math.round(region.x))),
    y: Math.max(0, Math.min(height - edge, Math.round(region.y))),
    width: edge, height: edge
  };
}

export function detectAvatarMime(bytes: Uint8Array): string | null {
  const mime = detectImageMime(bytes);
  return mime === 'image/jpeg' || mime === 'image/png' || mime === 'image/webp' ? mime : null;
}

export function compositeAlphaOnWhite(rgbaOrBgra: Uint8Array): void {
  flattenAlpha(rgbaOrBgra, false);
}

export function compositePremultipliedOnWhite(rgbaOrBgra: Uint8Array): void {
  flattenAlpha(rgbaOrBgra, true);
}

function flattenAlpha(rgbaOrBgra: Uint8Array, premultiplied: boolean): void {
  for (let i = 0; i + 3 < rgbaOrBgra.length; i += 4) {
    const alpha = rgbaOrBgra[i + 3];
    if (alpha !== 255) {
      for (let j = i; j < i + 3; j++) {
        // 预乘像素已包含 alpha 权重，避免半透明边缘重复乘 alpha 而变黑。
        const channel = premultiplied ? rgbaOrBgra[j] : Math.round(rgbaOrBgra[j] * alpha / 255);
        rgbaOrBgra[j] = Math.min(255, channel + 255 - alpha);
      }
      rgbaOrBgra[i + 3] = 255;
    }
  }
}
