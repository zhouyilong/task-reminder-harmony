import { fileUri } from '@kit.CoreFileKit';
import {
  resolveInventoryCategoryIconPath,
  resolveInventoryCategoryTone,
  resolveInventoryLocationIconPath
} from '../common/inventoryIcons';
import { InventoryPhoto } from '../models/inventoryModels';
import { InventoryStore } from '../stores/InventoryStore';

export const INVENTORY_UI_ICON_PATHS: Record<string, string> = {
  'home': 'M3 11l9-7 9 7M5 10v10h14V10',
  'grid': 'M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z',
  'list': 'M8 6h13M8 12h13M8 18h13M3 6h0.01M3 12h0.01M3 18h0.01',
  'bell': 'M6 16v-5a6 6 0 0 1 12 0v5l2 2H4zM10 21h4',
  'activity': 'M3 12h4l3 7 4-14 3 7h4',
  'trash': 'M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13',
  'users': 'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM2 21a7 7 0 0 1 14 0M16 3.5a4 4 0 0 1 0 7.5M22 21a7 7 0 0 0-4-6.3',
  'user': 'M12 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0',
  'search': 'M11 18a7 7 0 1 1 0-14 7 7 0 0 1 0 14zM20 20l-4-4',
  'plus': 'M12 5v14M5 12h14',
  'minus': 'M5 12h14',
  'close': 'M6 6l12 12M18 6 6 18',
  'chevronRight': 'M9 6l6 6-6 6',
  'chevronDown': 'M6 9l6 6 6-6',
  'pin': 'M12 21s-7-6.2-7-11.5a7 7 0 0 1 14 0C19 14.8 12 21 12 21zM12 12a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z',
  'edit': 'M4 20h4L19 9l-4-4L4 16z',
  'todo': 'M4 4h16v16H4zM8 12l3 3 5-6',
  'move': 'M4 12h16M14 6l6 6-6 6',
  'check': 'M5 12l5 5 9-10',
  'image': 'M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2zM21 15l-5-5L5 21M8.5 10a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3z',
  'camera': 'M4 7h4l2-2h4l2 2h4v12H4zM12 16a3 3 0 1 0 0-6 3 3 0 0 0 0 6z',
  'more': 'M5 12h0.01M12 12h0.01M19 12h0.01',
  'export': 'M12 3v12M7 10l5 5 5-5M4 21h16',
  'restore': 'M3 12a9 9 0 1 0 3-6.7L3 8M3 3v5h5',
  'copy': 'M9 9h11v11H9zM5 15H4V4h11v1',
  'tag': 'M3 12V3h9l9 9-9 9zM7.5 7.5h0.01'
};

export function normalizeSvgPath(raw: string): string {
  return raw.replace(/(^|[^0-9])\.(\d+)/g, '$10.$2');
}

export function getToneColorResource(tone: string): Resource {
  switch (tone) {
    case 'blue':
      return $r('app.color.wb_app_blue_bg');
    case 'violet':
      return $r('app.color.wb_app_violet_bg');
    case 'green':
      return $r('app.color.wb_app_green_bg');
    case 'amber':
      return $r('app.color.wb_app_amber_bg');
    case 'rose':
      return $r('app.color.wb_app_rose_bg');
    case 'cyan':
      return $r('app.color.wb_app_cyan_bg');
    case 'orange':
      return $r('app.color.wb_app_orange_bg');
    default:
      return $r('app.color.wb_app_slate_bg');
  }
}

@ComponentV2
export struct InventorySvgIcon {
  @Require @Param path: string;
  @Param iconSize: number = 18;
  @Param strokeColor: ResourceColor = $r('app.color.text_primary');
  @Param strokeWidth: number = 1.8;

  build() {
    Shape() {
      Path()
        .commands(normalizeSvgPath(this.path))
        .fill(Color.Transparent)
        .stroke(this.strokeColor)
        .strokeWidth(`${this.strokeWidth}px`)
        .strokeLineCap(LineCapStyle.Round)
        .strokeLineJoin(LineJoinStyle.Round)
    }
    .viewPort({ x: '0px', y: '0px', width: '24px', height: '24px' })
    .width(this.iconSize)
    .height(this.iconSize)
  }
}

@ComponentV2
export struct InventoryCategoryIconBadge {
  @Param icon: string = 'box';
  @Param boxSize: number = 36;
  @Param radius: number = 10;

  build() {
    Stack({ alignContent: Alignment.Center }) {
      InventorySvgIcon({
        path: resolveInventoryCategoryIconPath(this.icon),
        iconSize: Math.max(14, Math.round(this.boxSize * 0.52)),
        strokeColor: $r('app.color.wb_app_icon_fg'),
        strokeWidth: 1.9
      })
    }
    .width(this.boxSize)
    .height(this.boxSize)
    .borderRadius(this.radius)
    .backgroundColor(getToneColorResource(resolveInventoryCategoryTone(this.icon)))
  }
}

@ComponentV2
export struct InventoryLocationIcon {
  @Require @Param kind: string;
  @Param iconSize: number = 18;
  @Param tint: ResourceColor = $r('app.color.brand_primary');

  build() {
    InventorySvgIcon({
      path: resolveInventoryLocationIconPath(this.kind),
      iconSize: this.iconSize,
      strokeColor: this.tint,
      strokeWidth: 1.8
    })
  }
}

@ComponentV2
export struct InventoryPhotoThumb {
  @Require @Param spaceId: string;
  @Param sha256: string = '';
  @Param fallbackIcon: string = 'box';
  @Param thumbWidth: Length = '100%';
  @Param thumbHeight: Length = 100;
  @Param cornerRadius: number = 10;
  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local localUri: string = '';
  @Local loading: boolean = false;
  @Local failed: boolean = false;

  @Monitor('spaceId', 'sha256', 'invStore.photoCacheRevision')
  onSourceChange(): void {
    this.loadPhoto();
  }

  aboutToAppear(): void {
    this.loadPhoto();
  }

  private loadPhoto(): void {
    const hash = this.sha256.trim();
    if (hash.length === 0 || this.spaceId.length === 0) {
      this.localUri = '';
      this.loading = false;
      this.failed = false;
      return;
    }
    const cached = this.invStore.getCachedPhotoPath(hash);
    if (cached !== null) {
      this.localUri = fileUri.getUriFromPath(cached);
      this.loading = false;
      this.failed = false;
      return;
    }
    if (!this.invStore.online) {
      this.localUri = '';
      this.loading = false;
      this.failed = true;
      return;
    }
    this.loading = true;
    this.failed = false;
    const requestedHash = hash;
    const requestedSpace = this.spaceId;
    this.invStore.ensurePhotoPath(requestedSpace, requestedHash).then((path: string) => {
      if (this.sha256.trim() === requestedHash && this.spaceId === requestedSpace) {
        this.localUri = fileUri.getUriFromPath(path);
        this.loading = false;
        this.failed = false;
      }
    }).catch(() => {
      if (this.sha256.trim() === requestedHash && this.spaceId === requestedSpace) {
        this.loading = false;
        this.failed = true;
      }
    });
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.localUri.length > 0) {
        Image(this.localUri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .borderRadius(this.cornerRadius)
      } else {
        Column({ space: 4 }) {
          if (this.loading) {
            LoadingProgress()
              .width(22)
              .height(22)
              .color($r('app.color.brand_primary'))
          } else {
            InventoryCategoryIconBadge({
              icon: this.fallbackIcon,
              boxSize: 38,
              radius: 11
            })
          }
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor($r('app.color.bg_muted'))
        .borderRadius(this.cornerRadius)
      }
    }
    .width(this.thumbWidth)
    .height(this.thumbHeight)
    .borderRadius(this.cornerRadius)
    .clip(true)
  }
}

@ComponentV2
export struct InventoryPhotoPreviewModal {
  @Require @Param spaceId: string;
  @Require @Param photos: InventoryPhoto[];
  @Param initialIndex: number = 0;
  @Event onClose: () => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local activeIndex: number = 0;
  @Local currentUri: string = '';
  @Local loading: boolean = false;
  @Local errorText: string = '';

  aboutToAppear(): void {
    this.activeIndex = Math.max(0, Math.min(this.initialIndex, Math.max(0, this.photos.length - 1)));
    this.loadCurrent();
  }

  @Monitor('activeIndex', 'spaceId', 'photos')
  onIndexChanged(): void {
    this.loadCurrent();
  }

  private loadCurrent(): void {
    const photo = this.photos[this.activeIndex];
    if (photo === undefined) {
      this.currentUri = '';
      this.loading = false;
      this.errorText = '';
      return;
    }
    const targetHash = photo.sha256;
    const cachedFull = this.invStore.getCachedPhotoPath(targetHash);
    if (cachedFull !== null) {
      this.currentUri = fileUri.getUriFromPath(cachedFull);
      this.loading = false;
      this.errorText = '';
      return;
    }
    const cachedThumb = this.invStore.getCachedPhotoPath(photo.thumb);
    this.currentUri = cachedThumb !== null ? fileUri.getUriFromPath(cachedThumb) : '';
    if (!this.invStore.online) {
      this.loading = false;
      this.errorText = this.currentUri.length === 0 ? '离线状态，未缓存原图' : '';
      return;
    }
    this.loading = true;
    this.errorText = '';
    const idx = this.activeIndex;
    this.invStore.ensurePhotoPath(this.spaceId, targetHash).then((path: string) => {
      if (this.activeIndex === idx) {
        this.currentUri = fileUri.getUriFromPath(path);
        this.loading = false;
      }
    }).catch((err: Error) => {
      if (this.activeIndex === idx) {
        this.loading = false;
        this.errorText = err.message || '加载原图失败';
      }
    });
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.media_viewer_bg'))
        .onClick(() => {
          this.onClose();
        })

      if (this.currentUri.length > 0) {
        Image(this.currentUri)
          .width('100%')
          .height('78%')
          .objectFit(ImageFit.Contain)
      }

      if (this.loading) {
        LoadingProgress()
          .width(36)
          .height(36)
          .color($r('app.color.text_on_brand'))
      } else if (this.errorText.length > 0 && this.currentUri.length === 0) {
        Text(this.errorText)
          .fontSize(14)
          .fontColor($r('app.color.text_on_brand'))
          .padding(16)
      }

      // 顶部导航
      Row() {
        Text(`${this.activeIndex + 1} / ${this.photos.length}`)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
        Blank()
        Text('关闭')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor($r('app.color.media_viewer_bar_bg'))
          .borderRadius(999)
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 48, bottom: 12 })
      .position({ x: 0, y: 0 })

      // 底部切换按钮（多图时）
      if (this.photos.length > 1) {
        Row({ space: 16 }) {
          Button('上一张')
            .type(ButtonType.Capsule)
            .height(36)
            .fontSize(13)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.media_viewer_bar_bg'))
            .enabled(this.activeIndex > 0)
            .opacity(this.activeIndex > 0 ? 1 : 0.4)
            .onClick(() => {
              if (this.activeIndex > 0) {
                this.activeIndex--;
              }
            })

          Button('下一张')
            .type(ButtonType.Capsule)
            .height(36)
            .fontSize(13)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.media_viewer_bar_bg'))
            .enabled(this.activeIndex < this.photos.length - 1)
            .opacity(this.activeIndex < this.photos.length - 1 ? 1 : 0.4)
            .onClick(() => {
              if (this.activeIndex < this.photos.length - 1) {
                this.activeIndex++;
              }
            })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ bottom: 40 })
        .position({ x: 0, y: '86%' })
      }
    }
    .width('100%')
    .height('100%')
    .zIndex(999)
  }
}
