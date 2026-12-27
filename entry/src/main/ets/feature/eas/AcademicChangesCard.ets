import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { HitaTag } from '../../common/components/HitaTag';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { AcademicChange } from './data/AcademicChanges';

/** 变动只展示在本次查询页，行点击沿用原有详情与复习入口。 */
@Component
export struct AcademicChangesCard {
  @Prop changes: AcademicChange[] = [];
  @State private expanded: boolean = false;
  onOpen: (index: number) => void = () => {};

  build() {
    Column({ space: HitaDesign.spaceSm }) {
      ForEach(this.expanded ? this.changes : this.changes.slice(0, 3), (change: AcademicChange) => {
        Row({ space: HitaDesign.spaceXs }) {
          Column({ space: HitaDesign.space2xs }) {
            Row({ space: HitaDesign.spaceXs }) {
              HitaTag({ text: change.label })
              Text(change.title).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
                .fontColor(HitaColors.onSurface).layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%')
            Text(change.detail).fontSize(HitaDesign.caption).fontColor(HitaColors.primary).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(HitaDesign.iconXs)
            .fontColor([HitaColors.onSurfaceVariant]).accessibilityLevel('no')
        }.width('100%').constraintSize({ minHeight: HitaDesign.rowMinHeight })
          .onClick(() => this.onOpen(change.index))
      }, (change: AcademicChange) => JSON.stringify(change))
      if (this.changes.length > 3) {
        HitaButton({ label: this.expanded ? '收起' : '查看全部 ' + this.changes.length + ' 项变动',
          variant: HitaButtonVariant.NEUTRAL, onTap: () => { this.expanded = !this.expanded; } })
      }
    }.width('100%').padding(HitaDesign.inset).borderRadius(HitaDesign.cardRadius).backgroundColor($r('app.color.hita_surface'))
  }
}
