import { HitaButton, HitaButtonVariant } from '../../../common/components/HitaButton';
import { HitaListRow, HitaRowAccessory } from '../../../common/components/HitaListRow';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { EasCredentials, EasCredentialStore } from './EasCredentialStore';
import { isValidTotpSecret } from './EasTotp';
import { EasCampus } from '../EasSession';

const ACTION_NONE: number = 0;
const ACTION_SAVE: number = 1;
const ACTION_DELETE: number = 2;

@Extend(TextInput)
function secureCredentialInput() {
  .type(InputType.Password)
  .showPasswordIcon(false)
  .enableAutoFill(false)
  .copyOption(CopyOptions.None)
  .fontSize(HitaDesign.body)
  .fontColor(HitaColors.onSurface)
  .placeholderColor(HitaColors.onSurfaceVariant)
  .width('100%')
  .height(HitaDesign.minTouchTarget)
  .padding({ left: HitaDesign.spaceSm, right: HitaDesign.spaceSm })
  .borderRadius(HitaDesign.fieldRadius)
  .backgroundColor($r('app.color.hita_control'));
}

@Component
export struct EasCredentialEditor {
  @Prop @Watch('resetState') studentId: string = '';
  @Prop @Watch('resetState') sessionGeneration: number = 0;
  @Prop @Watch('resetState') credentialRevision: number = 0;
  @Prop @Watch('resetState') trustDevice: boolean = false;
  @Require onSave: (studentId: string, generation: number, revision: number, trustDevice: boolean,
    credentials?: EasCredentials) => Promise<void> = async () => {};
  @Require onDelete: (studentId: string, generation: number, revision: number) => Promise<void> = async () => {};
  onEditing: (editing: boolean) => void = () => {};

  @State private expanded: boolean = false;
  @State private password: string = '';
  @State private totpSecret: string = '';
  @State private trustDeviceDraft: boolean = false;
  @State private busyAction: number = ACTION_NONE;
  @State private errorText: string = '';
  private revision: number = 0;

  aboutToAppear(): void {
    this.trustDeviceDraft = this.trustDevice;
  }

  aboutToDisappear(): void {
    this.resetState();
  }

  private showTotpHelp(): void {
    this.getUIContext().showAlertDialog({
      title: '如何获取 TOTP 密钥？',
      message: '1. 登录学校统一身份认证平台，在账号安全设置中找到动态令牌绑定入口。\n\n' +
        '2. 绑定时，若二维码旁有「无法扫码」或「手动输入」选项，点击查看 Base32 密钥。\n\n' +
        '没有密钥可以留空。请勿填写六位动态验证码，也不要向他人分享密钥或二维码。',
      confirm: { value: '知道了', action: () => {} }
    });
  }

  private resetState(): void {
    this.revision++;
    this.expanded = false;
    this.password = '';
    this.totpSecret = '';
    this.trustDeviceDraft = this.trustDevice;
    this.busyAction = ACTION_NONE;
    this.errorText = '';
    this.onEditing(false);
  }

  private toggleExpanded(): void {
    if (this.busyAction !== ACTION_NONE) return;
    if (this.expanded) {
      this.resetState();
    } else {
      this.trustDeviceDraft = this.trustDevice;
      this.expanded = true;
      this.onEditing(true);
    }
  }

  private async update(action: number): Promise<void> {
    if (!this.expanded || this.busyAction !== ACTION_NONE || !this.studentId.trim()) return;
    const secret: string = this.totpSecret.trim();
    const trustChanged: boolean = this.trustDeviceDraft !== this.trustDevice;
    if (action === ACTION_SAVE) {
      if (secret && !isValidTotpSecret(secret)) {
        this.errorText = '请输入有效的 Base32 密钥，或留空';
        return;
      }
      if (this.credentialRevision > 0 && !this.password && !secret && !trustChanged) {
        this.errorText = '请输入要更新的密码或 TOTP 密钥，或调整设备信任设置';
        return;
      }
    }
    const revision = this.revision;
    this.busyAction = action;
    this.errorText = '';
    try {
      if (action === ACTION_SAVE) {
        if (this.credentialRevision > 0 && !this.password && !secret) {
          await this.onSave(this.studentId, this.sessionGeneration, this.credentialRevision,
            this.trustDeviceDraft, undefined);
        } else {
          let passwordToSave: string = this.password;
          let secretToSave: string = secret;
          if (this.credentialRevision > 0 && (!passwordToSave || !secretToSave)) {
            const existing: EasCredentials | undefined = await EasCredentialStore.load(EasCampus.SHENZHEN, this.studentId);
            if (!passwordToSave) passwordToSave = existing?.password ?? '';
            if (!secretToSave) secretToSave = existing?.totpSecret ?? '';
          }
          if (!passwordToSave) {
            this.errorText = '请输入统一认证密码';
            this.busyAction = ACTION_NONE;
            return;
          }
          const credentials = new EasCredentials(this.studentId, passwordToSave, secretToSave);
          await this.onSave(this.studentId, this.sessionGeneration, this.credentialRevision,
            this.trustDeviceDraft, credentials);
        }
      } else {
        await this.onDelete(this.studentId, this.sessionGeneration, this.credentialRevision);
      }
      if (this.revision === revision) this.resetState();
    } catch (_) {
      if (this.revision !== revision) return;
      this.errorText = action === ACTION_SAVE ? '保存失败，请重试' : '删除失败，请重试';
      this.busyAction = ACTION_NONE;
    }
  }

  build() {
    Column() {
      HitaListRow({
        symbol: $r('sys.symbol.lock_shield'),
        title: '本机自动重登录',
        subtitle: this.credentialRevision > 0 ?
          (this.trustDevice ? '已保存 · 自动信任本设备' : '已保存') :
          '未配置',
        accessory: HitaRowAccessory.DISCLOSURE,
        expanded: this.expanded,
        disabled: this.busyAction !== ACTION_NONE,
        onTap: () => { this.toggleExpanded(); }
      });

      if (this.expanded) {
        Divider()
          .strokeWidth(HitaDesign.hairline)
          .color(HitaColors.divider)
          .margin({ left: HitaDesign.inset, right: HitaDesign.inset });

        Column({ space: HitaDesign.spaceXs }) {
          Row({ space: HitaDesign.gap }) {
            Column({ space: HitaDesign.space2xs }) {
              Text('统一认证密码')
                .constraintSize({ minHeight: HitaDesign.minTouchTarget })
                .fontSize(HitaDesign.caption)
                .fontColor(HitaColors.onSurfaceVariant)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis });
              TextInput({ text: this.password, placeholder: this.credentialRevision > 0 ? '留空不修改' : '输入密码' })
                .accessibilityText('统一认证密码')
                .secureCredentialInput()
                .enabled(this.busyAction === ACTION_NONE)
                .onChange((value: string) => {
                  this.password = value;
                  this.errorText = '';
                });
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start);

            Column({ space: HitaDesign.space2xs }) {
              Row({ space: HitaDesign.space2xs }) {
                Text('TOTP 密钥（可选）')
                  .fontSize(HitaDesign.caption)
                  .fontColor(HitaColors.onSurfaceVariant)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .flexShrink(1);
                SymbolGlyph($r('sys.symbol.info_circle'))
                  .fontSize(HitaDesign.iconSm)
                  .fontColor([HitaColors.primary])
                  .flexShrink(0);
              }
              .width('100%')
              .constraintSize({ minHeight: HitaDesign.minTouchTarget })
              .accessibilityGroup(true)
              .accessibilityText('TOTP 密钥，可选，点击查看获取方法')
              .onClick(() => { this.showTotpHelp(); });
              TextInput({ text: this.totpSecret, placeholder: this.credentialRevision > 0 ? '留空不修改' : 'Base32 密钥' })
                .accessibilityText('TOTP Base32 密钥，可选')
                .secureCredentialInput()
                .enabled(this.busyAction === ACTION_NONE)
                .onChange((value: string) => {
                  this.totpSecret = value;
                  this.errorText = '';
                });
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start);
          }
          .width('100%')
          .alignItems(VerticalAlign.Top);

          Row({ space: HitaDesign.spaceXs }) {
            Text('自动信任本设备')
              .fontSize(HitaDesign.caption)
              .fontColor(HitaColors.onSurface)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1);

            Toggle({ type: ToggleType.Switch, isOn: this.trustDeviceDraft })
              .selectedColor(HitaColors.primary)
              .enabled(this.busyAction === ACTION_NONE)
              .accessibilityText('自动信任本设备')
              .onChange((enabled: boolean) => {
                this.trustDeviceDraft = enabled;
                this.errorText = '';
              });
          }
          .width('100%')
          .constraintSize({ minHeight: HitaDesign.minTouchTarget })
          .padding({ left: HitaDesign.spaceSm, right: HitaDesign.spaceSm,
            top: HitaDesign.spaceXs, bottom: HitaDesign.spaceXs })
          .borderRadius(HitaDesign.fieldRadius)
          .backgroundColor($r('app.color.hita_control'))
          .alignItems(VerticalAlign.Center);

          Text('密码和密钥仅保存在本机，不参与备份。')
            .fontSize(HitaDesign.caption)
            .fontColor(HitaColors.onSurfaceVariant)
            .width('100%');

          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(HitaDesign.caption)
              .fontColor(HitaColors.error)
              .width('100%');
          }

          Row({ space: HitaDesign.gap }) {
            HitaButton({
              label: this.busyAction === ACTION_SAVE ? '保存中' : '保存',
              variant: HitaButtonVariant.PRIMARY,
              buttonHeight: HitaDesign.minTouchTarget,
              disabled: this.busyAction !== ACTION_NONE,
              onTap: () => { void this.update(ACTION_SAVE); }
            })
              .width(0)
              .layoutWeight(1);
            HitaButton({
              label: '取消',
              variant: HitaButtonVariant.NEUTRAL,
              buttonHeight: HitaDesign.minTouchTarget,
              disabled: this.busyAction !== ACTION_NONE,
              onTap: () => { this.resetState(); }
            })
              .width(0)
              .layoutWeight(1);

            if (this.credentialRevision > 0) {
              HitaButton({
                label: this.busyAction === ACTION_DELETE ? '删除中' : '删除',
                variant: HitaButtonVariant.DANGER,
                buttonHeight: HitaDesign.minTouchTarget,
                disabled: this.busyAction !== ACTION_NONE,
                onTap: () => { void this.update(ACTION_DELETE); }
              })
                .width(0)
                .layoutWeight(1);
            }
          }
          .width('100%');
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({
          left: HitaDesign.inset,
          right: HitaDesign.inset,
          top: HitaDesign.spaceSm,
          bottom: HitaDesign.spaceSm
        });
      }
    }
    .width('100%')
    .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface_soft_f8fafd')))
    .border({ width: 1, color: $r('app.color.hita_divider_e3eaf2') })
    .borderRadius(HitaDesign.cardRadius);
  }
}
