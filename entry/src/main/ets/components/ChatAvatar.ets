import { fileUri } from '@kit.CoreFileKit';
import { AppStore } from '../stores/AppStore';

export type ChatAvatarTone = 'brand' | 'brandSolid' | 'success' | 'muted';

@ComponentV2
export struct ChatAvatar {
  @Param avatarHash: string | null = null;
  @Param label: string = '';
  @Param avatarSize: number = 40;
  @Param tone: ChatAvatarTone = 'brand';
  @Param editableBadge: boolean = false;
  @Param isTransfer: boolean = false;

  @Local store: AppStore = AppStore.obtain();
  @Local failedHash: string = '';

  aboutToAppear(): void {
    this.ensureAvatarLoaded();
  }

  @Monitor('avatarHash', 'store.canChatAvatars')
  onAvatarChanged(): void {
    if (this.failedHash !== (this.avatarHash ?? '')) {
      this.failedHash = '';
    }
    this.ensureAvatarLoaded();
  }

  @Computed
  get localPath(): string | null {
    const hash = this.avatarHash;
    if (hash === null || hash.length === 0 || hash === this.failedHash) {
      return null;
    }
    return this.store.getCachedAvatarPath(hash);
  }

  private ensureAvatarLoaded(): void {
    const hash = this.avatarHash;
    if (hash === null || hash.length === 0 || !this.store.canChatAvatars) {
      return;
    }
    if (this.store.getCachedAvatarPath(hash) !== null) {
      return;
    }
    this.store.ensureAvatarPath(hash).catch(() => {});
  }

  private getInitialChar(): string {
    const trimmed = this.label.trim();
    if (trimmed.length === 0) {
      return '轻';
    }
    return trimmed.slice(0, 1);
  }

  private getBgColor(): Resource {
    if (this.tone === 'brandSolid') {
      return $r('app.color.brand_primary');
    }
    if (this.tone === 'success') {
      return $r('app.color.semantic_success_soft');
    }
    if (this.tone === 'muted') {
      return $r('app.color.bg_muted');
    }
    return $r('app.color.brand_soft');
  }

  private getFgColor(): Resource {
    if (this.tone === 'brandSolid') {
      return $r('app.color.text_on_brand');
    }
    if (this.tone === 'success') {
      return $r('app.color.semantic_success_text');
    }
    if (this.tone === 'muted') {
      return $r('app.color.text_muted');
    }
    return $r('app.color.brand_text');
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.isTransfer) {
          Circle()
            .width(this.avatarSize)
            .height(this.avatarSize)
            .fill($r('app.color.brand_primary'))
          Image($r('app.media.ic_chat_transfer'))
            .width(Math.round(this.avatarSize * 0.54))
            .height(Math.round(this.avatarSize * 0.54))
            .fillColor($r('app.color.text_on_brand'))
            .objectFit(ImageFit.Contain)
        } else if (this.localPath !== null) {
          Image(fileUri.getUriFromPath(this.localPath))
            .width(this.avatarSize)
            .height(this.avatarSize)
            .borderRadius(this.avatarSize / 2)
            .objectFit(ImageFit.Cover)
            .onError(() => {
              this.failedHash = this.avatarHash ?? '';
            })
        } else {
          Circle()
            .width(this.avatarSize)
            .height(this.avatarSize)
            .fill(this.getBgColor())
          Text(this.getInitialChar())
            .fontSize(Math.max(12, Math.round(this.avatarSize * 0.4)))
            .fontWeight(FontWeight.Bold)
            .fontColor(this.getFgColor())
        }
      }
      .width(this.avatarSize)
      .height(this.avatarSize)
      .borderRadius(this.avatarSize / 2)
      .clip(true)

      if (this.editableBadge) {
        Text('换')
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .width(18)
          .height(18)
          .textAlign(TextAlign.Center)
          .borderRadius(9)
          .border({ width: 1.5, color: $r('app.color.bg_surface') })
      }
    }
    .width(this.avatarSize)
    .height(this.avatarSize)
  }
}
