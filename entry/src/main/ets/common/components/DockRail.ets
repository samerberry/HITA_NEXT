import { HitaDesign } from '../theme/HitaDesign';
import { CompatibleRailModifier } from '../theme/CompatibleRailModifier';
import { ImmersiveHeader } from './ImmersiveHeader';
import { DOCK_RAIL_THICKNESS, DOCK_WIDTH, DOCK_LEGACY_NAV_WIDTH, dockItemCenter } from '../util/DockHandedness';
import { AssistantDockItem } from '../../feature/assistant/AssistantDockItem';

const RAIL_PADDING: number = 4;
/** Room around the capsule inside its host for the material shadow and press deformation. */
const RAIL_OVERFLOW: number = 16;

/** Tablet / tri-fold navigation: the dock capsule stood upright on one screen edge. */
@Component
export struct DockRail {
  @Prop selectedIndex: number = 0;
  @Prop darkMode: boolean = false;
  @Prop assistant: boolean = true;
  @Prop assistantExitX: number = 0;
  onSelect: (index: number) => void = () => {};
  onRailTouch: (event: TouchEvent) => void = () => {};
  onRailAreaChanged: (area: Area) => void = () => {};

  private glyphColor(index: number): ResourceColor {
    return this.selectedIndex === index ? $r('sys.color.ohos_id_color_text_primary') :
      $r('sys.color.ohos_id_color_text_secondary');
  }

  @Builder
  item(icon: Resource, label: string, index: number) {
    Column({ space: HitaDesign.dockIconLabelGap }) {
      SymbolGlyph(icon)
        .fontSize(HitaDesign.iconMd)
        .fontColor([this.glyphColor(index)])
      Text(label)
        .fontSize(HitaDesign.dockLabel)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.glyphColor(index))
        .maxLines(1)
    }
    .width('100%')
    .height(DOCK_RAIL_THICKNESS)
    .justifyContent(FlexAlign.Center)
    .borderRadius(24)
    .accessibilityText(label)
    .accessibilitySelected(this.selectedIndex === index)
    .onClick(() => this.onSelect(index))
  }

  @Builder
  items() {
    this.item($r('sys.symbol.calendar'), '今日', 0)
    this.item($r('sys.symbol.doc_plaintext'), '时间表', 1)
    this.item($r('sys.symbol.more'), '更多', 2)
  }

  @Builder
  capsule() {
    Stack({ alignContent: Alignment.Top }) {
      Column({ space: HitaDesign.spaceSm }) {
        this.items();
      }
      .width(DOCK_RAIL_THICKNESS)
      .height(dockItemCenter(2, RAIL_PADDING) - dockItemCenter(0, RAIL_PADDING) + DOCK_RAIL_THICKNESS)
      .position({ x: 0, y: dockItemCenter(0, RAIL_PADDING) - DOCK_RAIL_THICKNESS / 2 })
      .borderRadius(DOCK_RAIL_THICKNESS / 2)
      .attributeModifier(new CompatibleRailModifier(this.darkMode));
      if (this.assistant) {
        Stack() {
          AssistantDockItem({ glyphTint: this.glyphColor(-1) }).height(HitaDesign.buttonHeight);
        }
        .width(DOCK_RAIL_THICKNESS)
        .height(DOCK_RAIL_THICKNESS)
        .position({ x: 0, y: dockItemCenter(3, RAIL_PADDING) - DOCK_RAIL_THICKNESS / 2 })
        .borderRadius(DOCK_RAIL_THICKNESS / 2)
        .attributeModifier(new CompatibleRailModifier(this.darkMode))
        .transition(TransitionEffect.translate({ x: this.assistantExitX }));
      }
    }
    .width(DOCK_RAIL_THICKNESS)
    .height(this.assistant ? DOCK_WIDTH : DOCK_LEGACY_NAV_WIDTH)
    .onAreaChange((_old: Area, area: Area) => this.onRailAreaChanged(area))
    .onTouch((event: TouchEvent) => this.onRailTouch(event))
  }

  /**
   * API 26 renders an ordinary component's systemMaterial only inside a Navigation title bar or a
   * horizontal Tabs bottom bar, so the upright capsule is hosted in a native title region, enlarged
   * on every side for the shadow while the rail keeps its own layout bounds.
   */
  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        ImmersiveHeader({ barHeight: DOCK_WIDTH + RAIL_OVERFLOW * 2 }) {
          Column() {
            this.capsule();
          }
          .width('100%')
          .height(DOCK_WIDTH + RAIL_OVERFLOW * 2)
          .padding(RAIL_OVERFLOW)
          .clip(false)
          .hitTestBehavior(HitTestMode.Transparent)
        }
      }
      .width(DOCK_RAIL_THICKNESS + RAIL_OVERFLOW * 2)
      .height(DOCK_WIDTH + RAIL_OVERFLOW * 2)
      .position({ x: -RAIL_OVERFLOW, y: -RAIL_OVERFLOW })
      .clip(false)
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width(DOCK_RAIL_THICKNESS)
    .height(this.assistant ? DOCK_WIDTH : DOCK_LEGACY_NAV_WIDTH)
    .clip(false)
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
