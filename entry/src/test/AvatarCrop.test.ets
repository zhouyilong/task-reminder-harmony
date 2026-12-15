import { describe, expect, it } from '@ohos/hypium';
import {
  AVATAR_MAX_ZOOM, AVATAR_SIZE, avatarCoverScale, AvatarCropState, avatarCropSource, AvatarImageSize,
  clampAvatarCrop, compositeAlphaOnWhite, compositePremultipliedOnWhite, detectAvatarMime, resolveAvatarSourceRect, zoomAvatarCrop
} from '../main/ets/common/avatarCrop';

const LANDSCAPE: AvatarImageSize = { width: 800, height: 400 };
const CENTER: AvatarCropState = { zoom: 1, x: 0, y: 0 };

export default function avatarCropTest(): void {
  describe('AvatarCrop', (): void => {
    it('coversTheFrameAndClampsOffsetsOnBothAxes', 0, (): void => {
      expect(AVATAR_SIZE).assertEqual(256);
      expect(avatarCoverScale(LANDSCAPE, 200)).assertEqual(0.5);
      expect(avatarCoverScale({ width: 50, height: 80 }, 200)).assertEqual(4);
      const min = clampAvatarCrop(LANDSCAPE, 200, { zoom: 0.1, x: -500, y: 40 });
      expect(min.zoom).assertEqual(1);
      expect(min.x).assertEqual(-100);
      expect(min.y).assertEqual(0);
      const max = clampAvatarCrop(LANDSCAPE, 200, { zoom: 8, x: 900, y: -400 });
      expect(max.zoom).assertEqual(AVATAR_MAX_ZOOM);
      expect(max.x).assertEqual(700);
      expect(max.y).assertEqual(-300);
    });

    it('keepsTheFocalPointFixedWhileZooming', 0, (): void => {
      const zoomed = zoomAvatarCrop(LANDSCAPE, 200, CENTER, 2, 50, -20);
      expect(zoomed.x).assertEqual(-50);
      expect(zoomed.y).assertEqual(20);
      const region = avatarCropSource(LANDSCAPE, 200, zoomed);
      expect(region.x).assertEqual(350);
      expect(region.y).assertEqual(80);
      expect(region.size).assertEqual(200);
      expect(zoomAvatarCrop(LANDSCAPE, 200, zoomed, 10).zoom).assertEqual(4);
      expect(avatarCropSource(LANDSCAPE, 200, CENTER).x).assertEqual(200);
    });

    it('keepsIntegerSquaresInsideFractionalAndTinyImages', 0, (): void => {
      const rect = resolveAvatarSourceRect({ width: 51, height: 93 }, 73, { zoom: 2, x: -999, y: -999 });
      expect(rect.width).assertEqual(26);
      expect(rect.height).assertEqual(rect.width);
      expect(rect.x + rect.width).assertEqual(51);
      expect(rect.y + rect.height).assertEqual(93);
      const tiny = resolveAvatarSourceRect({ width: 1, height: 2 }, 256, { zoom: 4, x: 900, y: 900 });
      expect(tiny.width).assertEqual(1);
      expect(tiny.height).assertEqual(1);
      expect(tiny.x).assertEqual(0);
      expect(tiny.y).assertEqual(0);
    });

    it('restrictsMagicBytesToSupportedAvatarFormats', 0, (): void => {
      expect(detectAvatarMime(new Uint8Array([255, 216, 255]))).assertEqual('image/jpeg');
      expect(detectAvatarMime(new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]))).assertEqual('image/png');
      expect(detectAvatarMime(new Uint8Array([82, 73, 70, 70, 0, 0, 0, 0, 87, 69, 66, 80]))).assertEqual('image/webp');
      expect(detectAvatarMime(new Uint8Array([71, 73, 70, 56, 57, 97]))).assertNull();
      expect(detectAvatarMime(new Uint8Array([255, 216]))).assertNull();
      expect(detectAvatarMime(new Uint8Array(0))).assertNull();
    });

    it('doesNotMultiplyPremultipliedChannelsTwice', 0, (): void => {
      const data = new Uint8Array([0, 50, 128, 128, 0, 0, 0, 0]);
      compositePremultipliedOnWhite(data);
      expect(data.join(',')).assertEqual('127,177,255,255,255,255,255,255');
    });

    it('compositesStraightAlphaWithoutChangingOpaquePixels', 0, (): void => {
      const data = new Uint8Array([10, 20, 30, 0, 0, 100, 255, 128, 9, 8, 7, 255]);
      compositeAlphaOnWhite(data);
      expect(data.join(',')).assertEqual('255,255,255,255,127,177,255,255,9,8,7,255');
    });
  });
}
