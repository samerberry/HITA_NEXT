import { HitaDesign } from '../../common/theme/HitaDesign';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { HitaListRow } from '../../common/components/HitaListRow';
import { creditNumber } from './LocalCreditData';
import { ClaimTarget } from './WeihaiStudyPlan';

@CustomDialog
export struct CreditClaimDialog {
  controller: CustomDialogController;
  source: string = '';
  choices: ClaimTarget[] = [];
  matched: number = 0;
  onPreview: (target: string) => number = () => 0;
  onSave: (target: string) => Promise<void> = async () => {};
  @State query: string = '';
  @State selected: string = '';
  @State preview: string = '';
  @State error: string = '';
  @State saving: boolean = false;

  private filtered(): ClaimTarget[] {
    const text = this.query.trim().toLowerCase();
    return this.choices.filter((item: ClaimTarget) => (item.title + ' ' + item.detail).toLowerCase().includes(text));
  }

  private select(target: string): void {
    if (this.saving) return;
    this.error = '';
    this.selected = '';
    this.preview = '';
    if (!target) return;
    try {
      const after = this.onPreview(target);
      this.preview = '本机已匹配 ' + creditNumber(this.matched) + ' → ' + creditNumber(after) +
        ' 学分，已获总学分和毕业目标不变。';
      this.selected = target;
    } catch (_) {
      this.error = '关联目标已变更，请刷新后重试';
    }
  }

  private async save(): Promise<void> {
    if (this.saving || !this.selected) return;
    this.saving = true;
    try {
      await this.onSave(this.selected);
      this.controller.close();
    } catch (_) {
      this.error = '未能保存关联，请刷新后重试';
    } finally {
      this.saving = false;
    }
  }

  build() {
    Column({ space: HitaDesign.spaceSm }) {
      Text('关联培养方案').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface).width('100%')
      Text(this.source).fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant).width('100%')
      Search({ value: this.query, placeholder: '搜索课程、课号或课组' }).enabled(!this.saving)
        .onChange((text: string) => { this.query = text; this.select(''); })
      Scroll() {
        Column() {
          if (!this.filtered().length) {
            Text('没有可关联的课程或课组').fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
              .padding(HitaDesign.inset)
          }
          ForEach(this.filtered(), (item: ClaimTarget) => {
            HitaListRow({ showIcon: false, title: item.title, subtitle: item.detail,
              value: this.selected === item.key ? '已选' : '', disabled: this.saving,
              onTap: () => { this.select(item.key); } })
          }, (item: ClaimTarget) => item.key)
        }.width('100%')
      }.constraintSize({ maxHeight: '40%' }).width('100%')
      Text(this.error || this.preview || '仅调整本机匹配结果，已获学分不变。').fontSize(HitaDesign.caption).width('100%')
        .fontColor(this.error ? $r('app.color.hita_error') : HitaColors.onSurfaceVariant)
      Row({ space: HitaDesign.gap }) {
        HitaButton({ label: '取消', variant: HitaButtonVariant.NEUTRAL, disabled: this.saving,
          onTap: (): void => { this.controller.close(); } }).layoutWeight(1)
        HitaButton({ label: '关联', variant: HitaButtonVariant.PRIMARY, disabled: !this.selected || this.saving,
          onTap: () => { void this.save(); } }).layoutWeight(1)
      }.width('100%')
    }.width('100%').padding(HitaDesign.inset).backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
  }
}
