import { MarkdownFormatAction } from '../common/markdown';

interface ToolbarItem {
  label: string;
  action: MarkdownFormatAction;
  bold: boolean;
  italic: boolean;
  strike: boolean;
}

interface TextColorOption {
  label: string;
  action: MarkdownFormatAction;
  swatch: Resource;
}

const TOOLBAR_ITEMS: ToolbarItem[] = [
  { label: '☑ 清单', action: MarkdownFormatAction.CHECKLIST, bold: false, italic: false, strike: false },
  { label: 'B', action: MarkdownFormatAction.BOLD, bold: true, italic: false, strike: false },
  { label: 'I', action: MarkdownFormatAction.ITALIC, bold: false, italic: true, strike: false },
  { label: 'S', action: MarkdownFormatAction.STRIKE, bold: false, italic: false, strike: true },
  { label: 'H1', action: MarkdownFormatAction.H1, bold: true, italic: false, strike: false },
  { label: 'H2', action: MarkdownFormatAction.H2, bold: true, italic: false, strike: false },
  { label: 'H3', action: MarkdownFormatAction.H3, bold: true, italic: false, strike: false },
  { label: '• 列表', action: MarkdownFormatAction.BULLET, bold: false, italic: false, strike: false },
  { label: '1. 编号', action: MarkdownFormatAction.ORDERED, bold: false, italic: false, strike: false },
  { label: '引用', action: MarkdownFormatAction.QUOTE, bold: false, italic: false, strike: false },
  { label: '</>', action: MarkdownFormatAction.INLINE_CODE, bold: false, italic: false, strike: false },
  { label: '代码块', action: MarkdownFormatAction.CODE_BLOCK, bold: false, italic: false, strike: false },
  { label: '链接', action: MarkdownFormatAction.LINK, bold: false, italic: false, strike: false },
  { label: '分割线', action: MarkdownFormatAction.HR, bold: false, italic: false, strike: false }
];

const TEXT_COLOR_OPTIONS: TextColorOption[] = [
  { label: '红', action: MarkdownFormatAction.COLOR_RED, swatch: $r('app.color.semantic_danger') },
  { label: '琥珀', action: MarkdownFormatAction.COLOR_AMBER, swatch: $r('app.color.semantic_warning') },
  { label: '绿', action: MarkdownFormatAction.COLOR_GREEN, swatch: $r('app.color.semantic_success') },
  { label: '蓝', action: MarkdownFormatAction.COLOR_BLUE, swatch: $r('app.color.brand_primary') },
  { label: '紫', action: MarkdownFormatAction.COLOR_VIOLET, swatch: $r('app.color.semantic_violet') }
];

@ComponentV2
export struct MarkdownToolbar {
  @Param bottomPadding: number = 0;
  @Event onAction: (action: MarkdownFormatAction) => void = () => {};

  @Local colorPickerOpen: boolean = false;

  build() {
    Column() {
      if (this.colorPickerOpen) {
        Scroll() {
          Row({ space: 8 }) {
            Text('文字色')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))

            ForEach(TEXT_COLOR_OPTIONS, (opt: TextColorOption) => {
              Row({ space: 5 }) {
                Circle()
                  .width(12)
                  .height(12)
                  .fill(opt.swatch)
                Text(opt.label)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
              }
              .padding({ left: 9, right: 10, top: 5, bottom: 5 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(999)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                this.colorPickerOpen = false;
                this.onAction(opt.action);
              })
            }, (opt: TextColorOption) => opt.action)

            Text('清除')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor($r('app.color.bg_muted'))
              .borderRadius(999)
              .onClick(() => {
                this.colorPickerOpen = false;
                this.onAction(MarkdownFormatAction.COLOR_CLEAR);
              })
          }
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .backgroundColor($r('app.color.md_toolbar_bg'))
        .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
      }

      Scroll() {
        Row({ space: 6 }) {
          // 文字颜色开关按钮（兼容桌面端 data-note-color）
          Text('A')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.colorPickerOpen ? $r('app.color.text_on_brand') : $r('app.color.brand_text'))
            .decoration({ type: TextDecorationType.Underline })
            .padding({ left: 11, right: 11, top: 6, bottom: 6 })
            .backgroundColor(this.colorPickerOpen ? $r('app.color.brand_primary') : $r('app.color.brand_soft'))
            .borderRadius(8)
            .onClick(() => {
              this.colorPickerOpen = !this.colorPickerOpen;
            })

          ForEach(TOOLBAR_ITEMS, (item: ToolbarItem) => {
            Text(item.label)
              .fontSize(13)
              .fontWeight(item.bold ? FontWeight.Bold : FontWeight.Medium)
              .fontStyle(item.italic ? FontStyle.Italic : FontStyle.Normal)
              .fontColor($r('app.color.text_primary'))
              .decoration(item.strike ? { type: TextDecorationType.LineThrough } : { type: TextDecorationType.None })
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(8)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                this.colorPickerOpen = false;
                this.onAction(item.action);
              })
          }, (item: ToolbarItem) => item.action)
        }
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .width('100%')
    .padding({ bottom: this.bottomPadding })
    .backgroundColor($r('app.color.md_toolbar_bg'))
    .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
  }
}
