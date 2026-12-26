import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { HitaColors } from '../../common/theme/HitaColors';
import { EasNicknameProfile } from './EasNicknameStore';

@CustomDialog
export struct EasNicknameDialog {
  controller: CustomDialogController;
  initial: EasNicknameProfile = new EasNicknameProfile('');
  academicName: string = '';
  dismiss: () => void = () => {};
  finish: () => void = () => {};
  onSave: (nickname: string) => void = () => {};
  @State private nickname: string = '';

  aboutToAppear(): void {
    this.nickname = this.initial.nickname;
  }

  aboutToDisappear(): void {
    this.finish();
  }

  build() {
    Column({ space: HitaDesign.spaceMd }) {
      Text('修改昵称').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
        .fontColor(HitaColors.onSurface).width('100%')
      TextInput({ text: this.nickname, placeholder: this.academicName || '输入昵称' })
        .placeholderColor(HitaColors.onSurfaceVariant)
        .cancelButton({ style: this.nickname.length > 0 ? CancelButtonStyle.CONSTANT : CancelButtonStyle.INVISIBLE })
        .fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).maxLength(40)
        .backgroundColor($r('app.color.hita_surface_soft')).borderRadius(HitaDesign.fieldRadius)
        .onChange((value: string) => { this.nickname = value; })
      Row({ space: HitaDesign.gap }) {
        HitaButton({ label: '取消', variant: HitaButtonVariant.NEUTRAL, onTap: () => this.dismiss() })
          .width(0).layoutWeight(1)
        HitaButton({ label: '保存', onTap: () => this.onSave(this.nickname.trim()) })
          .width(0).layoutWeight(1)
      }.width('100%')
    }
    .width('92%').constraintSize({ maxWidth: 420 }).padding(HitaDesign.spaceLg)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
  }
}
