import { WORKBENCH_MAX_FAVORITES } from '../common/constants';
import { moveWorkbenchFavorite } from '../common/workbenchCatalog';
import { WorkbenchAppInfo } from '../models/workbenchModels';
import { AppStore } from '../stores/AppStore';
import { WorkbenchAppIcon } from './WorkbenchAppIcon';

@ComponentV2
export struct WorkbenchFavoritesSheet {
  @Local store: AppStore = AppStore.obtain();
  @Local draft: string[] = [];
  @Local saving: boolean = false;
  @Event onClose: () => void = () => {};

  aboutToAppear(): void {
    this.draft = this.store.getEffectiveWorkbenchFavorites();
  }

  private getRestApps(): WorkbenchAppInfo[] {
    const visible = this.store.getVisibleWorkbenchApps();
    return visible.filter((app: WorkbenchAppInfo): boolean => !this.draft.includes(app.key));
  }

  private moveItem(from: number, to: number): void {
    this.draft = moveWorkbenchFavorite(this.draft, from, to);
  }

  private removeItem(key: string): void {
    this.draft = this.draft.filter((item: string): boolean => item !== key);
  }

  private addItem(key: string): void {
    if (this.draft.length >= WORKBENCH_MAX_FAVORITES || this.draft.includes(key)) {
      return;
    }
    this.draft = this.draft.concat(key);
  }

  private resetToFeatured(): void {
    this.draft = this.store.getVisibleWorkbenchApps()
      .filter((app: WorkbenchAppInfo): boolean => app.featured)
      .map<string>((app: WorkbenchAppInfo): string => app.key);
  }

  private async handleSave(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    try {
      await this.store.setWorkbenchFavorites(this.draft);
      this.store.showToast('常用应用已保存');
      this.onClose();
    } catch {
      this.store.showToast('保存常用应用失败');
    } finally {
      this.saving = false;
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('管理常用')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text(this.store.workbenchPrefsSupported ? '常用跟账号保存在云端，换设备也在' : '常用保存在本机')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Button('恢复推荐')
          .type(ButtonType.Capsule)
          .height(30)
          .fontSize(12)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.resetToFeatured();
          })

        Button(this.saving ? '保存中…' : '保存')
          .type(ButtonType.Capsule)
          .height(30)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .enabled(!this.saving)
          .onClick(() => {
            this.handleSave().catch(() => {});
          })
      }
      .width('100%')
      .padding({ right: 36 })

      Scroll() {
        Column({ space: 16 }) {
          // 已添加列表
          Column({ space: 8 }) {
            Row() {
              Text(`已添加 ${this.draft.length} / ${WORKBENCH_MAX_FAVORITES}`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
              Blank()
              Text('使用箭头调整展示顺序')
                .fontSize(11)
                .fontColor($r('app.color.text_faint'))
            }
            .width('100%')

            if (this.draft.length === 0) {
              Text('还没有常用应用，请从下方添加')
                .fontSize(13)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 18, bottom: 18 })
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(12)
            } else {
              Column({ space: 6 }) {
                ForEach(this.draft, (key: string, index: number) => {
                  Row({ space: 10 }) {
                    if (this.store.getWorkbenchAppByKey(key) !== null) {
                      WorkbenchAppIcon({
                        icon: (this.store.getWorkbenchAppByKey(key) as WorkbenchAppInfo).icon,
                        color: (this.store.getWorkbenchAppByKey(key) as WorkbenchAppInfo).color,
                        iconSize: 30
                      })
                      Text((this.store.getWorkbenchAppByKey(key) as WorkbenchAppInfo).name)
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    } else {
                      Text(`${key}（已下架）`)
                        .fontSize(13)
                        .fontColor($r('app.color.text_faint'))
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }

                    Button('↑')
                      .type(ButtonType.Normal)
                      .width(30)
                      .height(28)
                      .fontSize(13)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_elevated'))
                      .borderRadius(8)
                      .border({ width: 1, color: $r('app.color.border_subtle') })
                      .enabled(index > 0)
                      .opacity(index > 0 ? 1 : 0.4)
                      .onClick(() => {
                        this.moveItem(index, index - 1);
                      })

                    Button('↓')
                      .type(ButtonType.Normal)
                      .width(30)
                      .height(28)
                      .fontSize(13)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_elevated'))
                      .borderRadius(8)
                      .border({ width: 1, color: $r('app.color.border_subtle') })
                      .enabled(index < this.draft.length - 1)
                      .opacity(index < this.draft.length - 1 ? 1 : 0.4)
                      .onClick(() => {
                        this.moveItem(index, index + 1);
                      })

                    Button('移出')
                      .type(ButtonType.Normal)
                      .height(28)
                      .fontSize(12)
                      .fontColor($r('app.color.semantic_danger_text'))
                      .backgroundColor($r('app.color.semantic_danger_soft'))
                      .borderRadius(8)
                      .padding({ left: 10, right: 10 })
                      .onClick(() => {
                        this.removeItem(key);
                      })
                  }
                  .width('100%')
                  .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(12)
                  .alignItems(VerticalAlign.Center)
                }, (key: string, index: number) => `${index}-${key}`)
              }
              .width('100%')
            }
          }
          .width('100%')

          // 可添加列表
          Column({ space: 8 }) {
            Text('可添加')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
              .width('100%')

            if (this.getRestApps().length === 0) {
              Text('全部应用都已加入常用')
                .fontSize(13)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 18, bottom: 18 })
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(12)
            } else {
              Column({ space: 6 }) {
                ForEach(this.getRestApps(), (app: WorkbenchAppInfo) => {
                  Row({ space: 10 }) {
                    WorkbenchAppIcon({
                      icon: app.icon,
                      color: app.color,
                      iconSize: 30
                    })
                    Column({ space: 2 }) {
                      Text(app.name)
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                      Text(this.store.getWorkbenchCategoryName(app.category))
                        .fontSize(11)
                        .fontColor($r('app.color.text_faint'))
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    Button('添加')
                      .type(ButtonType.Capsule)
                      .height(28)
                      .fontSize(12)
                      .fontColor($r('app.color.brand_text'))
                      .backgroundColor($r('app.color.brand_soft'))
                      .padding({ left: 12, right: 12 })
                      .enabled(this.draft.length < WORKBENCH_MAX_FAVORITES)
                      .opacity(this.draft.length < WORKBENCH_MAX_FAVORITES ? 1 : 0.45)
                      .onClick(() => {
                        this.addItem(app.key);
                      })
                  }
                  .width('100%')
                  .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(12)
                  .alignItems(VerticalAlign.Center)
                }, (app: WorkbenchAppInfo) => app.key)
              }
              .width('100%')
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding({ bottom: this.store.bottomAvoidVp + 16 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 16 })
    .backgroundColor($r('app.color.bg_surface'))
  }
}
