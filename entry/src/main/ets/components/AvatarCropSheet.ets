import { common } from '@kit.AbilityKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import {
  AVATAR_MAX_ZOOM, AvatarCropState, AvatarImageSize, avatarCoverScale, clampAvatarCrop, zoomAvatarCrop
} from '../common/avatarCrop';
import { AppStore } from '../stores/AppStore';

const CROP_FRAME_VP = 280;

export async function pickAvatarFromGallery(): Promise<string | null> {
  const options = new photoAccessHelper.PhotoSelectOptions();
  options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
  options.maxSelectNumber = 1;
  const picker = new photoAccessHelper.PhotoViewPicker();
  const result = await picker.select(options);
  if (result.photoUris.length > 0 && result.photoUris[0].length > 0) {
    return result.photoUris[0];
  }
  return null;
}

export async function captureAvatarWithCamera(hostContext: common.Context | undefined): Promise<string | null> {
  if (hostContext === undefined) {
    return null;
  }
  const abilityContext = hostContext as common.UIAbilityContext;
  const profile: cameraPicker.PickerProfile = {
    cameraPosition: camera.CameraPosition.CAMERA_POSITION_FRONT
  };
  const result = await cameraPicker.pick(abilityContext, [cameraPicker.PickerMediaType.PHOTO], profile);
  if (result.resultCode === 0 && result.resultUri.length > 0) {
    return result.resultUri;
  }
  return null;
}

@ComponentV2
export struct AvatarCropSheet {
  @Require @Param title: string;
  @Require @Param imageUri: string;
  @Require @Param onConfirm: (uri: string, frame: number, crop: AvatarCropState) => Promise<void>;
  @Event onCancel: () => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local imageSize: AvatarImageSize | null = null;
  @Local crop: AvatarCropState = { zoom: 1, x: 0, y: 0 };
  @Local loadingSize: boolean = true;
  @Local loadError: string = '';
  @Local submitting: boolean = false;

  private panStartX: number = 0;
  private panStartY: number = 0;
  private pinchStartZoom: number = 1;

  aboutToAppear(): void {
    this.loadImageDimensions();
  }

  @Monitor('imageUri')
  onUriChanged(): void {
    this.loadImageDimensions();
  }

  private loadImageDimensions(): void {
    this.loadingSize = true;
    this.loadError = '';
    this.imageSize = null;
    this.crop = { zoom: 1, x: 0, y: 0 };
    const uri = this.imageUri;
    this.store.getAvatarImageSize(uri)
      .then((size: AvatarImageSize) => {
        if (this.imageUri !== uri) {
          return;
        }
        if (size.width <= 0 || size.height <= 0) {
          this.loadError = '图片尺寸无效';
        } else {
          this.imageSize = size;
          this.crop = clampAvatarCrop(size, CROP_FRAME_VP, { zoom: 1, x: 0, y: 0 });
        }
      })
      .catch((error: Error) => {
        if (this.imageUri === uri) {
          this.loadError = error.message || '无法读取所选图片';
        }
      })
      .finally(() => {
        if (this.imageUri === uri) {
          this.loadingSize = false;
        }
      });
  }

  private getDisplayWidth(): number {
    if (this.imageSize === null) {
      return CROP_FRAME_VP;
    }
    return this.imageSize.width * avatarCoverScale(this.imageSize, CROP_FRAME_VP) * this.crop.zoom;
  }

  private getDisplayHeight(): number {
    if (this.imageSize === null) {
      return CROP_FRAME_VP;
    }
    return this.imageSize.height * avatarCoverScale(this.imageSize, CROP_FRAME_VP) * this.crop.zoom;
  }

  private resetCrop(): void {
    if (this.imageSize === null) {
      return;
    }
    this.crop = clampAvatarCrop(this.imageSize, CROP_FRAME_VP, { zoom: 1, x: 0, y: 0 });
  }

  private async submit(): Promise<void> {
    if (this.submitting || this.imageSize === null) {
      return;
    }
    this.submitting = true;
    try {
      const clamped = clampAvatarCrop(this.imageSize, CROP_FRAME_VP, this.crop);
      await this.onConfirm(this.imageUri, CROP_FRAME_VP, clamped);
    } catch (error) {
      this.store.showToast((error as Error).message || '上传头像失败');
    } finally {
      this.submitting = false;
    }
  }

  build() {
    Column() {
      // 顶部标题栏
      Row({ space: 12 }) {
        Text('取消')
          .fontSize(15)
          .fontColor($r('app.color.text_on_brand'))
          .opacity(this.submitting ? 0.45 : 0.9)
          .onClick(() => {
            if (!this.submitting) {
              this.onCancel();
            }
          })

        Text(this.title)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_on_brand'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)

        Button(this.submitting ? '上传中…' : '完成')
          .type(ButtonType.Capsule)
          .height(34)
          .padding({ left: 16, right: 16 })
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .enabled(!this.submitting && this.imageSize !== null)
          .opacity(!this.submitting && this.imageSize !== null ? 1 : 0.45)
          .onClick(() => {
            this.submit().catch(() => {});
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 10, bottom: 12 })
      .backgroundColor($r('app.color.media_viewer_bar_bg'))

      // 中间裁剪取景区
      Column({ space: 16 }) {
        if (this.loadingSize) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(34)
              .height(34)
              .color($r('app.color.text_on_brand'))
            Text('正在读取图片…')
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .opacity(0.8)
          }
          .height(CROP_FRAME_VP)
          .justifyContent(FlexAlign.Center)
        } else if (this.loadError.length > 0 || this.imageSize === null) {
          Column({ space: 12 }) {
            Text(this.loadError.length > 0 ? this.loadError : '图片无法裁剪')
              .fontSize(14)
              .fontColor($r('app.color.text_on_brand'))
            Button('返回')
              .type(ButtonType.Capsule)
              .height(34)
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.chat_card_on_brand_bg'))
              .onClick(() => {
                this.onCancel();
              })
          }
          .height(CROP_FRAME_VP)
          .justifyContent(FlexAlign.Center)
        } else {
          Stack({ alignContent: Alignment.Center }) {
            Image(this.imageUri)
              .width(this.getDisplayWidth())
              .height(this.getDisplayHeight())
              .objectFit(ImageFit.Fill)
              .orientation(ImageRotateOrientation.AUTO)
              .translate({ x: this.crop.x, y: this.crop.y })

            // 圆形裁剪参考框
            Circle()
              .width(CROP_FRAME_VP)
              .height(CROP_FRAME_VP)
              .fill(Color.Transparent)
              .stroke($r('app.color.text_on_brand'))
              .strokeWidth(1.5)
              .hitTestBehavior(HitTestMode.None)
          }
          .width(CROP_FRAME_VP)
          .height(CROP_FRAME_VP)
          .clip(true)
          .backgroundColor($r('app.color.bg_muted'))
          .border({ width: 1, color: $r('app.color.chat_card_on_brand_bg') })
          .borderRadius(12)
          .gesture(
            GestureGroup(GestureMode.Parallel,
              PanGesture({ fingers: 1, distance: 1 })
                .onActionStart(() => {
                  this.panStartX = this.crop.x;
                  this.panStartY = this.crop.y;
                })
                .onActionUpdate((event: GestureEvent) => {
                  if (this.imageSize !== null) {
                    this.crop = clampAvatarCrop(this.imageSize, CROP_FRAME_VP, {
                      zoom: this.crop.zoom,
                      x: this.panStartX + event.offsetX,
                      y: this.panStartY + event.offsetY
                    });
                  }
                }),
              PinchGesture()
                .onActionStart(() => {
                  this.pinchStartZoom = this.crop.zoom;
                })
                .onActionUpdate((event: GestureEvent) => {
                  if (this.imageSize !== null) {
                    this.crop = zoomAvatarCrop(
                      this.imageSize,
                      CROP_FRAME_VP,
                      this.crop,
                      this.pinchStartZoom * event.scale
                    );
                  }
                })
            )
          )

          Text('拖动调整位置 · 双指或滑块缩放 · 输出 256×256 正方形头像')
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .opacity(0.75)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .padding({ left: 20, right: 20 })

      // 底部缩放滑块与重置
      if (this.imageSize !== null) {
        Column({ space: 8 }) {
          Row({ space: 12 }) {
            Text('缩放')
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .opacity(0.85)
            Slider({
              value: this.crop.zoom,
              min: 1,
              max: AVATAR_MAX_ZOOM,
              step: 0.05
            })
              .layoutWeight(1)
              .selectedColor($r('app.color.brand_primary'))
              .trackColor($r('app.color.chat_progress_track_on_brand'))
              .blockColor($r('app.color.text_on_brand'))
              .onChange((val: number) => {
                if (this.imageSize !== null) {
                  this.crop = zoomAvatarCrop(this.imageSize, CROP_FRAME_VP, this.crop, val);
                }
              })
            Text(`${this.crop.zoom.toFixed(1)}×`)
              .fontSize(12)
              .fontColor($r('app.color.text_on_brand'))
              .opacity(0.85)
              .width(34)
              .textAlign(TextAlign.End)
            Text('重置')
              .fontSize(13)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 6, right: 4, top: 4, bottom: 4 })
              .onClick(() => {
                this.resetCrop();
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 12, bottom: Math.max(this.store.bottomAvoidVp, 12) + 12 })
        .backgroundColor($r('app.color.media_viewer_bar_bg'))
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.media_viewer_bg'))
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .zIndex(1000)
  }
}
