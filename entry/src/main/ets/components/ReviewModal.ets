import { formatFocusDuration } from '../common/focusStats';
import { weekMondayOf } from '../common/recurrence';
import {
  isReviewEmpty, ReviewData, ReviewDayBucket, ReviewFocusTop, ReviewPlanItem, ReviewRequest,
  reviewSubtitle, ReviewTagSummary, reviewTitle
} from '../common/review';
import { addDays, formatDate, formatRelativeBusinessTime, now } from '../common/time';
import { SyncTaskRow } from '../models/syncModels';
import { AppStore } from '../stores/AppStore';

interface ReviewPresetOption {
  label: string;
  request: ReviewRequest;
}

const WEEKDAY_SHORT: string[] = ['一', '二', '三', '四', '五', '六', '日'];

@ComponentV2
struct ReviewMetricTile {
  @Require @Param label: string;
  @Require @Param value: string;
  @Require @Param subtitle: string;
  @Require @Param valueColor: Resource;

  build() {
    Column({ space: 4 }) {
      Text(this.label)
        .fontSize(11)
        .fontColor($r('app.color.text_muted'))
      Text(this.value)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.valueColor)
        .maxLines(1)
      if (this.subtitle.length > 0) {
        Text(this.subtitle)
          .fontSize(10)
          .fontColor($r('app.color.text_faint'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .layoutWeight(1)
    .padding({ left: 10, right: 10, top: 10, bottom: 10 })
    .backgroundColor($r('app.color.bg_muted'))
    .borderRadius(12)
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
struct ReviewSectionHeader {
  @Require @Param title: string;
  @Require @Param badge: string;
  @Require @Param accentColor: Resource;

  build() {
    Row({ space: 6 }) {
      Text(this.title)
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_title'))
      if (this.badge.length > 0) {
        Text(this.badge)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.accentColor)
      }
    }
    .width('100%')
  }
}

@ComponentV2
struct ReviewContentView {
  @Require @Param request: ReviewRequest;
  @Require @Param data: ReviewData;
  @Event onOpenTask: (taskId: string) => void = () => {};

  @Computed
  get maxBucketCount(): number {
    let maxVal = 1;
    for (let i = 0; i < this.data.buckets.length; i++) {
      if (this.data.buckets[i].completions > maxVal) {
        maxVal = this.data.buckets[i].completions;
      }
    }
    return maxVal;
  }

  private formatRate(rate: number | null): string {
    if (rate === null) {
      return '--';
    }
    return `${Math.round(rate * 100)}%`;
  }

  private getBucketHeight(count: number, maxVal: number): number {
    if (count <= 0) {
      return 6;
    }
    return Math.max(12, Math.round((count / maxVal) * 68));
  }

  build() {
    Column({ space: 14 }) {
      if (isReviewEmpty(this.data)) {
        Column({ space: 8 }) {
          Text('这一阶段还没有任务、提醒或专注记录')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text('完成待办、处理提醒或从桌面端同步专注记录后，回顾会自动汇总在这里')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding({ top: 28, bottom: 28, left: 12, right: 12 })
        .alignItems(HorizontalAlign.Center)
      } else {
        // 4 格核心指标
        Row({ space: 8 }) {
          ReviewMetricTile({
            label: '已完成',
            value: `${this.data.completedTotal + this.data.recurringDone}`,
            subtitle: this.data.recurringDone > 0
              ? `待办 ${this.data.completedTotal} · 循环 ${this.data.recurringDone}`
              : `待办 ${this.data.completedTotal}`,
            valueColor: $r('app.color.semantic_success')
          })
          ReviewMetricTile({
            label: '提醒处理率',
            value: this.formatRate(this.data.handledRate),
            subtitle: this.data.reminderTotal > 0 ? `共 ${this.data.reminderTotal} 条提醒` : '暂无提醒',
            valueColor: $r('app.color.brand_primary')
          })
        }
        .width('100%')

        Row({ space: 8 }) {
          ReviewMetricTile({
            label: '逾期未完成',
            value: `${this.data.overdueTotal}`,
            subtitle: this.data.overdueTotal > 0 ? '点击下方可直接处理' : '全部按时推进',
            valueColor: this.data.overdueTotal > 0 ? $r('app.color.semantic_danger') : $r('app.color.text_muted')
          })
          ReviewMetricTile({
            label: '专注时长',
            value: this.data.focusSeconds >= 60 ? formatFocusDuration(this.data.focusSeconds) : '0 分钟',
            subtitle: this.data.pomodoros > 0 ? `完成 ${this.data.pomodoros} 个番茄` : '跨端同步汇总',
            valueColor: $r('app.color.semantic_violet')
          })
        }
        .width('100%')

        // 周回顾：按天完成柱状图
        if (this.request.scope === 'week' && this.data.buckets.length === 7) {
          Column({ space: 10 }) {
            ReviewSectionHeader({
              title: '按天完成分布',
              badge: '周一至周日',
              accentColor: $r('app.color.brand_text')
            })

            Row({ space: 6 }) {
              ForEach(this.data.buckets, (bucket: ReviewDayBucket, idx: number) => {
                Column({ space: 4 }) {
                  Text(`${bucket.completions}`)
                    .fontSize(10)
                    .fontColor(bucket.completions > 0 ? $r('app.color.brand_text') : $r('app.color.text_faint'))

                  Column()
                    .width('65%')
                    .height(this.getBucketHeight(bucket.completions, this.maxBucketCount))
                    .borderRadius(6)
                    .backgroundColor(bucket.completions > 0
                      ? $r('app.color.brand_primary')
                      : $r('app.color.chart_track'))

                  Text(WEEKDAY_SHORT[idx] ?? '')
                    .fontSize(11)
                    .fontColor($r('app.color.text_muted'))
                }
                .layoutWeight(1)
                .height(106)
                .justifyContent(FlexAlign.End)
                .alignItems(HorizontalAlign.Center)
              }, (bucket: ReviewDayBucket) => `${bucket.date}:${bucket.completions}:${this.maxBucketCount}`)
            }
            .width('100%')
            .padding({ top: 6, bottom: 4 })
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.bg_muted'))
          .borderRadius(14)
        }

        // 周回顾：提醒最多的标签
        if (this.request.scope === 'week' && this.data.topTags.length > 0) {
          Column({ space: 8 }) {
            ReviewSectionHeader({
              title: '提醒最多的标签',
              badge: `Top ${this.data.topTags.length}`,
              accentColor: $r('app.color.brand_text')
            })

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.data.topTags, (item: ReviewTagSummary) => {
                Text(`#${item.tag} · ${item.total}次 (${Math.round(item.handledRate * 100)}%)`)
                  .fontSize(11)
                  .fontColor($r('app.color.brand_text'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .padding({ left: 9, right: 9, top: 4, bottom: 4 })
                  .borderRadius(999)
                  .margin({ right: 6, bottom: 6 })
              }, (item: ReviewTagSummary) => `${item.tag}:${item.total}:${item.handled}`)
            }
            .width('100%')
          }
          .width('100%')
        }

        // 专注排行 Top 3
        if (this.data.topFocus.length > 0) {
          Column({ space: 8 }) {
            ReviewSectionHeader({
              title: '专注投入最多',
              badge: `Top ${this.data.topFocus.length}`,
              accentColor: $r('app.color.semantic_violet_text')
            })

            ForEach(this.data.topFocus, (item: ReviewFocusTop, idx: number) => {
              Row({ space: 8 }) {
                Text(`${idx + 1}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.semantic_violet_text'))
                  .width(18)
                Text(item.title.length > 0 ? item.title : '未命名任务')
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(formatFocusDuration(item.seconds))
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.semantic_violet_text'))
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .backgroundColor($r('app.color.bg_muted'))
              .borderRadius(10)
            }, (item: ReviewFocusTop, idx: number) => `${idx}:${item.title}:${item.seconds}`)
          }
          .width('100%')
        }

        // 完成了什么
        if (this.data.completedTotal > 0 || this.data.recurringDone > 0) {
          Column({ space: 6 }) {
            ReviewSectionHeader({
              title: '完成了什么',
              badge: this.data.recurringDone > 0
                ? `含 ${this.data.recurringDone} 次循环提醒`
                : `${this.data.completedTotal} 项待办`,
              accentColor: $r('app.color.semantic_success_text')
            })

            ForEach(this.data.completed, (task: SyncTaskRow) => {
              Row({ space: 8 }) {
                Text('✓')
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.semantic_success'))
                Text(task.description.length > 0 ? task.description : '未命名待办')
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .backgroundColor($r('app.color.bg_muted'))
              .borderRadius(10)
              .onClick(() => {
                this.onOpenTask(task.id);
              })
            }, (task: SyncTaskRow) => `${task.id}:${task.description}:${task.completedAt ?? ''}`)

            if (this.data.completedTotal > this.data.completed.length) {
              Text(`还有 ${this.data.completedTotal - this.data.completed.length} 项已完成待办`)
                .fontSize(11)
                .fontColor($r('app.color.text_faint'))
                .padding({ left: 4 })
            }
          }
          .width('100%')
        }

        // 逾期未完成
        if (this.data.overdueTotal > 0) {
          Column({ space: 6 }) {
            ReviewSectionHeader({
              title: '逾期未完成',
              badge: `${this.data.overdueTotal} 项`,
              accentColor: $r('app.color.semantic_danger_text')
            })

            ForEach(this.data.overdue, (task: SyncTaskRow) => {
              Row({ space: 8 }) {
                Circle()
                  .width(7)
                  .height(7)
                  .fill($r('app.color.semantic_danger'))
                Text(task.description.length > 0 ? task.description : '未命名待办')
                  .fontSize(13)
                  .fontColor($r('app.color.text_title'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(formatRelativeBusinessTime(task.dueAt ?? task.reminderTime))
                  .fontSize(11)
                  .fontColor($r('app.color.semantic_danger_text'))
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .backgroundColor($r('app.color.semantic_danger_soft'))
              .borderRadius(10)
              .onClick(() => {
                this.onOpenTask(task.id);
              })
            }, (task: SyncTaskRow) => `${task.id}:${task.description}:${task.dueAt ?? task.reminderTime ?? ''}`)

            if (this.data.overdueTotal > this.data.overdue.length) {
              Text(`还有 ${this.data.overdueTotal - this.data.overdue.length} 项逾期待办`)
                .fontSize(11)
                .fontColor($r('app.color.text_faint'))
                .padding({ left: 4 })
            }
          }
          .width('100%')
        }

        // 下一阶段要做什么
        if (this.data.planTotal > 0) {
          Column({ space: 6 }) {
            ReviewSectionHeader({
              title: this.data.planLabel,
              badge: `${this.data.planTotal} 项`,
              accentColor: $r('app.color.brand_text')
            })

            ForEach(this.data.plan, (item: ReviewPlanItem) => {
              Row({ space: 8 }) {
                Text(item.kind === 'recurring' ? '循' : '办')
                  .fontSize(10)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(item.kind === 'recurring'
                    ? $r('app.color.semantic_success_text')
                    : $r('app.color.brand_text'))
                  .backgroundColor(item.kind === 'recurring'
                    ? $r('app.color.semantic_success_soft')
                    : $r('app.color.brand_soft'))
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(999)
                Text(item.title.length > 0 ? item.title : '未命名安排')
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(formatRelativeBusinessTime(item.time))
                  .fontSize(11)
                  .fontColor($r('app.color.text_muted'))
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .backgroundColor($r('app.color.bg_muted'))
              .borderRadius(10)
              .onClick(() => {
                if (item.task !== undefined) {
                  this.onOpenTask(item.task.id);
                }
              })
            }, (item: ReviewPlanItem) => `${item.key}:${item.time}:${item.title}`)

            if (this.data.planTotal > this.data.plan.length) {
              Text(`还有 ${this.data.planTotal - this.data.plan.length} 项安排`)
                .fontSize(11)
                .fontColor($r('app.color.text_faint'))
                .padding({ left: 4 })
            }
          }
          .width('100%')
        }
      }
    }
    .width('100%')
  }
}

@ComponentV2
export struct ReviewModal {
  @Local store: AppStore = AppStore.obtain();
  @Event onClose: () => void = () => {};
  @Event onGoToday: () => void = () => {};
  @Event onGoQuadrant: () => void = () => {};
  @Event onOpenSettings: () => void = () => {};
  @Event onOpenTask: (taskId: string) => void = () => {};
  private readonly scroller: Scroller = new Scroller();

  private getPresetOptions(): ReviewPresetOption[] {
    const ref = now();
    return [
      { label: '今日', request: { scope: 'day', key: formatDate(ref) } },
      { label: '昨日', request: { scope: 'day', key: formatDate(addDays(ref, -1)) } },
      { label: '上周', request: { scope: 'week', key: weekMondayOf(addDays(ref, -7)) } }
    ];
  }

  private isPresetActive(opt: ReviewPresetOption): boolean {
    const req = this.store.activeReviewRequest;
    return req !== null && req.scope === opt.request.scope && req.key === opt.request.key;
  }

  build() {
    if (this.store.activeReviewRequest !== null && this.store.activeReviewData !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.overlay_scrim'))
          .onClick(() => {
            this.onClose();
          })

        Column() {
          // 顶部标题区
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(reviewTitle(this.store.activeReviewRequest as ReviewRequest, now()))
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text(reviewSubtitle(this.store.activeReviewRequest as ReviewRequest))
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Text('✕')
              .fontSize(16)
              .fontColor($r('app.color.text_muted'))
              .padding(8)
              .onClick(() => {
                this.onClose();
              })
          }
          .width('100%')
          .padding({ left: 18, right: 12, top: 16, bottom: 10 })

          // 快速切换胶囊（今日 / 昨日 / 上周）
          Row({ space: 6 }) {
            ForEach(this.getPresetOptions(), (opt: ReviewPresetOption) => {
              Text(opt.label)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.isPresetActive(opt) ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
                .backgroundColor(this.isPresetActive(opt) ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                .borderRadius(999)
                .onClick(() => {
                  this.store.openReview(opt.request);
                  this.scroller.scrollEdge(Edge.Top);
                })
            }, (opt: ReviewPresetOption) => `${opt.request.scope}:${opt.request.key}`)
          }
          .width('100%')
          .padding({ left: 18, right: 18, bottom: 10 })

          Divider().color($r('app.color.border_subtle'))

          Scroll(this.scroller) {
            Column() {
              ReviewContentView({
                request: this.store.activeReviewRequest as ReviewRequest,
                data: this.store.activeReviewData as ReviewData,
                onOpenTask: (taskId: string) => {
                  this.onOpenTask(taskId);
                }
              })
            }
            .width('100%')
            .padding({ left: 18, right: 18, top: 14, bottom: 16 })
          }
          .constraintSize({ maxHeight: '62%' })
          .scrollBar(BarState.Off)

          Divider().color($r('app.color.border_subtle'))

          // 底部动作区
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Button('去今天')
                .type(ButtonType.Capsule)
                .height(38)
                .layoutWeight(1)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_muted'))
                .onClick(() => {
                  this.onGoToday();
                })

              Button('去四象限')
                .type(ButtonType.Capsule)
                .height(38)
                .layoutWeight(1)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .onClick(() => {
                  this.onGoQuadrant();
                })

              Button('知道了')
                .type(ButtonType.Capsule)
                .height(38)
                .layoutWeight(1)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .onClick(() => {
                  this.onClose();
                })
            }
            .width('100%')

            Text('回顾提醒设置 ›')
              .fontSize(12)
              .fontColor($r('app.color.text_faint'))
              .padding({ top: 2, bottom: 2 })
              .onClick(() => {
                this.onOpenSettings();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 12, bottom: 14 })
        }
        .width('92%')
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(20)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .shadow({ radius: 24, color: $r('app.color.shadow_float'), offsetX: 0, offsetY: 8 })
        .margin({ top: this.store.topAvoidVp + 12, bottom: this.store.bottomAvoidVp + 12 })
      }
      .width('100%')
      .height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
  }
}
