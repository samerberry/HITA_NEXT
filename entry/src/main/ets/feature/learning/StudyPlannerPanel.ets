import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { EasEventItem, EasEventType } from '../../common/model/timetable/TimetableModels';
import { DOW_FULL, EasTimeTools } from '../../common/util/EasTimeTools';
import { HeaderBackButton } from '../../common/components/HeaderBackButton';
import { HeaderActionButton } from '../../common/components/HeaderActionButton';
import { HitaListRow } from '../../common/components/HitaListRow';
import { ImmersiveHeader } from '../../common/components/ImmersiveHeader';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { CompatiblePickerMaterial } from '../../common/theme/CompatiblePickerMaterial';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';
import { PersonalReminderPicker } from '../timetable/ui/PersonalReminderPicker';
import { StudyPeriod, StudySlot } from './StudyPlanner';
import { StudyGoal, StudyPlanData } from './StudyPlanData';

const LENGTHS: number[] = [30, 45, 60, 90, 120];
const TIMES: string[] = ['不限', '上午', '下午', '晚上'];

@Component
export struct StudyPlannerPanel {
  @Prop anchorId: string = '';
  onClose: () => void = () => {};
  onBusyChanged: (busy: boolean) => void = () => {};
  onBackReady: (handler: () => boolean) => void = () => {};
  @StorageProp('hita_nav_bar_vp') navBarInset: number = 16;
  @State private loading: boolean = true;
  @State private saving: boolean = false;
  @State private error: string = '';
  @State private minutes: number = 60;
  @State private period: StudyPeriod = StudyPeriod.ANY;
  @State private goal: StudyGoal = new StudyGoal();
  @State private slots: StudySlot[] = [];
  @State private selected: StudySlot | undefined = undefined;
  @State private title: string = '';
  @State private place: string = '';
  @State private reminder: number = -1;
  private data?: StudyPlanData;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.onBackReady(() => this.back());
    void this.load();
  }

  aboutToDisappear(): void { this.active = false; }

  private back(): boolean {
    if (this.saving) return true;
    if (!this.selected) return false;
    this.selected = undefined;
    void this.load();
    return true;
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      const db = RdbHelper.getInstance();
      await db.init(this.getUIContext().getHostContext() as common.Context);
      const data = await StudyPlanData.load(db, this.anchorId, Date.now());
      if (!this.active) return;
      this.data = data;
      this.goal = data.goals.find(item => item.id === this.goal.id) ?? data.goals[0];
      this.suggest();
    } catch (_) {
      if (this.active) {
        this.data = undefined;
        this.slots = [];
        this.error = '未能读取课表和待办，请刷新重试';
      }
    } finally { if (this.active) this.loading = false; }
  }

  private suggest(): void {
    this.slots = this.data?.suggest(Date.now(), this.minutes, this.period, this.goal) ?? [];
  }

  private choose(labels: string[], selected: number, pick: (index: number) => void): void {
    if (!this.active || this.loading || this.saving) return;
    this.getUIContext().showTextPickerDialog(CompatiblePickerMaterial.textOptions({
      range: labels, selected: selected, canLoop: false,
      onAccept: (result: TextPickerResult) => {
        const index = Number(result.index);
        if (!this.active || index < 0 || index >= labels.length || !Number.isInteger(index)) return;
        pick(index);
        this.suggest();
      }
    }, true));
  }

  private chooseGoal(): void {
    if (!this.data) return;
    const goals = this.data.goals;
    const labels = goals.map(item => item.deadline ?
      EasTimeTools.printDate(item.deadline).slice(5) + ' · ' + item.title : item.title);
    this.choose(labels, goals.findIndex(item => item.id === this.goal.id), index => { this.goal = goals[index]; });
  }

  private deadlineText(): string {
    const time = this.goal.deadline;
    return time ? (this.goal.exam ? '开考 ' : '截止 ') + EasTimeTools.printDate(time) + ' ' + EasTimeTools.printTime(time) : '';
  }

  private slotDay(slot: StudySlot): string {
    const today = new Date();
    const tomorrow = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1);
    const date = EasTimeTools.printDate(slot.from);
    const day = date === EasTimeTools.printDate(today.getTime()) ? '今天' :
      date === EasTimeTools.printDate(tomorrow.getTime()) ? '明天' : DOW_FULL[EasTimeTools.getDow(slot.from)];
    return day + ' · ' + date.slice(5);
  }

  private slotTime(slot: StudySlot): string {
    return EasTimeTools.printTime(slot.from) + ' – ' + EasTimeTools.printTime(slot.to);
  }

  private review(slot: StudySlot): void {
    if (!this.active || this.loading || this.saving) return;
    this.error = '';
    this.title = (this.goal.id ? (this.goal.exam ? '' : '自习 · ') + this.goal.title : '自习').slice(0, 120);
    this.selected = slot;
  }

  private async save(): Promise<void> {
    if (!this.active || this.saving || !this.selected || !this.data || !this.title.trim()) return;
    const table = this.data.tableAt(this.selected.from);
    if (!table) { this.error = '课表已变化，请返回重新选择'; return; }
    const event = new EasEventItem();
    event.type = EasEventType.OTHER;
    event.name = this.title.trim();
    event.timetableId = table.id;
    event.place = this.place.trim();
    event.from = this.selected.from;
    event.to = this.selected.to;
    event.personalReminderMinutes = this.reminder;
    this.error = '';
    this.saving = true;
    this.onBusyChanged(true);
    try {
      await this.data.save(RdbHelper.getInstance(), event, this.goal);
    } catch (error) {
      if (this.active) this.error = error instanceof Error && /^(课表|学习目标|与“|请)/.test(error.message) ?
        error.message : '未能添加自习，请返回刷新后重试';
      return;
    } finally {
      this.saving = false;
      this.onBusyChanged(false);
    }
    if (this.active) {
      try { this.getUIContext().getPromptAction().showToast({ message: '自习已加入时间表' }); } catch (_) {}
      this.onClose();
    }
  }

  @Builder
  private preferences() {
    Column() {
      HitaListRow({ title: '学习目标', showIcon: false, subtitle: this.goal.title, detail: this.deadlineText(),
        onTap: () => this.chooseGoal() })
      HitaListRow({ title: '自习时长', showIcon: false, divider: true, value: this.minutes + ' 分钟',
        onTap: () => this.choose(LENGTHS.map(item => item + ' 分钟'), LENGTHS.indexOf(this.minutes),
          index => { this.minutes = LENGTHS[index]; }) })
      HitaListRow({ title: '偏好时段', showIcon: false, divider: true, value: TIMES[this.period],
        onTap: () => this.choose(TIMES, this.period, index => { this.period = index; }) })
    }.width('100%').backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
      .borderRadius(HitaDesign.cardRadius)

    Text('近 7 天推荐').width('100%').fontSize(HitaDesign.section)
      .fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
    if (this.slots.length) {
      Column() {
        ForEach(this.slots, (slot: StudySlot, index: number) => {
          HitaListRow({ title: this.slotDay(slot), showIcon: false, value: this.slotTime(slot),
            divider: index > 0, onTap: () => this.review(slot) })
        }, (slot: StudySlot) => slot.from + '-' + slot.to)
      }.width('100%').backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
        .borderRadius(HitaDesign.cardRadius)
    } else {
      Text(this.goal.deadline ? '截止前暂无合适的时段，试试缩短时长或调整时段' : '未来 7 天的课表内暂无合适时段')
        .width('100%').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
    }
  }

  @Builder
  private preview(slot: StudySlot) {
    Column({ space: HitaDesign.spaceXs }) {
      Text(this.slotTime(slot)).fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.primary)
      Text(this.slotDay(slot) + ' · ' + (this.data?.tableAt(slot.from)?.name ?? ''))
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
    }.alignItems(HorizontalAlign.Start).width('100%').padding(HitaDesign.inset)
      .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface'))).borderRadius(HitaDesign.cardRadius)
    Column() {
      TextInput({ text: this.title, placeholder: '自习名称' }).height(HitaDesign.rowMinHeight)
        .backgroundColor(Color.Transparent).fontSize(HitaDesign.body).maxLength(120)
        .onChange(value => { this.title = value; })
      Divider().color(HitaColors.divider).margin({ left: HitaDesign.inset, right: HitaDesign.inset })
      TextInput({ text: this.place, placeholder: '地点（选填）' }).height(HitaDesign.rowMinHeight)
        .backgroundColor(Color.Transparent).fontSize(HitaDesign.body).maxLength(120)
        .onChange(value => { this.place = value; })
      Divider().color(HitaColors.divider).margin({ left: HitaDesign.inset, right: HitaDesign.inset })
      PersonalReminderPicker({ minutes: this.reminder, onChange: (minutes: number) => {
        this.reminder = minutes;
        this.error = '';
      } })
    }.width('100%').enabled(!this.saving).backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
      .borderRadius(HitaDesign.cardRadius)
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceMd }) {
          HeaderBackButton({ onBack: () => { if (!this.back()) this.onClose(); } }).enabled(!this.saving)
          Text(this.selected ? '核对自习' : '安排自习').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          HeaderActionButton({ label: this.selected ? '添加' : '刷新', materialEnabled: CompatibleSheetMaterial.isEnabled(),
            disabled: this.loading || this.saving || (!!this.selected && !this.title.trim()),
            onTap: () => { if (this.selected) void this.save(); else void this.load(); } })
        }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Scroll() {
        Column({ space: HitaDesign.spaceMd }) {
          if (this.loading) {
            LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
          } else if (this.selected) {
            this.preview(this.selected)
          } else if (!this.error) {
            this.preferences()
          }
          if (this.error) {
            Text(this.error).fontSize(HitaDesign.caption).fontColor(HitaColors.error).width('100%')
          }
        }.width('100%').padding(HitaDesign.inset)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding({ bottom: this.navBarInset })
  }
}
