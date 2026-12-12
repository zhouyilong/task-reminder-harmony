import {
  buildMarkdownPreviewBlocks,
  MarkdownBlock,
  MarkdownBlockType,
  MarkdownInlineSpan,
  MarkdownTableRow,
  NoteTextColor,
  parseMarkdownBlocks
} from '../common/markdown';

@ComponentV2
export struct MarkdownRenderer {
  @Require @Param content: string;
  @Param compact: boolean = false;
  @Param maxPreviewBlocks: number = 5;
  @Param interactiveChecklist: boolean = false;
  @Param accentColor: Resource = $r('app.color.brand_primary');
  @Param emptyPlaceholder: string = '';

  @Event onToggleChecklist: (checklistIndex: number) => void = () => {};
  @Event onOpenLink: (url: string) => void = () => {};

  @Computed
  get blocks(): MarkdownBlock[] {
    if (this.compact) {
      return buildMarkdownPreviewBlocks(this.content, this.maxPreviewBlocks);
    }
    return parseMarkdownBlocks(this.content);
  }

  private getHeadingFontSize(level: number): number {
    if (this.compact) {
      if (level <= 1) {
        return 14;
      }
      if (level === 2) {
        return 13.5;
      }
      return 13;
    }
    if (level <= 1) {
      return 21;
    }
    if (level === 2) {
      return 18;
    }
    if (level === 3) {
      return 16;
    }
    return 15;
  }

  private getHeadingLineHeight(level: number): number {
    if (this.compact) {
      return 19;
    }
    if (level <= 1) {
      return 29;
    }
    if (level === 2) {
      return 26;
    }
    return 23;
  }

  private resolveNoteTextColor(noteColor: NoteTextColor): Resource | null {
    if (noteColor === 'red') {
      return $r('app.color.semantic_danger_text');
    }
    if (noteColor === 'amber') {
      return $r('app.color.semantic_warning_text');
    }
    if (noteColor === 'green') {
      return $r('app.color.semantic_success_text');
    }
    if (noteColor === 'blue') {
      return $r('app.color.brand_text');
    }
    if (noteColor === 'violet') {
      return $r('app.color.semantic_violet_text');
    }
    return null;
  }

  private resolveSpanColor(
    span: MarkdownInlineSpan,
    baseColor: Resource,
    isCheckedTask: boolean
  ): Resource {
    const noteRes = this.resolveNoteTextColor(span.noteColor);
    if (noteRes !== null) {
      return noteRes;
    }
    if (span.linkUrl.length > 0) {
      return $r('app.color.brand_text');
    }
    if (span.strikethrough || isCheckedTask) {
      return $r('app.color.text_muted');
    }
    if (span.bold) {
      return $r('app.color.text_title');
    }
    return baseColor;
  }

  private resolveSpanDecoration(
    span: MarkdownInlineSpan,
    isCheckedTask: boolean
  ): DecorationStyleInterface {
    if (span.strikethrough || isCheckedTask) {
      return {
        type: TextDecorationType.LineThrough,
        color: $r('app.color.text_muted')
      };
    }
    if (span.linkUrl.length > 0) {
      return {
        type: TextDecorationType.Underline,
        color: $r('app.color.brand_text')
      };
    }
    return {
      type: TextDecorationType.None
    };
  }

  private resolveTableAlign(align: string | undefined): TextAlign {
    if (align === 'center') {
      return TextAlign.Center;
    }
    if (align === 'right') {
      return TextAlign.End;
    }
    return TextAlign.Start;
  }

  private getSpanSignature(spans: MarkdownInlineSpan[]): string {
    let sig = '';
    for (let i = 0; i < spans.length; i++) {
      const s = spans[i];
      sig += `${s.text}|${s.bold ? 1 : 0}${s.italic ? 1 : 0}${s.strikethrough ? 1 : 0}${s.code ? 1 : 0}${s.noteColor}${s.linkUrl};`;
    }
    return sig;
  }

  private getBlockKey(block: MarkdownBlock, index: number): string {
    return `${index}:${block.type}:${block.level}:${block.checked ? 1 : 0}:${block.checklistIndex}:${block.marker}:${block.language}:${block.code.length}:${this.getSpanSignature(block.spans)}:${block.tableRows.length}`;
  }

  @Builder
  private buildInlineText(
    spans: MarkdownInlineSpan[],
    fontSize: number,
    lineHeight: number,
    baseColor: Resource,
    isHeading: boolean,
    isCheckedTask: boolean,
    maxLinesLimit: number,
    textAlign: TextAlign = TextAlign.Start
  ) {
    Text() {
      ForEach(spans, (span: MarkdownInlineSpan) => {
        if (span.code) {
          Span(span.text)
            .fontSize(Math.max(11, fontSize - 1))
            .fontFamily('monospace')
            .fontWeight(span.bold || isHeading ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
            .fontColor(this.resolveSpanColor(span, baseColor, isCheckedTask))
            .decoration(this.resolveSpanDecoration(span, isCheckedTask))
            .textBackgroundStyle({
              color: $r('app.color.md_code_bg'),
              radius: 4
            })
            .onClick(() => {
              if (!this.compact && span.linkUrl.length > 0) {
                this.onOpenLink(span.linkUrl);
              }
            })
        } else {
          Span(span.text)
            .fontSize(fontSize)
            .fontWeight(span.bold || isHeading ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
            .fontColor(this.resolveSpanColor(span, baseColor, isCheckedTask))
            .decoration(this.resolveSpanDecoration(span, isCheckedTask))
            .onClick(() => {
              if (!this.compact && span.linkUrl.length > 0) {
                this.onOpenLink(span.linkUrl);
              }
            })
        }
      }, (span: MarkdownInlineSpan, spanIndex: number) => `${spanIndex}:${span.text}:${span.bold ? 1 : 0}${span.italic ? 1 : 0}${span.strikethrough ? 1 : 0}${span.code ? 1 : 0}:${span.noteColor}:${span.linkUrl}`)
    }
    .fontSize(fontSize)
    .lineHeight(lineHeight)
    .fontColor(baseColor)
    .textAlign(textAlign)
    .maxLines(maxLinesLimit > 0 ? maxLinesLimit : 99999)
    .textOverflow(maxLinesLimit > 0 ? { overflow: TextOverflow.Ellipsis } : { overflow: TextOverflow.None })
    .width('100%')
    // 卡片预览中的 Span 不接管点击，保留外层卡片点击和表格横向滚动。
    .hitTestBehavior(this.compact ? HitTestMode.BLOCK_DESCENDANTS : HitTestMode.Default)
  }

  @Builder
  private buildTaskItem(block: MarkdownBlock) {
    Row({ space: this.compact ? 6 : 10 }) {
      Stack({ alignContent: Alignment.Center }) {
        if (block.checked) {
          Row()
            .width(this.compact ? 14 : 20)
            .height(this.compact ? 14 : 20)
            .borderRadius(this.compact ? 4 : 6)
            .backgroundColor(this.accentColor)
          Text('✓')
            .fontSize(this.compact ? 9 : 12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_on_brand'))
        } else {
          Row()
            .width(this.compact ? 14 : 20)
            .height(this.compact ? 14 : 20)
            .borderRadius(this.compact ? 4 : 6)
            .border({ width: 1.5, color: $r('app.color.border_strong') })
            .backgroundColor(Color.Transparent)
        }
      }
      .width(this.compact ? 16 : 26)
      .height(this.compact ? 18 : 26)
      .margin({ top: this.compact ? 0.5 : 0 })
      .hitTestBehavior(this.interactiveChecklist ? HitTestMode.Default : HitTestMode.BLOCK_DESCENDANTS)
      .onClick(() => {
        if (this.interactiveChecklist && block.checklistIndex >= 0) {
          this.onToggleChecklist(block.checklistIndex);
        }
      })

      Column() {
        this.buildInlineText(
          block.spans,
          this.compact ? 12.5 : 15,
          this.compact ? 18 : 24,
          block.checked ? $r('app.color.text_muted') : $r('app.color.text_primary'),
          false,
          block.checked,
          this.compact ? 2 : 0
        )
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: block.level * (this.compact ? 10 : 16) })
  }

  @Builder
  private buildBulletItem(block: MarkdownBlock) {
    Row({ space: this.compact ? 5 : 8 }) {
      Text(block.level > 0 ? '◦' : '•')
        .fontSize(this.compact ? 13 : 16)
        .lineHeight(this.compact ? 18 : 24)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_muted'))
        .width(this.compact ? 10 : 14)
        .textAlign(TextAlign.Center)

      Column() {
        this.buildInlineText(
          block.spans,
          this.compact ? 12.5 : 15,
          this.compact ? 18 : 24,
          $r('app.color.text_primary'),
          false,
          false,
          this.compact ? 2 : 0
        )
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: block.level * (this.compact ? 10 : 16) })
  }

  @Builder
  private buildOrderedItem(block: MarkdownBlock) {
    Row({ space: this.compact ? 5 : 8 }) {
      Text(block.marker)
        .fontSize(this.compact ? 12 : 14)
        .lineHeight(this.compact ? 18 : 24)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_muted'))
        .constraintSize({ minWidth: this.compact ? 16 : 22 })

      Column() {
        this.buildInlineText(
          block.spans,
          this.compact ? 12.5 : 15,
          this.compact ? 18 : 24,
          $r('app.color.text_primary'),
          false,
          false,
          this.compact ? 2 : 0
        )
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: block.level * (this.compact ? 10 : 16) })
  }

  @Builder
  private buildQuoteBlock(block: MarkdownBlock) {
    Column() {
      this.buildInlineText(
        block.spans,
        this.compact ? 12 : 14.5,
        this.compact ? 18 : 23,
        $r('app.color.text_muted'),
        false,
        false,
        this.compact ? 2 : 0
      )
    }
    .width('100%')
    .padding(this.compact ? { left: 10, right: 8, top: 5, bottom: 5 } : { left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor($r('app.color.md_quote_bg'))
    .border({
      width: { left: 3 },
      color: $r('app.color.md_quote_bar')
    })
    .borderRadius({ topRight: 8, bottomRight: 8, topLeft: 2, bottomLeft: 2 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private buildCodeBlock(block: MarkdownBlock) {
    Column({ space: this.compact ? 2 : 6 }) {
      if (!this.compact && block.language.length > 0) {
        Text(block.language)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_muted'))
      }
      if (this.compact) {
        Text(block.code.length > 0 ? block.code : ' ')
          .fontSize(11.5)
          .lineHeight(16)
          .fontFamily('monospace')
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      } else {
        Scroll() {
          Text(block.code.length > 0 ? block.code : ' ')
            .fontSize(13)
            .lineHeight(20)
            .fontFamily('monospace')
            .fontColor($r('app.color.text_primary'))
        }
        .scrollable(ScrollDirection.Horizontal)
        .align(Alignment.TopStart)
        .scrollBar(BarState.Off)
        .width('100%')
      }
    }
    .width('100%')
    .padding(this.compact ? { left: 8, right: 8, top: 6, bottom: 6 } : { left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor($r('app.color.md_code_bg'))
    .borderRadius(this.compact ? 8 : 10)
    .border({ width: 1, color: $r('app.color.md_code_border') })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private buildTableBlock(block: MarkdownBlock) {
    Scroll() {
      Column() {
        // 表头
        Row() {
          ForEach(block.tableHeaders, (cell: MarkdownInlineSpan[], colIdx: number) => {
            Column() {
              this.buildInlineText(
                cell,
                this.compact ? 11.5 : 13,
                this.compact ? 16 : 20,
                $r('app.color.text_title'),
                true,
                false,
                this.compact ? 1 : 0,
                this.resolveTableAlign(block.tableAligns[colIdx])
              )
            }
            .width(this.compact ? 72 : 108)
            .padding(this.compact ? { left: 6, right: 6, top: 4, bottom: 4 } : { left: 10, right: 10, top: 7, bottom: 7 })
            .border({
              width: { right: colIdx < block.tableHeaders.length - 1 ? 1 : 0 },
              color: $r('app.color.md_code_border')
            })
          }, (_cell: MarkdownInlineSpan[], colIdx: number) => `th:${colIdx}`)
        }
        .backgroundColor($r('app.color.md_table_header_bg'))

        // 数据行
        ForEach(
          this.compact ? block.tableRows.slice(0, 2) : block.tableRows,
          (row: MarkdownTableRow, rowIdx: number) => {
            Row() {
              ForEach(row.cells, (cell: MarkdownInlineSpan[], colIdx: number) => {
                Column() {
                  this.buildInlineText(
                    cell,
                    this.compact ? 11.5 : 13,
                    this.compact ? 16 : 20,
                    $r('app.color.text_primary'),
                    false,
                    false,
                    this.compact ? 1 : 0,
                    this.resolveTableAlign(block.tableAligns[colIdx])
                  )
                }
                .width(this.compact ? 72 : 108)
                .padding(this.compact ? { left: 6, right: 6, top: 4, bottom: 4 } : { left: 10, right: 10, top: 7, bottom: 7 })
                .border({
                  width: { right: colIdx < row.cells.length - 1 ? 1 : 0 },
                  color: $r('app.color.md_code_border')
                })
              }, (_cell: MarkdownInlineSpan[], colIdx: number) => `td:${rowIdx}:${colIdx}`)
            }
            .border({ width: { top: 1 }, color: $r('app.color.md_code_border') })
          },
          (_row: MarkdownTableRow, rowIdx: number) => `tr:${rowIdx}`
        )
      }
      .borderRadius(8)
      .clip(true)
      .border({ width: 1, color: $r('app.color.md_code_border') })
    }
    .scrollable(ScrollDirection.Horizontal)
    .align(Alignment.TopStart)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  private buildBlock(block: MarkdownBlock) {
    if (block.type === MarkdownBlockType.HEADING) {
      Column() {
        this.buildInlineText(
          block.spans,
          this.getHeadingFontSize(block.level),
          this.getHeadingLineHeight(block.level),
          $r('app.color.text_title'),
          true,
          false,
          this.compact ? 1 : 0
        )
      }
      .width('100%')
      .padding({ top: this.compact ? 1 : (block.level <= 2 ? 6 : 3) })
      .alignItems(HorizontalAlign.Start)
    } else if (block.type === MarkdownBlockType.TASK_ITEM) {
      this.buildTaskItem(block)
    } else if (block.type === MarkdownBlockType.BULLET_ITEM) {
      this.buildBulletItem(block)
    } else if (block.type === MarkdownBlockType.ORDERED_ITEM) {
      this.buildOrderedItem(block)
    } else if (block.type === MarkdownBlockType.BLOCKQUOTE) {
      this.buildQuoteBlock(block)
    } else if (block.type === MarkdownBlockType.CODE_BLOCK) {
      this.buildCodeBlock(block)
    } else if (block.type === MarkdownBlockType.THEMATIC_BREAK) {
      Divider()
        .color($r('app.color.border_subtle'))
        .margin({ top: 4, bottom: 4 })
    } else if (block.type === MarkdownBlockType.TABLE) {
      this.buildTableBlock(block)
    } else {
      this.buildInlineText(
        block.spans,
        this.compact ? 13 : 15,
        this.compact ? 19 : 24,
        $r('app.color.text_primary'),
        false,
        false,
        this.compact ? 3 : 0
      )
    }
  }

  build() {
    Column({ space: this.compact ? 5 : 10 }) {
      if (this.blocks.length === 0) {
        if (this.emptyPlaceholder.length > 0) {
          Text(this.emptyPlaceholder)
            .fontSize(this.compact ? 13 : 15)
            .lineHeight(this.compact ? 19 : 23)
            .fontColor($r('app.color.text_faint'))
            .width('100%')
        }
      } else {
        ForEach(this.blocks, (block: MarkdownBlock) => {
          this.buildBlock(block)
        }, (block: MarkdownBlock, index: number) => this.getBlockKey(block, index))
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
