import { WORKBENCH_FEATURE_CATALOG } from '../../common/constants';
import {
  appsInWorkbenchCategory,
  searchWorkbenchApps,
  WORKBENCH_ALL_CATEGORY
} from '../../common/workbenchCatalog';
import { WorkbenchAppIcon } from '../../components/WorkbenchAppIcon';
import { WorkbenchFavoritesSheet } from '../../components/WorkbenchFavoritesSheet';
import { WorkbenchSettingsSheet } from '../../components/WorkbenchSettingsSheet';
import { WorkbenchAppInfo, WorkbenchCategoryTab } from '../../models/workbenchModels';
import { AppStore } from '../../stores/AppStore';
import { AttentionStore } from '../../stores/AttentionStore';
import { DriveAppView } from './apps/drive/DriveAppView';
import { FamilyAppView } from './apps/family/FamilyAppView';
import { InventoryAppView } from './apps/inventory/InventoryAppView';
import { ReadingAppView } from './apps/reading/ReadingAppView';
import { JsonFormatAppView } from './apps/JsonFormatAppView';
import { PasswordGenAppView } from './apps/PasswordGenAppView';
import { QrGenerateAppView } from './apps/QrGenerateAppView';
import { RandomPickAppView } from './apps/RandomPickAppView';
import { TimestampAppView } from './apps/TimestampAppView';
import { WorkdayCalcAppView } from './apps/WorkdayCalcAppView';

interface WorkbenchTabMeta {
  name: string;
  icon: string;
  color: string;
  removed: boolean;
}

type WorkbenchSheetKind = 'none' | 'favorites' | 'settings';

@ComponentV2
export struct WorkbenchView {
  @Local store: AppStore = AppStore.obtain();
  @Local attentionStore: AttentionStore = AttentionStore.obtain();
  @Local selectedCategory: string = WORKBENCH_ALL_CATEGORY;
  @Local query: string = '';
  @Local activeSheet: WorkbenchSheetKind = 'none';
  @Local sheetOpen: boolean = false;

  aboutToAppear(): void {
    this.store.loadWorkbench().catch(() => {});
  }

  private getVisibleApps(): WorkbenchAppInfo[] {
    return this.store.getVisibleWorkbenchApps();
  }

  private isSearching(): boolean {
    return this.query.trim().length > 0;
  }

  private getShownApps(): WorkbenchAppInfo[] {
    const visible = this.getVisibleApps();
    if (this.isSearching()) {
      return searchWorkbenchApps(visible, this.query);
    }
    const tabs = this.store.getWorkbenchCategoryTabs();
    const validKey = tabs.some((tab: WorkbenchCategoryTab): boolean => tab.key === this.selectedCategory)
      ? this.selectedCategory
      : WORKBENCH_ALL_CATEGORY;
    return appsInWorkbenchCategory(visible, this.store.workbenchCatalog.categories, validKey);
  }

  private getEffectiveCategory(): string {
    const tabs = this.store.getWorkbenchCategoryTabs();
    return tabs.some((tab: WorkbenchCategoryTab): boolean => tab.key === this.selectedCategory)
      ? this.selectedCategory
      : WORKBENCH_ALL_CATEGORY;
  }

  private getTabMeta(key: string): WorkbenchTabMeta {
    const app = this.store.getWorkbenchAppByKey(key);
    if (app !== null) {
      return { name: app.name, icon: app.icon, color: app.color, removed: false };
    }
    return { name: '已下架', icon: 'star', color: 'slate', removed: true };
  }

  private showLegacyServerNotice(): boolean {
    return this.store.workbenchLoadError.length === 0 &&
      this.store.workbenchSource === 'builtin' &&
      this.store.loggedIn &&
      !this.store.supportsWorkbenchFeature(WORKBENCH_FEATURE_CATALOG);
  }

  private openSheet(kind: WorkbenchSheetKind): void {
    this.activeSheet = kind;
    this.sheetOpen = kind !== 'none';
  }

  private closeSheet(): void {
    this.sheetOpen = false;
    this.activeSheet = 'none';
  }

  private getSheetDetents(): [SheetSize, SheetSize] {
    if (this.activeSheet === 'settings') {
      return [SheetSize.MEDIUM, SheetSize.LARGE];
    }
    return [SheetSize.LARGE, SheetSize.MEDIUM];
  }

  @Builder
  private buildActiveSheet() {
    if (this.activeSheet === 'favorites') {
      WorkbenchFavoritesSheet({
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'settings') {
      WorkbenchSettingsSheet({
        onClose: () => {
          this.closeSheet();
        }
      })
    }
  }

  @Builder
  private buildAppBar() {
    Row({ space: 6 }) {
      Row({ space: 4 }) {
        Text('‹')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.store.workbenchActiveApp.length === 0
            ? $r('app.color.brand_text')
            : $r('app.color.text_primary'))
        Text('工作台')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.store.workbenchActiveApp.length === 0
            ? $r('app.color.brand_text')
            : $r('app.color.text_primary'))
      }
      .height(34)
      .padding({ left: 10, right: 12 })
      .backgroundColor(this.store.workbenchActiveApp.length === 0
        ? $r('app.color.brand_soft')
        : $r('app.color.bg_muted'))
      .borderRadius(10)
      .border({
        width: 1,
        color: this.store.workbenchActiveApp.length === 0
          ? $r('app.color.brand_border')
          : $r('app.color.border_subtle')
      })
      .onClick(() => {
        this.store.goWorkbenchHome();
      })

      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.store.workbenchOpenTabs, (key: string) => {
            Row({ space: 6 }) {
              Row({ space: 6 }) {
                WorkbenchAppIcon({
                  icon: this.getTabMeta(key).icon,
                  color: this.getTabMeta(key).color,
                  iconSize: 20
                })
                Text(this.getTabMeta(key).name)
                  .fontSize(12)
                  .fontWeight(this.store.workbenchActiveApp === key ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.store.workbenchActiveApp === key
                    ? $r('app.color.text_title')
                    : $r('app.color.text_muted'))
                  .maxLines(1)
              }
              .onClick(() => {
                this.store.activateWorkbenchApp(key);
              })

              Text('×')
                .fontSize(15)
                .fontColor($r('app.color.text_faint'))
                .padding({ left: 4, right: 2 })
                .onClick(() => {
                  this.store.closeWorkbenchApp(key);
                })
            }
            .height(34)
            .padding({ left: 8, right: 8 })
            .backgroundColor(this.store.workbenchActiveApp === key
              ? $r('app.color.bg_elevated')
              : $r('app.color.bg_muted'))
            .borderRadius(10)
            .border({
              width: 1,
              color: this.store.workbenchActiveApp === key
                ? $r('app.color.brand_border')
                : Color.Transparent
            })
            .opacity(this.getTabMeta(key).removed ? 0.55 : 1)
            .alignItems(VerticalAlign.Center)
          }, (key: string) => key)
        }
      }
      .layoutWeight(1)
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)

      if (this.store.workbenchActiveApp.length > 0 &&
        this.store.getWorkbenchAppByKey(this.store.workbenchActiveApp) !== null) {
        Text(this.store.isWorkbenchFavorite(this.store.workbenchActiveApp) ? '★' : '☆')
          .fontSize(18)
          .fontColor(this.store.isWorkbenchFavorite(this.store.workbenchActiveApp)
            ? $r('app.color.semantic_warning')
            : $r('app.color.text_faint'))
          .width(34)
          .height(34)
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.bg_muted'))
          .borderRadius(10)
          .onClick(() => {
            this.store.toggleWorkbenchFavoriteApp(this.store.workbenchActiveApp).catch(() => {});
          })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
    .backgroundColor($r('app.color.bg_base'))
    .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private buildSubApp(key: string) {
    if (this.store.getWorkbenchAppByKey(key) === null) {
      Column({ space: 12 }) {
        Text('该应用已下架')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Text('管理员已在后台下架此应用，关闭后不再显示。')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
        Button('关闭')
          .type(ButtonType.Capsule)
          .height(36)
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .padding({ left: 20, right: 20 })
          .onClick(() => {
            this.store.closeWorkbenchApp(key);
          })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .padding(24)
    } else if (key === 'family') {
      FamilyAppView()
    } else if (key === 'drive') {
      DriveAppView()
    } else if (key === 'inventory') {
      InventoryAppView()
    } else if (key === 'reading') {
      ReadingAppView()
    } else if (key === 'workday-calc') {
      WorkdayCalcAppView()
    } else if (key === 'timestamp') {
      TimestampAppView()
    } else if (key === 'json-format') {
      JsonFormatAppView()
    } else if (key === 'qr-generate') {
      QrGenerateAppView()
    } else if (key === 'random-pick') {
      RandomPickAppView()
    } else if (key === 'password-gen') {
      PasswordGenAppView()
    }
  }

  @Builder
  private buildHomeContent() {
    Column() {
      // 仅在没有顶部应用栏时渲染大标题栏；有应用栏时标题区紧接在应用栏下方更紧凑
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('工作台')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text(`${this.getVisibleApps().length} 个可用应用`)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        Row({ space: 8 }) {
          Button('设置')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_surface'))
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding({ left: 14, right: 14 })
            .onClick(() => {
              this.openSheet('settings');
            })

          Button('管理常用')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_text'))
            .backgroundColor($r('app.color.brand_soft'))
            .border({ width: 1, color: $r('app.color.brand_border') })
            .padding({ left: 14, right: 14 })
            .onClick(() => {
              this.openSheet('favorites');
            })
        }
      }
      .width('100%')
      .padding({
        left: 16,
        right: 16,
        top: this.store.workbenchOpenTabs.length > 0 ? 12 : this.store.topAvoidVp + 8,
        bottom: 10
      })

      // 搜索框
      Row({ space: 8 }) {
        TextInput({ placeholder: '搜索应用名称、说明或拼音首字母', text: this.query })
          .layoutWeight(1)
          .height(40)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_faint'))
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(999)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .padding({ left: 14, right: 14 })
          .onChange((val: string) => {
            this.query = val;
          })

        if (this.query.length > 0) {
          Text('清除')
            .fontSize(13)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 4, right: 4 })
            .onClick(() => {
              this.query = '';
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 10 })

      Scroll() {
        Column({ space: 16 }) {
          // 异常/降级提示
          if (this.store.workbenchLoadError.length > 0) {
            Row({ space: 8 }) {
              Text(this.store.workbenchLoadError)
                .fontSize(12)
                .fontColor($r('app.color.semantic_warning_text'))
                .layoutWeight(1)
              Text('重试')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .onClick(() => {
                  this.store.loadWorkbench(true).catch(() => {});
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .backgroundColor($r('app.color.semantic_warning_soft'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.semantic_warning_border') })
          } else if (this.showLegacyServerNotice()) {
            Text('当前服务端不支持应用管理，显示全部内置应用。')
              .fontSize(12)
              .fontColor($r('app.color.semantic_warning_text'))
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.semantic_warning_soft'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.semantic_warning_border') })
          }

          if (this.store.workbenchPrefsError.length > 0) {
            Text(this.store.workbenchPrefsError)
              .fontSize(12)
              .fontColor($r('app.color.semantic_warning_text'))
              .width('100%')
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .backgroundColor($r('app.color.semantic_warning_soft'))
              .borderRadius(12)
          }

          if (!this.isSearching()) {
            // 常用区块
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Text('常用')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_title'))
                Text(this.store.workbenchPrefsSupported ? '跟账号同步，换设备也在' : '保存在本机')
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.store.getFavoriteWorkbenchApps(), (app: WorkbenchAppInfo) => {
                  Column({ space: 8 }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      WorkbenchAppIcon({
                        icon: app.icon,
                        color: app.color,
                        iconSize: 48
                      })
                      if ((this.attentionStore.dataVersion >= 0 ? this.store.getWorkbenchAppBadge(app.key) : 0) > 0) {
                        Text(this.store.getWorkbenchAppBadge(app.key) > 99
                          ? '99+'
                          : `${this.store.getWorkbenchAppBadge(app.key)}`)
                          .fontSize(9)
                          .fontWeight(FontWeight.Bold)
                          .fontColor($r('app.color.text_on_brand'))
                          .backgroundColor($r('app.color.semantic_danger'))
                          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                          .borderRadius(999)
                          .border({ width: 1.5, color: $r('app.color.bg_surface') })
                          .offset({ x: 6, y: -5 })
                      }
                    }
                    Text(app.name)
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .width('25%')
                  .padding({ top: 10, bottom: 10, left: 4, right: 4 })
                  .alignItems(HorizontalAlign.Center)
                  .onClick(() => {
                    this.store.openWorkbenchApp(app.key);
                  })
                }, (app: WorkbenchAppInfo) =>
                  `fav-${app.key}-${app.icon}-${app.color}-${app.name}-${this.store.workbenchBadgeVersion}`)

                // 添加常用入口
                Column({ space: 8 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    Column()
                      .width(48)
                      .height(48)
                      .borderRadius(13)
                      .backgroundColor($r('app.color.bg_muted'))
                      .border({ width: 1, style: BorderStyle.Dashed, color: $r('app.color.border_strong') })
                    Text('+')
                      .fontSize(22)
                      .fontColor($r('app.color.text_muted'))
                  }
                  Text('添加')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .width('25%')
                .padding({ top: 10, bottom: 10, left: 4, right: 4 })
                .alignItems(HorizontalAlign.Center)
                .onClick(() => {
                  this.openSheet('favorites');
                })
              }
              .width('100%')
              .padding({ top: 6, bottom: 6, left: 4, right: 4 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(16)
              .border({ width: 1, color: $r('app.color.border_subtle') })
            }
            .width('100%')

            // 最近使用区块
            if (this.store.getRecentWorkbenchApps().length > 0) {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text('最近使用')
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_title'))
                  Text('只在本机')
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
                .width('100%')

                Scroll() {
                  Row({ space: 8 }) {
                    ForEach(this.store.getRecentWorkbenchApps(), (app: WorkbenchAppInfo) => {
                      Row({ space: 8 }) {
                        WorkbenchAppIcon({
                          icon: app.icon,
                          color: app.color,
                          iconSize: 22
                        })
                        Text(app.name)
                          .fontSize(13)
                          .fontColor($r('app.color.text_primary'))
                      }
                      .height(36)
                      .padding({ left: 7, right: 12 })
                      .backgroundColor($r('app.color.bg_surface'))
                      .borderRadius(10)
                      .border({ width: 1, color: $r('app.color.border_subtle') })
                      .onClick(() => {
                        this.store.openWorkbenchApp(app.key);
                      })
                    }, (app: WorkbenchAppInfo) => `recent-${app.key}-${app.icon}-${app.color}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width('100%')
              }
              .width('100%')
            }
          }

          // 全部应用 / 搜索结果区块
          Column({ space: 10 }) {
            Text(this.isSearching() ? `搜索结果（${this.getShownApps().length}）` : '全部应用')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
              .width('100%')

            if (!this.isSearching()) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.store.getWorkbenchCategoryTabs(), (tab: WorkbenchCategoryTab) => {
                    Text(`${tab.name} ${tab.count}`)
                      .fontSize(12)
                      .fontWeight(this.getEffectiveCategory() === tab.key ? FontWeight.Medium : FontWeight.Regular)
                      .fontColor(this.getEffectiveCategory() === tab.key
                        ? $r('app.color.text_on_brand')
                        : $r('app.color.text_primary'))
                      .backgroundColor(this.getEffectiveCategory() === tab.key
                        ? $r('app.color.brand_primary')
                        : $r('app.color.bg_surface'))
                      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                      .borderRadius(999)
                      .border({
                        width: 1,
                        color: this.getEffectiveCategory() === tab.key
                          ? $r('app.color.brand_primary')
                          : $r('app.color.border_subtle')
                      })
                      .onClick(() => {
                        this.selectedCategory = tab.key;
                      })
                  }, (tab: WorkbenchCategoryTab) => `${tab.key}-${tab.count}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            if (this.getShownApps().length === 0 && !this.store.workbenchLoading) {
              Column({ space: 6 }) {
                Text(this.isSearching() ? '没有匹配的应用' : '暂无可用的应用')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                if (this.isSearching()) {
                  Text('换个关键词或拼音首字母试试')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
              }
              .width('100%')
              .padding({ top: 36, bottom: 36 })
              .alignItems(HorizontalAlign.Center)
            } else {
              Column({ space: 10 }) {
                ForEach(this.getShownApps(), (app: WorkbenchAppInfo) => {
                  Row({ space: 12 }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      WorkbenchAppIcon({
                        icon: app.icon,
                        color: app.color,
                        iconSize: 44
                      })
                      if ((this.attentionStore.dataVersion >= 0 ? this.store.getWorkbenchAppBadge(app.key) : 0) > 0) {
                        Text(this.store.getWorkbenchAppBadge(app.key) > 99
                          ? '99+'
                          : `${this.store.getWorkbenchAppBadge(app.key)}`)
                          .fontSize(9)
                          .fontWeight(FontWeight.Bold)
                          .fontColor($r('app.color.text_on_brand'))
                          .backgroundColor($r('app.color.semantic_danger'))
                          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                          .borderRadius(999)
                          .border({ width: 1.5, color: $r('app.color.bg_surface') })
                          .offset({ x: 6, y: -5 })
                      }
                    }

                    Column({ space: 3 }) {
                      Text(app.name)
                        .fontSize(15)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (app.description.length > 0) {
                        Text(app.description)
                          .fontSize(12)
                          .lineHeight(17)
                          .fontColor($r('app.color.text_muted'))
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                      Text(this.store.getWorkbenchCategoryName(app.category))
                        .fontSize(11)
                        .fontColor($r('app.color.text_faint'))
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    Text(this.store.isWorkbenchFavorite(app.key) ? '★' : '☆')
                      .fontSize(20)
                      .fontColor(this.store.isWorkbenchFavorite(app.key)
                        ? $r('app.color.semantic_warning')
                        : $r('app.color.text_faint'))
                      .width(34)
                      .height(34)
                      .textAlign(TextAlign.Center)
                      .onClick(() => {
                        this.store.toggleWorkbenchFavoriteApp(app.key).catch(() => {});
                      })
                  }
                  .width('100%')
                  .padding(14)
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(16)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .alignItems(VerticalAlign.Center)
                  .onClick(() => {
                    this.store.openWorkbenchApp(app.key);
                  })
                }, (app: WorkbenchAppInfo) =>
                  `${app.key}:${app.name}:${app.description}:${app.category}:${app.icon}:${app.color}:${this.store.workbenchBadgeVersion}`)
              }
              .width('100%')
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 28 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Column() {
      if (this.store.workbenchOpenTabs.length > 0) {
        this.buildAppBar();
      }

      Stack() {
        Column() {
          this.buildHomeContent();
        }
        .width('100%')
        .height('100%')
        .visibility(this.store.workbenchActiveApp.length === 0 ? Visibility.Visible : Visibility.None)

        ForEach(this.store.workbenchOpenTabs, (key: string) => {
          Column() {
            this.buildSubApp(key);
          }
          .width('100%')
          .height('100%')
          .visibility(this.store.workbenchActiveApp === key ? Visibility.Visible : Visibility.None)
        }, (key: string) => key)
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
    .bindSheet(this.sheetOpen!!, this.buildActiveSheet(), {
      detents: this.getSheetDetents(),
      showClose: false,
      dragBar: true,
      backgroundColor: $r('app.color.bg_surface'),
      onDisappear: () => {
        this.closeSheet();
      }
    })
  }
}
