import { HitaDesign } from '../../common/theme/HitaDesign';
import { HitaColors } from '../../common/theme/HitaColors';

@Component
export struct LibraryShortcut {
  @Prop label: string = '';
  @Require @Prop icon: Resource;
  onTap: () => void = () => {};

  build() {
    Column({ space: HitaDesign.spaceXs }) {
      Stack() {
        SymbolGlyph(this.icon).fontSize(HitaDesign.iconMd).fontColor([$r('app.color.library_accent')]);
      }
      .width(HitaDesign.listIconSize)
      .height(HitaDesign.listIconSize)
      .borderRadius(HitaDesign.radiusMd)
      .backgroundColor($r('app.color.library_accent_soft'))
      .alignContent(Alignment.Center);
      Text(this.label).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .height(HitaDesign.libraryTileHeight)
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.hita_surface'))
    .borderRadius(HitaDesign.cardRadius)
    .onClick(() => this.onTap());
  }
}

@Component
export struct LibraryBanner {
  @Require @Prop photo: Resource;
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop detail: string = '';
  @Prop showLink: boolean = false;
  onTap: () => void = () => {};

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Image(this.photo)
        .width('100%')
        .height(HitaDesign.libraryHeroHeight)
        .objectFit(ImageFit.Cover);
      Column({ space: HitaDesign.space2xs }) {
        Text(this.title)
          .fontSize(HitaDesign.section).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
        Text(this.subtitle)
          .fontSize(HitaDesign.label).fontWeight(FontWeight.Medium).fontColor(Color.White)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
        Row({ space: HitaDesign.space2xs }) {
          Text(this.detail)
            .fontSize(HitaDesign.caption).fontColor(Color.White);
          if (this.showLink) {
            SymbolGlyph($r('sys.symbol.arrow_up_right'))
              .fontSize(HitaDesign.iconXs).fontColor([Color.White]);
          }
        }
        .alignItems(VerticalAlign.Center);
      }
      .width('100%')
      .padding(HitaDesign.inset)
      .linearGradient({
        angle: 180,
        colors: [[Color.Transparent, 0.0], [$r('app.color.library_hero_scrim'), 1.0]]
      });
    }
    .width('100%')
    .height(HitaDesign.libraryHeroHeight)
    .borderRadius(HitaDesign.cardRadius)
    .clip(true)
    .onClick(() => {
      if (this.showLink) this.onTap();
    });
  }
}
