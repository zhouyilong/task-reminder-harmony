// “今日”页需要关注面板（v3.2.26 + v3.2.27）。

import {
  ATTENTION_DEFAULT_LIMIT,
  AttentionItem,
  AttentionTone
} from '../common/attentionLogic';
import { formatRelativeBusinessTime } from '../common/time';
import { AppStore } from '../stores/AppStore';
import { AttentionStore } from '../stores/AttentionStore';
import { WorkbenchAppIcon } from './WorkbenchAppIcon';

interface AppIconMeta {
  icon: string;
  color: string;
}

@ComponentV2
export struct AttentionPanel {
  @Local appStore: AppStore = AppStore.obtain();
  @Local attentionStore: AttentionStore = AttentionStore.obtain();
  @Local expanded: boolean = false;
  @Local addingKeys: string[] = [];

  private appMeta(appKey: string): AppIconMeta {
    switch (appKey) {
      case 'inventory':
        return { icon: 'box', color: 'amber' };
      case 'reading':
        return { icon: 'book', color: 'green' };
      case 'family':
        return { icon: 'users', color: 'rose' };
      default:
        return { icon: 'star', color: 'slate' };
    }
  }

  private toneTextColor(tone: AttentionTone): Resource {
    if (tone === 'danger') {
      return $r('app.color.semantic_danger_text');
    }
    if (tone === 'warning') {
      return $r('app.color.semantic_warning_text');
    }
    return $r('app.color.brand_text');
  }

  private toneSoftColor(tone: AttentionTone): Resource {
    if (tone === 'danger') {
      return $r('app.color.semantic_danger_soft');
    }
    if (tone === 'warning') {
      return $r('app.color.semantic_warning_soft');
    }
    return $r('app.color.brand_soft');
  }

  private visibleSlice(): AttentionItem[] {
    const all = this.attentionStore.items;
    if (this.expanded || all.length <= ATTENTION_DEFAULT_LIMIT) {
      return all;
    }
    return all.slice(0, ATTENTION_DEFAULT_LIMIT);
  }

  private openItem(item: AttentionItem): void {
    if (item.dismissOnOpen) {
      this.attentionStore.ignoreItem(item).catch(() => {});
    }
    if (item.target !== null) {
      this.appStore.openWorkbenchTarget(item.target);
    } else {
      this.appStore.openWorkbenchTarget({ app: item.app });
    }
  }

  private async handleAddTodo(item: AttentionItem): Promise<void> {
    if (this.addingKeys.includes(item.key)) {
      return;
    }
    this.addingKeys = this.addingKeys.concat(item.key);
    try {
      const created = await this.attentionStore.addItemToTodo(item);
      await this.appStore.reloadLocalData();
      this.appStore.showToast(created ? '已加入待办' : '该待办已存在');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '加入待办失败');
    } finally {
      this.addingKeys = this.addingKeys.filter((k: string): boolean => k !== item.key);
    }
  }

  build() {
    if (this.appStore.loggedIn && this.attentionStore.items.length > 0) {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text(`需要关注 (${this.attentionStore.items.length})`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Blank()
          if (!this.attentionStore.online && this.attentionStore.syncedAt.length > 0) {
            Text(`离线 · ${formatRelativeBusinessTime(this.attentionStore.syncedAt)}`)
              .fontSize(11)
              .fontColor($r('app.color.text_faint'))
          }
        }
        .width('100%')

        Column({ space: 8 }) {
          ForEach(this.visibleSlice(), (item: AttentionItem) => {
            Row({ space: 10 }) {
              WorkbenchAppIcon({
                icon: this.appMeta(item.app).icon,
                color: this.appMeta(item.app).color,
                iconSize: 32
              })

              Column({ space: 3 }) {
                Row({ space: 6 }) {
                  Text(item.title)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(item.status)
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.toneTextColor(item.tone))
                    .backgroundColor(this.toneSoftColor(item.tone))
                    .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                    .borderRadius(999)
                }
                .width('100%')

                Row({ space: 8 }) {
                  if (item.note.length > 0) {
                    Text(item.note)
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  } else {
                    Blank()
                  }

                  if (item.todo !== null && this.attentionStore.getTodoState(item) === 'none') {
                    Text(this.addingKeys.includes(item.key) ? '加入中…' : '+ 待办')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.brand_text'))
                      .backgroundColor($r('app.color.brand_soft'))
                      .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                      .borderRadius(999)
                      .onClick(() => {
                        this.handleAddTodo(item).catch(() => {});
                      })
                  }

                  Text('忽略')
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                    .padding({ left: 4, right: 2, top: 2, bottom: 2 })
                    .onClick(() => {
                      this.attentionStore.ignoreItem(item).catch(() => {});
                    })
                }
                .width('100%')
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .padding(11)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => this.openItem(item))
          }, (item: AttentionItem) => `${item.key}:${item.date ?? ''}:${item.status}:${this.attentionStore.dataVersion}`)

          if (this.attentionStore.items.length > ATTENTION_DEFAULT_LIMIT) {
            Text(this.expanded
              ? '收起'
              : `还有 ${this.attentionStore.items.length - ATTENTION_DEFAULT_LIMIT} 条，点击展开`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 6, bottom: 4 })
              .onClick(() => {
                this.expanded = !this.expanded;
              })
          }
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }
}
