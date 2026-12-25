import {
  FAMILY_FEATURE_CORE,
  INVENTORY_FEATURE_CORE,
  READING_FEATURE_CORE,
  WORKBENCH_DEFAULT_MAX_TABS,
  WORKBENCH_MAX_TABS_LIMIT,
  WORKBENCH_MIN_TABS
} from '../common/constants';
import { InventorySpace } from '../models/inventoryModels';
import { AppStore } from '../stores/AppStore';
import { AttentionStore } from '../stores/AttentionStore';
import { FamilyStore } from '../stores/FamilyStore';

function buildTabCountOptions(): number[] {
  const options: number[] = [];
  for (let count = WORKBENCH_MIN_TABS; count <= WORKBENCH_MAX_TABS_LIMIT; count++) {
    options.push(count);
  }
  return options;
}

const TAB_COUNT_OPTIONS: number[] = buildTabCountOptions();

@ComponentV2
export struct WorkbenchSettingsSheet {
  @Local store: AppStore = AppStore.obtain();
  @Local attentionStore: AttentionStore = AttentionStore.obtain();
  @Local familyStore: FamilyStore = FamilyStore.obtain();
  @Local saving: boolean = false;
  @Event onClose: () => void = () => {};

  private isDefault(): boolean {
    return this.store.workbenchMaxTabs === WORKBENCH_DEFAULT_MAX_TABS;
  }

  private async handleSelectMaxTabs(count: number): Promise<void> {
    if (this.saving || count === this.store.workbenchMaxTabs) {
      return;
    }
    this.saving = true;
    try {
      await this.store.setWorkbenchMaxTabs(count);
    } catch {
      this.store.showToast('保存工作台设置失败');
    } finally {
      this.saving = false;
    }
  }

  private async handleReset(): Promise<void> {
    if (this.saving || this.isDefault()) {
      return;
    }
    this.saving = true;
    try {
      await this.store.resetWorkbenchSettings();
      this.store.showToast('已恢复默认设置');
    } catch {
      this.store.showToast('恢复默认设置失败');
    } finally {
      this.saving = false;
    }
  }

  build() {
    Column({ space: 16 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('工作台设置')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text('保存在本机，立即生效')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Button('恢复默认')
          .type(ButtonType.Capsule)
          .height(30)
          .fontSize(12)
          .fontColor(this.isDefault() ? $r('app.color.text_faint') : $r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .enabled(!this.saving && !this.isDefault())
          .opacity(this.isDefault() ? 0.55 : 1)
          .onClick(() => {
            this.handleReset().catch(() => {});
          })

        Button('完成')
          .type(ButtonType.Capsule)
          .height(30)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')

      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 12 }) {
            Row({ space: 8 }) {
              Text('标签栏')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Blank()
              Text(`当前最多保留 ${this.store.workbenchMaxTabs} 个`)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
            }
            .width('100%')

            Column({ space: 8 }) {
              Text('同时保留的应用')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .width('100%')

              GridRow({ columns: 3, gutter: { x: 8, y: 8 } }) {
                ForEach(TAB_COUNT_OPTIONS, (count: number) => {
                  GridCol() {
                    Column({ space: 2 }) {
                      Text(`${count} 个`)
                        .fontSize(14)
                        .fontWeight(this.store.workbenchMaxTabs === count ? FontWeight.Bold : FontWeight.Medium)
                        .fontColor(this.store.workbenchMaxTabs === count
                          ? $r('app.color.text_on_brand')
                          : $r('app.color.text_title'))
                      if (count === WORKBENCH_DEFAULT_MAX_TABS) {
                        Text('默认')
                          .fontSize(10)
                          .fontColor(this.store.workbenchMaxTabs === count
                            ? $r('app.color.text_on_brand')
                            : $r('app.color.text_faint'))
                          .opacity(this.store.workbenchMaxTabs === count ? 0.88 : 1)
                      }
                    }
                    .width('100%')
                    .height(48)
                    .justifyContent(FlexAlign.Center)
                    .alignItems(HorizontalAlign.Center)
                    .backgroundColor(this.store.workbenchMaxTabs === count
                      ? $r('app.color.brand_primary')
                      : $r('app.color.bg_surface'))
                    .borderRadius(12)
                    .border({
                      width: 1,
                      color: this.store.workbenchMaxTabs === count
                        ? $r('app.color.brand_primary')
                        : $r('app.color.border_subtle')
                    })
                    .onClick(() => {
                      this.handleSelectMaxTabs(count).catch(() => {});
                    })
                  }
                }, (count: number) => `wb-max-tabs-${count}`)
              }
              .width('100%')

              Text('超出时自动关闭最久没有使用的应用（不会关掉当前应用）。')
                .fontSize(12)
                .lineHeight(18)
                .fontColor($r('app.color.text_muted'))
                .width('100%')

              if (this.store.workbenchOpenTabs.length > 0) {
                Text(`当前已打开 ${this.store.workbenchOpenTabs.length} 个应用，调小上限后会立即关闭多余标签。`)
                  .fontSize(11)
                  .lineHeight(16)
                  .fontColor($r('app.color.text_faint'))
                  .width('100%')
              }
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(14)
          .border({ width: 1, color: $r('app.color.border_subtle') })

          // “今日”页需要关注开关（v3.2.26 + v3.2.27）
          if (this.store.loggedIn && (this.store.supportsInventoryFeature(INVENTORY_FEATURE_CORE) ||
            this.store.supportsReadingFeature(READING_FEATURE_CORE) ||
            this.store.supportsFamilyFeature(FAMILY_FEATURE_CORE))) {
            Column({ space: 10 }) {
              Text('在“今日”页显示需要关注的内容')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .width('100%')

              if (this.store.supportsInventoryFeature(INVENTORY_FEATURE_CORE)) {
                this.buildAttentionToggleRow('inventory', '物品管理', '到期、保修、借出、库存不足、待采购与邀请')
              }
              if (this.store.supportsReadingFeature(READING_FEATURE_CORE)) {
                this.buildAttentionToggleRow('reading', '阅读成长', '今日未达标或落后的阅读计划与邀请')
              }
              if (this.store.supportsFamilyFeature(FAMILY_FEATURE_CORE)) {
                this.buildAttentionToggleRow('family', '家庭日历', '逾期的家庭待办与别人新安排给你的事')
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })
          }

          // 家庭日历本机提醒开关（v3.2.27）
          if (this.store.loggedIn && this.store.supportsFamilyFeature(FAMILY_FEATURE_CORE) &&
            this.familyStore.spaces.length > 0) {
            Column({ space: 10 }) {
              Text('家庭日历提醒（仅对本机生效）')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .width('100%')

              ForEach(this.familyStore.spaces, (space: InventorySpace) => {
                Row({ space: 10 }) {
                  Column({ space: 2 }) {
                    Text(space.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                    Text(this.familyStore.isSpaceMuted(space.id) ? '本机已关闭该家庭的到点提醒' : '到点提醒与自己有关的安排')
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Toggle({ type: ToggleType.Switch, isOn: !this.familyStore.isSpaceMuted(space.id) })
                    .selectedColor($r('app.color.brand_primary'))
                    .onChange((isOn: boolean) => {
                      const currentlyOn = !this.familyStore.isSpaceMuted(space.id);
                      if (isOn !== currentlyOn) {
                        this.familyStore.toggleSpaceMuted(space.id).catch(() => {});
                      }
                    })
                }
                .width('100%')
              }, (space: InventorySpace) => `${space.id}:${this.familyStore.isSpaceMuted(space.id) ? 0 : 1}`)
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })
          }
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

  @Builder
  private buildAttentionToggleRow(appKey: string, title: string, desc: string) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Text(desc)
          .fontSize(11)
          .fontColor($r('app.color.text_muted'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: this.attentionStore.isAppEnabled(appKey) })
        .selectedColor($r('app.color.brand_primary'))
        .onChange((isOn: boolean) => {
          if (isOn !== this.attentionStore.isAppEnabled(appKey)) {
            this.attentionStore.setAppEnabled(appKey, isOn).catch(() => {});
          }
        })
    }
    .width('100%')
  }
}
