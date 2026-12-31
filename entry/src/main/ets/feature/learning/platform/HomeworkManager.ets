import { LearningTask, LearningTaskRules } from '../../../common/model/learning/LearningTask';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { HeaderBackButton } from '../../../common/components/HeaderBackButton';
import { HitaButton, HitaButtonVariant } from '../../../common/components/HitaButton';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { CompatiblePickerMaterial } from '../../../common/theme/CompatiblePickerMaterial';
import { EasTimeTools } from '../../../common/util/EasTimeTools';
import { CourseModeSegment } from '../../timetable/views/CourseModeSegment';
import { HOMEWORK_SOURCES, HomeworkBoard, platformName } from './HomeworkBoard';

enum HomeworkView {
  ACTIVE,
  PENDING,
  HIDDEN
}

@Component
export struct HomeworkManager {
  @Prop @Watch('project') boards: HomeworkBoard[] = [];
  @Prop @Watch('project') now: number = Date.now();
  onCommit: (tasks: LearningTask[], hidden: boolean) => Promise<boolean> = () => Promise.resolve(false);
  onClose: () => void = () => {};
  @StorageProp('hita_nav_bar_vp') navBarInset: number = 16;
  @State private view: HomeworkView = HomeworkView.ACTIVE;
  @State private platform: string = '';
  @State private keyword: string = '';
  @State private rows: LearningTask[] = [];
  @State private selected: string[] = [];
  @State private busy: boolean = false;
  private tasks: LearningTask[] = [];
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.project();
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  // 只允许操作选中时的那次作业。后台刷新后，改期、转课、改名或换账号都会取消相应勾选。
  private taskKey(task: LearningTask): string {
    return JSON.stringify([task.id, task.platformCourseId, task.platformKind, task.dueAt.toString(), task.title]);
  }

  private project(): void {
    if (!this.active) return;
    if (this.platform && !this.boards.some(board => board.platform === this.platform)) {
      this.platform = '';
      this.selected = [];
    }
    this.tasks = HomeworkBoard.tasks(this.boards, this.now, this.view === HomeworkView.HIDDEN)
      .sort(LearningTaskRules.compareDeadlines);
    this.filter();
    const keys = new Set<string>(this.rows.map(row => this.taskKey(row)));
    this.selected = this.selected.filter(key => keys.has(key));
  }

  private filter(): void {
    const words = this.keyword.normalize('NFKC').trim().toLowerCase().split(/\s+/);
    this.rows = this.tasks.filter(task => {
      if (this.platform && task.platform !== this.platform) return false;
      if (this.view === HomeworkView.PENDING && !task.platformCheckPending) return false;
      const text = [task.title, task.courseName, task.platformCourseLink?.subjectName ?? '',
        task.platformCourseLink?.subjectCode ?? '', task.platformKind, platformName(task.platform)]
        .join(' ').normalize('NFKC').toLowerCase();
      return words.every(word => text.includes(word));
    });
  }

  private switchView(next: HomeworkView): void {
    if (this.busy || next === this.view) return;
    this.view = next;
    this.selected = [];
    this.project();
  }

  private search(keyword: string): void {
    if (this.busy || this.keyword === keyword) return;
    this.keyword = keyword;
    this.selected = [];
    this.filter();
  }

  private choosePlatform(): void {
    const sources = [''].concat(HOMEWORK_SOURCES.filter(key => this.boards.some(board => board.platform === key)));
    this.getUIContext().showTextPickerDialog(CompatiblePickerMaterial.textOptions({
      range: sources.map(key => platformName(key) || '全部平台'), canLoop: false,
      selected: Math.max(0, sources.indexOf(this.platform)),
      onAccept: (result: TextPickerResult) => {
        const platform = sources[Number(result.index)];
        if (!this.active || this.busy || platform === undefined || platform === this.platform) return;
        this.platform = platform;
        this.selected = [];
        this.project();
      }
    }, true));
  }

  private select(task: LearningTask, checked: boolean): void {
    const key = this.taskKey(task);
    if (this.busy || this.selected.includes(key) === checked) return;
    this.selected = checked ? this.selected.concat([key]) : this.selected.filter(value => value !== key);
  }

  private selectAll(): void {
    if (this.busy) return;
    this.selected = this.selected.length === this.rows.length ? [] : this.rows.map(task => this.taskKey(task));
  }

  private async submit(): Promise<void> {
    if (!this.active || this.busy || !this.selected.length) return;
    const hidden = this.view !== HomeworkView.HIDDEN;
    const keys = new Set<string>(this.selected);
    const tasks = this.rows.filter(task => keys.has(this.taskKey(task)));
    if (!tasks.length) return;
    this.busy = true;
    try {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: (hidden ? '收起 ' : '恢复 ') + tasks.length + ' 项待办？',
        message: hidden ? '仅在本机收起并暂停提醒，平台提交状态不变。' : '恢复到待办列表，并重新安排尚未到时的提醒。',
        buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') },
          { text: hidden ? '收起' : '恢复', color: HitaColors.primary }]
      });
      if (choice.index !== 1 || !this.active) return;
      if (this.selected.length !== keys.size || !this.selected.every(key => keys.has(key))) {
        this.getUIContext().getPromptAction().showToast({ message: '作业已更新，请重新选择' });
        return;
      }
      const saved = await this.onCommit(tasks, hidden);
      if (this.active && saved) this.selected = [];
    } catch (_) {
      // 系统返回或点击遮罩关闭确认框时保留选择。
    } finally {
      if (this.active) this.busy = false;
    }
  }

  private subtitle(task: LearningTask): string {
    return [platformName(task.platform), task.platformKind, task.courseName,
      task.platformCheckPending ? '提交状态待核对' : ''].filter(value => !!value).join(' · ');
  }

  private deadline(task: LearningTask): string {
    if (!task.dueAt) return '未设截止时间';
    return EasTimeTools.printDate(task.dueAt) + ' ' + EasTimeTools.printTime(task.dueAt) +
      (task.dueAt < this.now ? ' 已截止' : ' 截止');
  }

  private emptyText(): string {
    if (this.keyword.trim()) return '没有匹配的待办';
    if (this.view === HomeworkView.PENDING) return '暂无待核对的作业';
    if (this.view === HomeworkView.HIDDEN) return '暂无已收起的待办';
    return '暂无平台待办';
  }

  @Builder
  private taskRow(task: LearningTask) {
    Row({ space: HitaDesign.gap }) {
      Checkbox().select(this.selected.includes(this.taskKey(task))).selectedColor(HitaColors.primary)
        .accessibilityText(task.title).onChange((checked: boolean) => this.select(task, checked))
      Column({ space: HitaDesign.space2xs }) {
        Text(task.title).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.subtitle(task)).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.deadline(task)).fontSize(HitaDesign.caption)
          .fontColor(task.dueAt && task.dueAt < this.now ? HitaColors.error : HitaColors.onSurfaceVariant)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        .onClick(() => this.select(task, !this.selected.includes(this.taskKey(task))))
    }.width('100%').padding(HitaDesign.inset).borderRadius(HitaDesign.cardRadius)
      .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => this.onClose() }).enabled(!this.busy)
          Text('平台待办').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          HeaderActionButton({ label: this.selected.length && this.selected.length === this.rows.length ? '取消全选' : '全选',
            disabled: !this.rows.length || this.busy, materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => this.selectAll() })
        }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Column({ space: HitaDesign.gap }) {
        CourseModeSegment({ labels: ['待办', '待核对', '已收起'], selectedIndex: this.view,
          onSelect: (index: number) => this.switchView(index) })
        Row({ space: HitaDesign.spaceXs }) {
          Search({ value: this.keyword, placeholder: '搜索作业或课程' })
            .layoutWeight(1).onChange((text: string) => this.search(text))
          if (this.boards.length > 1) {
            HitaButton({ label: platformName(this.platform) || '全部平台', fitContent: true,
              variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.controlHeight,
              onTap: () => this.choosePlatform() })
          }
        }.width('100%')
        if (!this.rows.length) {
          Text(this.emptyText()).fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
            .layoutWeight(1)
        } else {
          List({ space: HitaDesign.gap }) {
            ForEach(this.rows, (task: LearningTask) => {
              ListItem() { this.taskRow(task) }
            }, (task: LearningTask) => this.taskKey(task) + task.platformCheckPending.toString() + task.courseName)
          }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
          HitaButton({ label: (this.view === HomeworkView.HIDDEN ? '恢复到待办' : '在本机收起') +
            (this.selected.length ? ' ' + this.selected.length + ' 项' : ''),
            disabled: !this.selected.length || this.busy, onTap: () => { void this.submit(); } })
        }
      }.layoutWeight(1).width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth }).enabled(!this.busy)
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.navBarInset + HitaDesign.spaceMd })
    }.width('100%').height('100%')
      .backgroundColor(CompatibleSheetMaterial.bodyColor($r('app.color.hita_page_f6f7fa')))
  }
}
