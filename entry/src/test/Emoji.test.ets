import { describe, expect, it } from '@ohos/hypium';
import { MAX_RECENT_EMOJIS } from '../main/ets/common/constants';
import { EMOJI_CATEGORIES, normalizeRecentEmojis, pushRecentEmoji } from '../main/ets/common/emoji';

function countCodePoints(value: string): number {
  let count = 0;
  let index = 0;
  while (index < value.length) {
    const codePoint = value.codePointAt(index) ?? 0;
    index += codePoint > 0xffff ? 2 : 1;
    count++;
  }
  return count;
}

export default function emojiTest(): void {
  describe('Emoji', (): void => {
    it('containsTheSixDesktopCategoriesWithWholeUnicodeCharacters', 0, (): void => {
      expect(EMOJI_CATEGORIES.length).assertEqual(6);
      expect(EMOJI_CATEGORIES[0].key).assertEqual('smileys');
      expect(EMOJI_CATEGORIES[0].label).assertEqual('表情');
      expect(EMOJI_CATEGORIES[0].emojis[0]).assertEqual('😀');
      expect(EMOJI_CATEGORIES[1].emojis.includes('🫶')).assertTrue();
      expect(EMOJI_CATEGORIES[2].emojis.includes('❤')).assertTrue();
      expect(EMOJI_CATEGORIES[3].emojis.includes('🦄')).assertTrue();
      expect(EMOJI_CATEGORIES[4].emojis.includes('🍎')).assertTrue();
      expect(EMOJI_CATEGORIES[5].emojis.includes('🚀')).assertTrue();
      for (const category of EMOJI_CATEGORIES) {
        expect(category.emojis.every((emoji: string): boolean => countCodePoints(emoji) === 1 &&
          emoji !== '\ufe0f')).assertTrue();
      }
    });

    it('movesTheLastUsedEmojiToTheFrontAndKeepsRecentUnique', 0, (): void => {
      const recent: string[] = ['😀', '👍', '❤', '👍'];
      expect(pushRecentEmoji(recent, '👍', 3).join(',')).assertEqual('👍,😀,❤');
      expect(pushRecentEmoji(recent, '🫶', 2).join(',')).assertEqual('🫶,😀');
      expect(pushRecentEmoji(recent, '', 2).join(',')).assertEqual('😀,👍');
      expect(pushRecentEmoji(recent, '🫶', 0).length).assertEqual(0);
      expect(recent.join(',')).assertEqual('😀,👍,❤,👍');
    });

    it('normalizesPersistedValuesAndBoundsTheDefaultHistory', 0, (): void => {
      const invalid = JSON.parse('["😀",null,42,""," ","😀","🫶"]') as string[];
      expect(normalizeRecentEmojis(undefined).length).assertEqual(0);
      expect(normalizeRecentEmojis(invalid).join(',')).assertEqual('😀,🫶');
      expect(normalizeRecentEmojis(EMOJI_CATEGORIES[0].emojis).length).assertEqual(MAX_RECENT_EMOJIS);
      expect(pushRecentEmoji(EMOJI_CATEGORIES[0].emojis, '🚀').length).assertEqual(MAX_RECENT_EMOJIS);
    });
  });
}
