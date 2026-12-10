import { MAX_RECENT_EMOJIS } from './constants';

export interface EmojiCategory {
  key: string;
  label: string;
  emojis: string[];
}

function split(text: string): string[] {
  const value = text.replace(/\s+/g, '');
  const emojis: string[] = [];
  let index = 0;
  while (index < value.length) {
    const codePoint = value.codePointAt(index) ?? 0;
    const step = codePoint > 0xffff ? 2 : 1;
    const emoji = value.slice(index, index + step);
    if (emoji !== '\ufe0f') {
      emojis.push(emoji);
    }
    index += step;
  }
  return emojis;
}

export const EMOJI_CATEGORIES: EmojiCategory[] = [
  {
    key: 'smileys',
    label: '表情',
    emojis: split(
      '😀😃😄😁😆😅🤣😂🙂🙃😉😊😇🥰😍🤩😘😗😚😙😋😛😜🤪😝🤑🤗🤭🤫🤔🤐🤨😐😑😶😏😒🙄😬😌😔😪🤤😴😷🤒🤕🤢🤮🥵🥶🥴😵🤯🤠🥳😎🤓🧐😕😟🙁😮😯😲😳🥺😦😧😨😰😥😢😭😱😖😣😞😓😩😫🥱😤😡😠🤬😈💀💩🤡👻👽🤖'
    )
  },
  {
    key: 'gestures',
    label: '手势',
    emojis: split('👍👎👌🤌🤏✌🤞🤟🤘🤙👈👉👆👇☝✋🤚🖐🖖👋👏🙌👐🤲🤝🙏✍💪🫡🫶')
  },
  {
    key: 'symbols',
    label: '符号',
    emojis: split('❤🧡💛💚💙💜🖤🤍💔❣💕💞💓💗💖💘💝💯✅❌⭕❓❗⚠🔥✨⭐🌟💡🎉🎊🎈🎁🏆🥇📌📎📅⏰⌛🔔💤💬👀')
  },
  {
    key: 'nature',
    label: '自然',
    emojis: split('🐶🐱🐭🐹🐰🦊🐻🐼🐨🐯🦁🐮🐷🐸🐵🐔🐧🐦🐤🦆🦉🐴🦄🐝🦋🐌🐞🐢🐍🐙🐬🐳🌸🌹🌻🌼🌷🌱🌲🍀🍁🌈☀🌙⛅🌧❄⚡')
  },
  {
    key: 'food',
    label: '食物',
    emojis: split('🍎🍊🍋🍌🍉🍇🍓🍒🍑🥭🍍🥝🍅🥑🌽🥕🍞🥐🍔🍟🍕🌭🥪🌮🍜🍝🍣🍱🥟🍚🍙🍰🎂🍩🍪🍫🍬🍭☕🍵🧋🍺🍻🥂🍷')
  },
  {
    key: 'activities',
    label: '活动',
    emojis: split('⚽🏀🏈⚾🎾🏐🏓🏸⛳🏊🚴🏃💃🕺🎮🎲🎯🎵🎶🎤🎧🎬📷💻📱⌨🖥📚📝✏📦🚗🚀✈🏠🏢⛺')
  }
];

export function pushRecentEmoji(recent: ReadonlyArray<string>, emoji: string, max: number = MAX_RECENT_EMOJIS): string[] {
  if (typeof emoji !== 'string' || emoji.trim().length === 0) {
    return normalizeRecentEmojis(recent.slice(), max);
  }
  return normalizeRecentEmojis([emoji].concat(recent), max);
}

export function normalizeRecentEmojis(value: string[] | undefined, max: number = MAX_RECENT_EMOJIS): string[] {
  if (!Array.isArray(value) || !Number.isSafeInteger(max) || max <= 0) {
    return [];
  }
  const recent = new Set<string>();
  for (const emoji of value) {
    if (typeof emoji === 'string' && emoji.trim().length > 0) {
      recent.add(emoji);
      if (recent.size >= max) {
        break;
      }
    }
  }
  return Array.from(recent);
}
