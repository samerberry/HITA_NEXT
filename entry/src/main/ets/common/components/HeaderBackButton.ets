import { HitaDesign } from '../theme/HitaDesign';
import { HitaColors } from '../theme/HitaColors';
import { CompatibleMaterialModifier } from '../theme/CompatibleMaterialModifier';

export function homeButtonTransition(): TransitionEffect {
  return TransitionEffect.scale({ x: 0.72, y: 0.72, centerX: '0%' })
    .combine(TransitionEffect.translate({ x: -HitaDesign.spaceXs }))
    .combine(TransitionEffect.OPACITY);
}

@Component
export struct HeaderBackButton {
  @Prop accessibilityLabel: string = '返回';
  @Prop icon: Resource = $r('sys.symbol.chevron_left');
  onBack: () => void = () => {};

  build() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(this.icon)
        .fontSize(HitaDesign.iconMd)
        .fontWeight(FontWeight.Regular)
        .fontColor([CompatibleMaterialModifier.foreground(HitaColors.onSurface)]);
    }
    .width(44)
    .height(44)
    .padding(0)
    .flexShrink(0)
    .backgroundColor($r('app.color.hita_control'))
    .attributeModifier(new CompatibleMaterialModifier($r('app.color.hita_control')))
    .accessibilityText(this.accessibilityLabel)
    .onClick(() => {
      this.onBack();
    });
  }
}

@Component
export struct HeaderHomeButton {
  @Prop label: string = '回到主页';
  onHome: () => void = () => {};

  build() {
    HeaderBackButton({ icon: $r('sys.symbol.house'), accessibilityLabel: this.label, onBack: this.onHome })
  }
}
