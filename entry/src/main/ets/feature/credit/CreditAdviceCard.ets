import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { CreditAdvice, CreditCandidate, CreditGap, CreditTrial } from './CreditAdvice';
import { CreditStatus, creditStatusText } from './CreditStatus';
import { creditNumber } from './LocalCreditData';

const FILTERS: string[] = ['全部', '必修待补', '在修', '已选'];

function gapText(gap: CreditGap): string {
  const parts: string[] = [];
  if (gap.credits) parts.push(creditNumber(gap.credits) + ' 学分');
  if (gap.count) parts.push(gap.count + ' 门');
  return parts.length ? '还差 ' + parts.join(' · ') : '预计补齐';
}

/** 试算只保留在当前展开的卡片内。 */
@Component
export struct CreditAdviceCard {
  @Prop @Watch('recalculate') advice: CreditAdvice = new CreditAdvice();
  @State private trial: CreditTrial = new CreditTrial();
  @State private selected: string[] = [];
  @State private allGaps: boolean = false;
  @State private filter: number = 0;
  @State private query: string = '';
  @State private limit: number = 8;

  aboutToAppear(): void { this.recalculate(); }

  private recalculate(): void {
    this.selected = this.selected.filter((key: string) =>
      this.advice.candidates.some((row: CreditCandidate) => row.key === key && row.canTry()));
    this.trial = this.advice.trial(this.selected);
  }

  private choose(key: string, checked: boolean): void {
    if (this.selected.includes(key) === checked) return;
    this.selected = checked ? this.selected.concat(key) : this.selected.filter((id: string) => id !== key);
    this.trial = this.advice.trial(this.selected);
  }

  private filtered(): CreditCandidate[] {
    const keyword = this.query.trim().toLowerCase();
    return this.advice.candidates.filter((row: CreditCandidate) => {
      if (this.filter === 1 && !row.missingRequired()) return false;
      if (this.filter === 2 && row.status !== CreditStatus.STUDYING) return false;
      if (this.filter === 3 && !this.selected.includes(row.key)) return false;
      return !keyword || [row.name, row.code, row.groupName, row.nature].join(' ').toLowerCase().includes(keyword);
    });
  }

  private summary(): string {
    const text = this.trial.count ? '假设所选 ' + this.trial.count + ' 门均计入，可增加 ' +
      creditNumber(this.trial.credits) + ' 学分' : '必修待补 ' + this.advice.requiredCount + ' 门 · 在修 ' +
      this.advice.studyingCount + ' 门';
    if (this.trial.remaining === undefined) return text;
    return text + '\n' + (this.trial.count ? '预计还差 ' : '总学分还差 ') + creditNumber(this.trial.remaining) + ' 学分';
  }

  @Builder
  private course(row: CreditCandidate) {
    Row({ space: HitaDesign.spaceSm }) {
      Column({ space: HitaDesign.space2xs }) {
        Text(row.name).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
        Text([row.status === CreditStatus.OPEN ? '' : creditStatusText(row.status),
          row.nature || '性质未标明', row.credits ? creditNumber(row.credits) + ' 学分' : '学分待核对',
          row.groupName, row.code, row.term].filter((s: string) => !!s).join(' · '))
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        .onClick(() => { if (row.canTry()) this.choose(row.key, !this.selected.includes(row.key)); })
      if (row.canTry()) {
        Checkbox().select(this.selected.includes(row.key)).selectedColor(HitaColors.primary)
          .accessibilityText('试算' + row.name)
          .onChange((checked: boolean) => this.choose(row.key, checked))
      }
    }.width('100%').constraintSize({ minHeight: HitaDesign.rowMinHeight })
  }

  build() {
    Column({ space: HitaDesign.spaceSm }) {
      if (this.advice.candidates.length || this.advice.remaining !== undefined) {
        Row({ space: HitaDesign.spaceXs }) {
          Text(this.advice.candidates.length ? this.summary() :
            '总学分还差 ' + creditNumber(this.advice.remaining) + ' 学分')
            .fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.primary).layoutWeight(1)
          if (this.selected.length) {
            HitaButton({ label: '清空试算', variant: HitaButtonVariant.SECONDARY, fitContent: true,
              buttonHeight: HitaDesign.compactControlHeight,
              onTap: () => { this.selected = []; this.filter = 0; this.recalculate(); } })
          }
        }.width('100%')
      }
      ForEach(this.trial.gaps.slice(0, this.allGaps ? this.trial.gaps.length : 4), (gap: CreditGap) => {
        Row({ space: HitaDesign.spaceXs }) {
          Text(gap.label).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface).layoutWeight(1)
          Text(gapText(gap)).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }.width('100%')
      })
      if (this.trial.gaps.length > 4) {
        HitaButton({ label: this.allGaps ? '收起要求' : '查看全部 ' + this.trial.gaps.length + ' 项要求',
          variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.compactControlHeight,
          onTap: () => { this.allGaps = !this.allGaps; } })
      }
      ForEach(this.advice.notices, (notice: string) => {
        Text(notice).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).width('100%')
      })
      if (this.advice.candidates.length) {
        Text('勾选课程试算，仅抵扣归属明确的课组。').fontSize(HitaDesign.caption)
          .fontColor(HitaColors.onSurfaceVariant).width('100%')
        Row({ space: HitaDesign.spaceXs }) {
          Search({ value: this.query, placeholder: '课程、课号或课组' }).layoutWeight(1)
            .onChange((text: string) => { this.query = text; this.limit = 8; })
          Select(FILTERS.map((value: string): SelectOption => ({ value: value })))
            .selected(this.filter).value(FILTERS[this.filter])
            .onSelect((index: number) => { this.filter = index; this.limit = 8; })
        }.width('100%')
        ForEach(this.filtered().slice(0, this.limit), (row: CreditCandidate) => {
          this.course(row)
        })
        if (!this.filtered().length) {
          Text('暂无符合条件的课程').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        } else if (this.filtered().length > this.limit) {
          HitaButton({ label: '查看更多课程', variant: HitaButtonVariant.SECONDARY,
            buttonHeight: HitaDesign.compactControlHeight, onTap: () => { this.limit += 16; } })
        }
      }
    }.width('100%').padding(HitaDesign.inset)
  }
}
