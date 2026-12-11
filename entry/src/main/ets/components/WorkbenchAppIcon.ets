import { resolveWorkbenchColor, resolveWorkbenchIconPath } from '../common/workbenchIcons';

function getWorkbenchColorResource(color: string): Resource {
  switch (resolveWorkbenchColor(color)) {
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

function normalizeSvgPathForArkUI(raw: string): string {
  // 补齐无前导 0 的小数（如 .01 -> 0.01），保证不同版本 Skia Path 解析一致
  return raw.replace(/(^|[^0-9])\.(\d+)/g, '$10.$2');
}

@ComponentV2
export struct WorkbenchAppIcon {
  @Require @Param icon: string;
  @Require @Param color: string;
  @Param iconSize: number = 44;

  private getCornerRadius(): number {
    return Math.max(6, Math.round(this.iconSize * 0.28));
  }

  private getGlyphSize(): number {
    return Math.max(12, Math.round(this.iconSize * 0.56));
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Shape() {
        Path()
          .commands(normalizeSvgPathForArkUI(resolveWorkbenchIconPath(this.icon)))
          .fill(Color.Transparent)
          .stroke($r('app.color.wb_app_icon_fg'))
          .strokeWidth('1.9px')
          .strokeLineCap(LineCapStyle.Round)
          .strokeLineJoin(LineJoinStyle.Round)
      }
      .viewPort({ x: '0px', y: '0px', width: '24px', height: '24px' })
      .width(this.getGlyphSize())
      .height(this.getGlyphSize())
    }
    .width(this.iconSize)
    .height(this.iconSize)
    .borderRadius(this.getCornerRadius())
    .backgroundColor(getWorkbenchColorResource(this.color))
  }
}
