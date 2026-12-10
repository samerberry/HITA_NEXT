import { HitaDesign } from '../../common/theme/HitaDesign';

@Component
export struct WidgetEventSurface {
  @Prop radius: number = HitaDesign.cardRadius;
  @Prop highlight: boolean = false;

  build() {
    Stack() {
      if (this.highlight) {
        Row().width('100%').height('100%')
          .linearGradient({ angle: 128, colors: [
            [$r('app.color.widget_glass_glint'), 0], [$r('app.color.widget_event_glass'), 0.44],
            [$r('app.color.widget_glass_tint'), 1]
          ] })
          .borderRadius(this.radius)
          .border({ width: HitaDesign.hairline, color: $r('app.color.widget_glass_edge') })
      } else {
        Row().width('100%').height('100%').borderRadius(this.radius)
          .backgroundColor($r('app.color.widget_event_glass'))
      }
    }.width('100%').height('100%').hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
  }
}
