import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { ImmersiveHeader } from '../../common/components/ImmersiveHeader';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { IMMERSIVE_RELEASE_MS, IMMERSIVE_TAP_RISE_MS } from '../../common/util/ImmersiveLightEffect';
import { CompatibleMaterialModifier } from '../../common/theme/CompatibleMaterialModifier';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';

/** Confine interactive material to the friend sheet. Keep the standard solid button for fallback and disabled states. */
@Component
export struct FriendSheetButton {
  @Prop label: string = '';
  @Prop variant: HitaButtonVariant = HitaButtonVariant.PRIMARY;
  @Prop buttonHeight: number = HitaDesign.buttonHeight;
  @Prop disabled: boolean = false;
  @Prop fitContent: boolean = false;
  onTap: () => void = () => {};
  @State private lightWidth: number = 0;
  @State private lightX: number = 0;
  @State private lightY: number = 0;
  @State private intensity: number = 0;
  private pointer: number = -1;

  private track(event: TouchEvent): void {
    const touch = event.touches[0];
    if (event.type === TouchType.Down && event.touches.length === 1) {
      this.pointer = touch.id;
      this.lightX = touch.x;
      this.lightY = touch.y;
      this.getUIContext().animateTo({ duration: IMMERSIVE_TAP_RISE_MS, curve: Curve.EaseOut }, () => {
        this.intensity = this.tinted() ? 0.32 : 0.58;
      });
    } else if (this.pointer >= 0) {
      if (event.type === TouchType.Move && event.touches.length === 1 && touch.id === this.pointer) {
        this.lightX = touch.x;
        this.lightY = touch.y;
      } else {
        this.pointer = -1;
        this.getUIContext().animateTo({ duration: IMMERSIVE_RELEASE_MS, curve: Curve.EaseOut }, () => {
          this.intensity = 0;
        });
      }
    }
  }

  private tinted(): boolean {
    return this.variant === HitaButtonVariant.PRIMARY || this.variant === HitaButtonVariant.DANGER;
  }

  private fill(): ResourceColor {
    return this.variant === HitaButtonVariant.DANGER ? $r('app.color.hita_error_fill') : HitaButton.fill(this.variant);
  }

  build() {
    if (this.disabled || !CompatibleSheetMaterial.isEnabled()) {
      HitaButton({ label: this.label, variant: this.variant, buttonHeight: this.buttonHeight,
        disabled: this.disabled, fitContent: this.fitContent, onTap: this.onTap })
    } else {
      // Inline controls share the row's native material host so they can keep their intrinsic width.
      if (this.fitContent) {
        this.capsule()
      } else {
        ImmersiveHeader({ barHeight: this.buttonHeight }) {
          this.capsule()
        }
      }
    }
  }

  // An overlay follows the measured button. It never participates in sizing a horizontal row.
  @Builder
  private glow() {
    Row()
      .width(this.lightWidth).height(this.buttonHeight)
      .radialGradient({ center: [this.lightX, this.lightY], radius: HitaDesign.buttonHeight,
        colors: [[Color.White, 0], [$r('app.color.hita_press_glow_edge'), 1]] })
      .opacity(this.intensity).borderRadius(this.buttonHeight / 2).clip(true)
      .accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private capsule() {
    Button(this.label, { type: ButtonType.Capsule })
      .width(this.fitContent ? undefined : '100%')
      .height(this.buttonHeight)
      .padding({ left: HitaDesign.spaceLg, right: HitaDesign.spaceLg })
      .fontSize(this.buttonHeight >= HitaDesign.buttonHeight ? HitaDesign.body : HitaDesign.caption)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.tinted() ? HitaColors.onPrimary :
        CompatibleMaterialModifier.foreground(HitaButton.foreground(this.variant)))
      .backgroundColor(this.fill())
      .attributeModifier(new CompatibleMaterialModifier(this.fill(), this.tinted(), true, this.fill(), false))
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
        this.lightWidth = Number(size.width);
      })
      .overlay(this.glow(), { align: Alignment.TopStart })
      .onTouch((event: TouchEvent) => this.track(event))
      .onDisAppear(() => {
        this.pointer = -1;
        this.intensity = 0;
      })
      .onClick(() => this.onTap())
  }
}
