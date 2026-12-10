import { EMOJI_CATEGORIES, EmojiCategory } from '../common/emoji';

@ComponentV2
export struct ChatEmojiPicker {
  @Param recentEmojis: string[] = [];
  @Event onSelect: (emoji: string) => void = () => {};
  @Event onBackspace: () => void = () => {};

  @Local activeKey: string = 'smileys';

  private getCurrentEmojis(): string[] {
    for (let i = 0; i < EMOJI_CATEGORIES.length; i++) {
      if (EMOJI_CATEGORIES[i].key === this.activeKey) {
        return EMOJI_CATEGORIES[i].emojis;
      }
    }
    return EMOJI_CATEGORIES[0].emojis;
  }

  private isRecentVisible(): boolean {
    return this.recentEmojis.length > 0 && this.activeKey === 'recent';
  }

  aboutToAppear(): void {
    if (this.recentEmojis.length > 0) {
      this.activeKey = 'recent';
    }
  }

  build() {
    Column({ space: 8 }) {
      // 分类标签栏
      Row({ space: 6 }) {
        Scroll() {
          Row({ space: 6 }) {
            if (this.recentEmojis.length > 0) {
              Text('最近')
                .fontSize(12)
                .fontWeight(this.activeKey === 'recent' ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(this.activeKey === 'recent'
                  ? $r('app.color.text_on_brand')
                  : $r('app.color.text_muted'))
                .backgroundColor(this.activeKey === 'recent'
                  ? $r('app.color.brand_primary')
                  : $r('app.color.bg_muted'))
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .borderRadius(999)
                .onClick(() => {
                  this.activeKey = 'recent';
                })
            }

            ForEach(EMOJI_CATEGORIES, (cat: EmojiCategory) => {
              Text(cat.label)
                .fontSize(12)
                .fontWeight(this.activeKey === cat.key ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(this.activeKey === cat.key
                  ? $r('app.color.text_on_brand')
                  : $r('app.color.text_muted'))
                .backgroundColor(this.activeKey === cat.key
                  ? $r('app.color.brand_primary')
                  : $r('app.color.bg_muted'))
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .borderRadius(999)
                .onClick(() => {
                  this.activeKey = cat.key;
                })
            }, (cat: EmojiCategory) => cat.key)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(1)

        Text('⌫')
          .fontSize(15)
          .fontColor($r('app.color.text_muted'))
          .backgroundColor($r('app.color.bg_muted'))
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(999)
          .onClick(() => {
            this.onBackspace();
          })
      }
      .width('100%')

      // 表情网格
      Grid() {
        ForEach(this.isRecentVisible() ? this.recentEmojis : this.getCurrentEmojis(),
          (emoji: string, index: number) => {
            GridItem() {
              Text(emoji)
                .fontSize(24)
                .width('100%')
                .height(40)
                .textAlign(TextAlign.Center)
                .borderRadius(10)
                .onClick(() => {
                  this.onSelect(emoji);
                })
            }
          }, (emoji: string, index: number) => `${this.activeKey}:${index}:${emoji}`)
      }
      .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr')
      .rowsGap(4)
      .columnsGap(2)
      .width('100%')
      .height(196)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .padding({ top: 6 })
  }
}
