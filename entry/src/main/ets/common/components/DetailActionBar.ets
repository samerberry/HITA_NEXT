import { HitaDesign } from '../theme/HitaDesign';
import { CompatibleMaterialModifier } from '../theme/CompatibleMaterialModifier';
import { CompatibleSheetMaterial } from '../theme/CompatibleSheetMaterial';
import { EasEventItem, EasEventType } from '../model/timetable/TimetableModels';
import { LearningTaskLink } from '../../feature/learning/LearningTaskLink';
import { ImmersiveHeader } from './ImmersiveHeader';
import { HeaderActionButton } from './HeaderActionButton';

/** Compact, trailing actions shared by course and exam detail sheets. */
@Component
export struct DetailActionBar {
  @Prop deleteLabel: string = '删除';
  @Prop busy: boolean = false;
  /** 课程可查看资料和作业，考试仅显示复习入口。 */
  @Prop taskEvent: EasEventItem | undefined = undefined;
  onResources: () => void = () => {};
  onEdit: () => void = () => {};
  onDelete: () => void = () => {};

  build() {
    Column() {
      ImmersiveHeader({ barHeight: 44, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceXs }) {
          if (this.taskEvent !== undefined) {
            if (this.taskEvent.type === EasEventType.CLASS && !!this.taskEvent.timetableId) {
              HeaderActionButton({ label: '课程资料', disabled: this.busy,
                materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => this.onResources() })
            }
            LearningTaskLink({ event: this.taskEvent, disabled: this.busy });
          }
          Button('编辑', { type: ButtonType.Capsule })
            .height(36).padding({ left: 16, right: 16 }).fontSize(HitaDesign.caption)
            .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
            .fontWeight(FontWeight.Medium)
            .fontColor(CompatibleSheetMaterial.isEnabled() ?
              CompatibleMaterialModifier.foreground($r('app.color.hita_primary')) : $r('app.color.hita_primary'))
            .backgroundColor($r('app.color.hita_selected'))
            .attributeModifier(new CompatibleMaterialModifier($r('app.color.hita_selected'), false,
              CompatibleSheetMaterial.isEnabled()))
            .enabled(!this.busy).onClick(() => this.onEdit());
          Button(this.deleteLabel, { type: ButtonType.Capsule })
            .height(36).padding({ left: 16, right: 16 }).fontSize(HitaDesign.caption)
            .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
            .fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_on_primary'))
            .backgroundColor($r('app.color.hita_error_fill'))
            .attributeModifier(new CompatibleMaterialModifier($r('app.color.hita_error_fill'), true,
              CompatibleSheetMaterial.isEnabled(), $r('app.color.hita_error_fill'), false))
            .enabled(!this.busy).onClick(() => this.onDelete());
        }
        .width('100%').height(44).justifyContent(FlexAlign.End);
      }
    }
    .width('100%').margin({ top: 12 });
  }
}
