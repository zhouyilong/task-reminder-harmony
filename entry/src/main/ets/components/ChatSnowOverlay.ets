import {
  createFlake, flakeCount, SNOW_FADE_MS, snowDuration, SnowFlake, SnowLevel, snowOpacity, stepFlake
} from '../common/chatEffects';

// 每次播放传一个新对象；serial 只用于区分两次相同大小的请求。
export interface ChatSnowRequest {
  serial: number;
  level: SnowLevel;
}

const SNOW_FRAME_MS = 33;

// 盖在消息列表上方、不拦截触摸，几秒后自动停。规则与粒子计算在 common/chatEffects。
@ComponentV2
export struct ChatSnowOverlay {
  @Param request: ChatSnowRequest | null = null;
  @Param effectsEnabled: boolean = true;
  @Local running: boolean = false;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private level: SnowLevel = 0;
  private flakes: SnowFlake[] = [];
  private started: number = 0;
  private last: number = 0;
  private duration: number = 0;
  private timer: number = -1;
  private color: number = 0;

  @Monitor('request')
  onRequest(): void {
    const request = this.request;
    if (request !== null && this.effectsEnabled) {
      this.play(request.level);
    }
  }

  @Monitor('effectsEnabled')
  onEnabledChange(): void {
    if (!this.effectsEnabled) {
      this.stop();
    }
  }

  aboutToDisappear(): void {
    this.stop();
  }

  private play(next: SnowLevel): void {
    if (next <= 0) {
      return;
    }
    const nowMs = Date.now();
    if (this.running) {
      // 已经淡入完成：只延后结束时间，不重新淡入。
      this.level = Math.max(this.level, next);
      this.started = Math.min(this.started, nowMs - SNOW_FADE_MS);
      this.duration = nowMs - this.started + snowDuration(this.level);
      return;
    }
    this.level = next;
    this.color = this.resolveColor();
    this.started = nowMs;
    this.last = nowMs;
    this.duration = snowDuration(next);
    this.running = true;
  }

  private resolveColor(): number {
    try {
      const resource = $r('app.color.chat_snow');
      return this.getUIContext().getHostContext()?.resourceManager.getColorSync(resource.id) ?? 0;
    } catch (error) {
      return 0;
    }
  }

  private startLoop(): void {
    if (this.timer >= 0) {
      return;
    }
    this.timer = setInterval(() => {
      this.drawFrame();
    }, SNOW_FRAME_MS);
  }

  private stop(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    this.flakes = [];
    this.level = 0;
    this.running = false;
  }

  private drawFrame(): void {
    const nowMs = Date.now();
    const elapsed = nowMs - this.started;
    if (elapsed >= this.duration) {
      this.stop();
      return;
    }
    const width = this.context.width;
    const height = this.context.height;
    const seconds = Math.min(0.1, (nowMs - this.last) / 1000);
    this.last = nowMs;
    const count = flakeCount(this.level, width, height);
    while (this.flakes.length < count) {
      this.flakes.push(createFlake(this.level, width, (Math.random() - 1) * height));
    }
    const opacity = snowOpacity(elapsed, this.duration);
    this.context.clearRect(0, 0, width, height);
    this.context.fillStyle = this.color;
    for (const flake of this.flakes) {
      stepFlake(flake, seconds, width, height);
      this.context.globalAlpha = flake.alpha * opacity;
      this.context.beginPath();
      this.context.arc(flake.x + Math.sin(flake.phase) * flake.sway, flake.y, flake.radius, 0, Math.PI * 2);
      this.context.fill();
    }
    this.context.globalAlpha = 1;
  }

  build() {
    if (this.running) {
      Canvas(this.context)
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
        .onReady(() => {
          this.startLoop();
        })
    }
  }
}
