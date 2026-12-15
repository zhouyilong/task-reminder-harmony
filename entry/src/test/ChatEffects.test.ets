import { describe, expect, it } from '@ohos/hypium';
import {
  createFlake, flakeCount, SNOW_FADE_MS, snowDuration, snowLevel, snowOpacity, stepFlake
} from '../main/ets/common/chatEffects';

function sequence(values: number[]): () => number {
  let index = 0;
  return (): number => values[index++ % values.length];
}

export default function chatEffectsTest(): void {
  describe('ChatEffects', (): void => {
    it('picksSnowLevelsFromMessageText', 0, (): void => {
      expect(snowLevel('外面下雪了')).assertEqual(2);
      expect(snowLevel('今天下了一场小雪')).assertEqual(1);
      expect(snowLevel('窗外飘着雪花')).assertEqual(1);
      expect(snowLevel('下大雪啦')).assertEqual(3);
      expect(snowLevel('雪好大')).assertEqual(3);
      expect(snowLevel('暴雪预警')).assertEqual(3);
      expect(snowLevel('Let it snow')).assertEqual(2);
      expect(snowLevel('❄')).assertEqual(2);
      expect(snowLevel('一起去堆雪人')).assertEqual(2);
    });

    it('ignoresNegationsUnrelatedWordsAndLongText', 0, (): void => {
      expect(snowLevel('今天没下雪')).assertEqual(0);
      expect(snowLevel('明天不会下大雪')).assertEqual(0);
      expect(snowLevel('雪碧')).assertEqual(0);
      expect(snowLevel('snowflake id')).assertEqual(0);
      expect(snowLevel('')).assertEqual(0);
      expect(snowLevel('下雪' + '字'.repeat(119))).assertEqual(0);
      expect(snowLevel('下雪' + '字'.repeat(118))).assertEqual(2);
    });

    it('sizesAndAnimatesFlakes', 0, (): void => {
      expect(snowDuration(1)).assertEqual(7000);
      expect(snowDuration(3)).assertEqual(12000);
      expect(snowDuration(9)).assertEqual(12000);
      expect(flakeCount(0, 400, 800)).assertEqual(0);
      expect(flakeCount(2, 400, 800)).assertEqual(70);
      expect(flakeCount(3, 4000, 4000)).assertEqual(420);
      const flake = createFlake(3, 400, 10, sequence([1, 0.5, 0.5, 0.5, 0.5]));
      expect(flake.x).assertEqual(200);
      expect(flake.radius).assertEqual(3.8 * 1.25);
      stepFlake(flake, 1, 400, 100, sequence([0.5]));
      expect(flake.y < 0).assertTrue();
      expect(flake.x).assertEqual(200);
    });

    it('fadesInAndOut', 0, (): void => {
      expect(snowOpacity(0, 7000)).assertEqual(0);
      expect(snowOpacity(SNOW_FADE_MS / 2, 7000)).assertEqual(0.5);
      expect(snowOpacity(3000, 7000)).assertEqual(1);
      expect(snowOpacity(7000, 7000)).assertEqual(0);
    });
  });
}
