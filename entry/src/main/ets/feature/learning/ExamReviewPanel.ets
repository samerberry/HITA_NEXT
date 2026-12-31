import { HitaButton } from '../../common/components/HitaButton';
import { HitaListRow, HitaRowAccessory } from '../../common/components/HitaListRow';
import { CompatiblePickerMaterial } from '../../common/theme/CompatiblePickerMaterial';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { HitaColors } from '../../common/theme/HitaColors';
import { EasTimeTools } from '../../common/util/EasTimeTools';
import { ExamReviewPlan } from './ExamReviewPlan';
import { StudySlot } from './StudyPlanner';

const RANGES: number[] = [1, 3, 7, 14, 21, 30];
const COUNTS: number[] = [1, 2, 3, 4, 5, 6];
const LENGTHS: number[] = [30, 45, 60, 90, 120];

@Component
export struct ExamReviewPanel {
  @Prop standalone: boolean = false;
  onPreview: (days: number, count: number, minutes: number) => ExamReviewPlan = () => new ExamReviewPlan();
  onSave: (plan: ExamReviewPlan, remind: boolean) => Promise<void> = async () => {};
  @State private expanded: boolean = false;
  @State private plan: ExamReviewPlan = new ExamReviewPlan();
  @State private remind: boolean = false;
  @State private saving: boolean = false;
  @State private error: string = '';
  private active: boolean = false;
  private initialized: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    if (this.standalone) {
      this.expanded = true;
      this.preview(this.plan.days, this.plan.count, this.plan.minutes);
    }
  }
  aboutToDisappear(): void { this.active = false; }

  private preview(days: number, count: number, minutes: number): void {
    this.error = '';
    this.plan = this.onPreview(days, count, minutes);
    if (!this.initialized && !this.plan.existing && !this.plan.selected.length && this.plan.candidates.length) {
      this.plan = this.onPreview(days, this.plan.candidates.length, minutes);
    }
    this.initialized = true;
  }

  private choose(labels: string[], selected: number, apply: (index: number) => void): void {
    if (!this.active || this.saving || !labels.length) return;
    this.getUIContext().showTextPickerDialog(CompatiblePickerMaterial.textOptions({
      range: labels, selected: selected, canLoop: false,
      onAccept: (result: TextPickerResult) => {
        const index = Number(result.index);
        if (this.active && this.expanded && !this.saving && Number.isInteger(index) && index >= 0 && index < labels.length) {
          this.error = '';
          apply(index);
        }
      }
    }, true));
  }

  private label(slot: StudySlot): string {
    return EasTimeTools.printDate(slot.from).slice(5) + ' · ' + EasTimeTools.printTime(slot.from) +
      ' – ' + EasTimeTools.printTime(slot.to);
  }

  private changeTime(position: number): void {
    const slots = this.plan.options(position);
    this.choose(slots.map(slot => this.label(slot)),
      slots.findIndex(slot => slot.from === this.plan.selected[position].from), index => {
        const next = this.plan.selected.slice();
        next[position] = slots[index];
        this.plan.selected = next;
      });
  }

  private async save(): Promise<void> {
    if (!this.active || this.saving || !this.plan.selected.length) return;
    this.saving = true;
    this.error = '';
    try {
      await this.onSave(this.plan, this.remind);
      if (this.active) this.expanded = false;
    } catch (error) {
      if (this.active) {
        this.preview(this.plan.days, this.plan.count, this.plan.minutes);
        this.error = error instanceof Error && /[\u4e00-\u9fff]/.test(error.message) ? error.message : '保存失败，请重试';
      }
    } finally {
      this.saving = false;
    }
  }

  build() {
    Column() {
      if (!this.standalone) {
        HitaListRow({ title: '倒排复习计划', showIcon: false, expanded: this.expanded,
          accessory: HitaRowAccessory.DISCLOSURE, onTap: () => {
            this.expanded = !this.expanded;
            if (this.expanded) this.preview(this.plan.days, this.plan.count, this.plan.minutes);
          } })
      }
      if (this.expanded) {
        HitaListRow({ title: '安排范围', showIcon: false, divider: !this.standalone, value: '考前 ' + this.plan.days + ' 天',
          onTap: () => this.choose(RANGES.map(v => '考前 ' + v + ' 天'), RANGES.indexOf(this.plan.days),
            i => this.preview(RANGES[i], this.plan.count, this.plan.minutes)) })
        HitaListRow({ title: '复习总次数', showIcon: false, divider: true, value: this.plan.count + ' 次',
          subtitle: this.plan.existing ? '已安排 ' + this.plan.existing + ' 次' : '',
          onTap: () => this.choose(COUNTS.map(v => v + ' 次'), COUNTS.indexOf(this.plan.count),
            i => this.preview(this.plan.days, COUNTS[i], this.plan.minutes)) })
        HitaListRow({ title: '每次时长', showIcon: false, divider: true, value: this.plan.minutes + ' 分钟',
          onTap: () => this.choose(LENGTHS.map(v => v + ' 分钟'), LENGTHS.indexOf(this.plan.minutes),
            i => this.preview(this.plan.days, this.plan.count, LENGTHS[i])) })
        if (this.plan.selected.length > 0) {
          HitaListRow({ title: '开始时提醒', showIcon: false, divider: true, checked: this.remind,
            accessory: HitaRowAccessory.SWITCH, onToggle: (value: boolean) => { this.remind = value; } })
          ForEach(this.plan.selected, (slot: StudySlot, index: number) => {
            HitaListRow({ title: this.plan.stages[index], subtitle: this.label(slot), showIcon: false, divider: true,
              disabled: this.plan.options(index).length < 2, onTap: () => this.changeTime(index) })
          }, (slot: StudySlot, index: number) => index + ':' + this.plan.stages[index] + ':' + slot.from + ':' + slot.to)
        }
        if (this.error || this.plan.message) {
          Text(this.error || this.plan.message).width('100%').fontSize(HitaDesign.caption)
            .fontColor(this.error ? HitaColors.error : HitaColors.onSurfaceVariant).padding(HitaDesign.inset)
        }
        if (this.plan.selected.length > 0) {
          Row() {
            HitaButton({ label: '添加 ' + this.plan.selected.length + ' 项复习待办', disabled: this.saving,
              onTap: () => { void this.save(); } })
          }.width('100%').padding(HitaDesign.inset)
        }
      }
    }.width('100%').enabled(!this.saving).backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
      .borderRadius(HitaDesign.cardRadius)
  }
}
