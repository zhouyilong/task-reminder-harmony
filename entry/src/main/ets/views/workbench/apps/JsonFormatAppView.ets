import { pasteboard } from '@kit.BasicServicesKit';
import {
  formatJson,
  jsonByteLength,
  JsonError,
  JsonIndent,
  minifyJson,
  validateJson
} from '../../../common/workbenchApps/jsonFormat';
import { AppStore } from '../../../stores/AppStore';

const APP_KEY = 'json-format';
const MAX_SAVED_CHARS = 200000;

interface IndentOption {
  value: JsonIndent;
  label: string;
}

const INDENT_OPTIONS: IndentOption[] = [
  { value: '2', label: '2 空格' },
  { value: '4', label: '4 空格' },
  { value: 'tab', label: 'Tab' }
];

@ComponentV2
export struct JsonFormatAppView {
  @Local store: AppStore = AppStore.obtain();
  @Local inputText: string = '';
  @Local indent: JsonIndent = '2';
  @Local outputText: string = '';
  @Local errorInfo: JsonError | null = null;
  @Local statusText: string = '';
  @Local statusOk: boolean = false;
  private saveTimer: number = -1;
  private inputController: TextAreaController = new TextAreaController();

  aboutToAppear(): void {
    this.inputText = this.store.getWorkbenchAppState(APP_KEY, 'input', '');
    const savedIndent = this.store.getWorkbenchAppState(APP_KEY, 'indent', '2');
    this.indent = savedIndent === '4' || savedIndent === 'tab' ? savedIndent : '2';
  }

  aboutToDisappear(): void {
    if (this.saveTimer >= 0) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
    }
  }

  private scheduleSaveInput(value: string): void {
    if (this.saveTimer >= 0) {
      clearTimeout(this.saveTimer);
    }
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.store.setWorkbenchAppState(APP_KEY, 'input', value.length <= MAX_SAVED_CHARS ? value : '');
    }, 400);
  }

  private describeError(err: JsonError): string {
    return `第 ${err.line} 行第 ${err.column} 列：${err.message}`;
  }

  private runAction(action: string): void {
    if (action === 'validate') {
      const err = validateJson(this.inputText);
      this.errorInfo = err;
      if (err !== null) {
        this.statusText = this.describeError(err);
        this.statusOk = false;
      } else {
        this.statusText = `合法 JSON · ${jsonByteLength(this.inputText)} 字节`;
        this.statusOk = true;
      }
      return;
    }
    const result = action === 'format' ? formatJson(this.inputText, this.indent) : minifyJson(this.inputText);
    if (result.ok && result.output !== undefined) {
      this.outputText = result.output;
      this.errorInfo = null;
      this.statusText = `合法 JSON · ${result.lines ?? 1} 行 · ${jsonByteLength(result.output)} 字节`;
      this.statusOk = true;
    } else if (result.error !== undefined) {
      this.errorInfo = result.error;
      this.statusText = this.describeError(result.error);
      this.statusOk = false;
    }
  }

  private jumpToError(): void {
    if (this.errorInfo === null) {
      return;
    }
    const offset = Math.max(0, Math.min(this.errorInfo.offset, this.inputText.length));
    this.inputController.caretPosition(offset);
  }

  private copyOutput(): void {
    if (this.outputText.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.outputText);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制结果');
      }).catch(() => {
        this.store.showToast('复制失败');
      });
    } catch {
      this.store.showToast('复制失败');
    }
  }

  private clearAll(): void {
    this.inputText = '';
    this.outputText = '';
    this.errorInfo = null;
    this.statusText = '';
    this.statusOk = false;
    this.scheduleSaveInput('');
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        // 操作工具栏
        Column({ space: 10 }) {
          Flex({ wrap: FlexWrap.Wrap }) {
            Button('格式化')
              .type(ButtonType.Capsule)
              .height(34)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .margin({ right: 8, bottom: 8 })
              .onClick(() => {
                this.runAction('format');
              })

            Button('压缩')
              .type(ButtonType.Capsule)
              .height(34)
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .margin({ right: 8, bottom: 8 })
              .onClick(() => {
                this.runAction('minify');
              })

            Button('校验')
              .type(ButtonType.Capsule)
              .height(34)
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .margin({ right: 8, bottom: 8 })
              .onClick(() => {
                this.runAction('validate');
              })

            Button('复制结果')
              .type(ButtonType.Capsule)
              .height(34)
              .fontSize(13)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .enabled(this.outputText.length > 0)
              .opacity(this.outputText.length > 0 ? 1 : 0.45)
              .margin({ right: 8, bottom: 8 })
              .onClick(() => {
                this.copyOutput();
              })

            Button('清空')
              .type(ButtonType.Capsule)
              .height(34)
              .fontSize(13)
              .fontColor($r('app.color.semantic_danger_text'))
              .backgroundColor($r('app.color.semantic_danger_soft'))
              .enabled(this.inputText.length > 0 || this.outputText.length > 0)
              .opacity(this.inputText.length > 0 || this.outputText.length > 0 ? 1 : 0.45)
              .margin({ bottom: 8 })
              .onClick(() => {
                this.clearAll();
              })
          }
          .width('100%')

          Row({ space: 8 }) {
            Text('缩进')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))

            ForEach(INDENT_OPTIONS, (opt: IndentOption) => {
              Text(opt.label)
                .fontSize(12)
                .fontWeight(this.indent === opt.value ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(this.indent === opt.value ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .backgroundColor(this.indent === opt.value ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(999)
                .onClick(() => {
                  this.indent = opt.value;
                  this.store.setWorkbenchAppState(APP_KEY, 'indent', opt.value);
                })
            }, (opt: IndentOption) => opt.value)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 状态与错误定位条
        if (this.statusText.length > 0) {
          Row({ space: 8 }) {
            Text(this.statusText)
              .fontSize(12)
              .fontColor(this.errorInfo !== null
                ? $r('app.color.semantic_danger_text')
                : (this.statusOk ? $r('app.color.semantic_success_text') : $r('app.color.text_muted')))
              .layoutWeight(1)

            if (this.errorInfo !== null) {
              Text('定位错误')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_danger_text'))
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(999)
                .onClick(() => {
                  this.jumpToError();
                })
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor(this.errorInfo !== null
            ? $r('app.color.semantic_danger_soft')
            : $r('app.color.semantic_success_soft'))
          .borderRadius(12)
        }

        // 输入区
        Column({ space: 8 }) {
          Text('输入 JSON')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_muted'))
            .width('100%')

          TextArea({
            text: this.inputText,
            placeholder: '粘贴或输入 JSON 内容（保留键顺序与大整数原始写法）',
            controller: this.inputController
          })
            .width('100%')
            .height(190)
            .fontSize(13)
            .fontFamily('monospace')
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding(12)
            .onChange((val: string) => {
              this.inputText = val;
              this.scheduleSaveInput(val);
            })
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 输出区
        if (this.outputText.length > 0) {
          Column({ space: 8 }) {
            Row() {
              Text('格式化结果（长按或点上方按钮复制）')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_muted'))
              Blank()
              Text('应用到输入')
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .onClick(() => {
                  this.inputText = this.outputText;
                  this.scheduleSaveInput(this.outputText);
                })
            }
            .width('100%')

            Scroll() {
              Text(this.outputText)
                .fontSize(13)
                .fontFamily('monospace')
                .fontColor($r('app.color.text_primary'))
                .copyOption(CopyOptions.LocalDevice)
                .width('100%')
            }
            .width('100%')
            .constraintSize({ minHeight: 120, maxHeight: 320 })
            .padding(12)
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .align(Alignment.TopStart)
          }
          .width('100%')
          .padding(14)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Off)
  }
}
