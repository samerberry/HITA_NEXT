import { image } from '@kit.ImageKit';
import { HitaButton, HitaButtonVariant } from './HitaButton';
import { HitaDesign } from '../theme/HitaDesign';
import { HitaColors } from '../theme/HitaColors';
import { CropBox } from '../util/PhotoCrop';

@CustomDialog
export struct PhotoCropDialog {
  controller: CustomDialogController;
  dismissCrop: () => void = () => {};
  preview: image.PixelMap | undefined = undefined;
  aspect: number = 1;
  frame: number = 1;
  avatar: boolean = true;
  maskDepth: number = 0;
  finish: (box?: CropBox) => void = () => {};
  @State private widthVp: number = 0;
  @State private zoom: number = 1;
  @State private box: CropBox = new CropBox(0, 0, 1, 1);
  private startBox: CropBox = this.box;
  private startZoom: number = 1;
  private result: CropBox | undefined = undefined;

  aboutToAppear(): void {
    this.reset();
  }

  aboutToDisappear(): void {
    this.finish(this.result);
  }

  private reset(): void {
    this.zoom = 1;
    this.box = CropBox.fit(this.aspect, this.frame, 1, 0.5, 0.5);
  }

  private magnify(value: number, base: CropBox): void {
    this.zoom = Math.min(6, Math.max(1, value));
    this.box = CropBox.fit(this.aspect, this.frame, this.zoom, base.x + base.width / 2, base.y + base.height / 2);
  }

  private move(event: GestureEvent): void {
    const b = this.startBox;
    if (this.widthVp <= 0) return;
    this.box = CropBox.fit(this.aspect, this.frame, this.zoom,
      b.x + b.width * (0.5 - event.offsetX / this.widthVp),
      b.y + b.height * (0.5 - event.offsetY * this.frame / this.widthVp));
  }

  @Builder
  viewport() {
    Stack() {
      Image(this.preview)
        .width('100%').height('100%').objectFit(ImageFit.Fill).draggable(false)
        .scale({ x: 1 / this.box.width, y: 1 / this.box.height })
        .offset({ x: this.widthVp * ((0.5 - this.box.x) / this.box.width - 0.5),
          y: this.widthVp / this.frame * ((0.5 - this.box.y) / this.box.height - 0.5) })
        .hitTestBehavior(HitTestMode.None)
      if (!this.avatar && this.maskDepth > 0) {
        Row().width('100%').height('100%').backgroundColor(Color.Black).opacity(this.maskDepth / 100)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .id('photo-crop-frame')
    .width(this.widthVp).height(this.widthVp / this.frame)
    .backgroundColor(this.avatar ? HitaColors.primaryFill : $r('app.color.hita_surface_soft'))
    .borderRadius(this.avatar ? this.widthVp / 2 : HitaDesign.radiusSm).clip(true)
    .gesture(GestureGroup(GestureMode.Exclusive,
      PinchGesture()
        .onActionStart(() => {
          this.startZoom = this.zoom;
          this.startBox = this.box;
        })
        .onActionUpdate((event: GestureEvent) => this.magnify(this.startZoom * event.scale, this.startBox)),
      PanGesture({ fingers: 1, direction: PanDirection.All })
        .onActionStart(() => { this.startBox = this.box; })
        .onActionUpdate((event: GestureEvent) => this.move(event))
    ))
  }

  build() {
    Column({ space: HitaDesign.spaceSm }) {
      Row() {
        Text(this.avatar ? '裁切头像' : '裁切时间表背景')
          .fontSize(HitaDesign.section).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
          .layoutWeight(1)
        HitaButton({ label: '重置', fitContent: true, variant: HitaButtonVariant.SECONDARY,
          buttonHeight: HitaDesign.minTouchTarget, onTap: () => this.reset() })
      }.width('100%')
      Stack() {
        if (this.widthVp > 0) {
          this.viewport()
        }
      }.width('100%').layoutWeight(1)
      .onAreaChange((_old: Area, area: Area) => {
        this.widthVp = Math.min(Number(area.width), Number(area.height) * this.frame);
      })
      Text('拖动调整位置，双指缩放')
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Row({ space: HitaDesign.spaceXs }) {
        Slider({ value: this.zoom, min: 1, max: 6, step: 0.01 })
          .layoutWeight(1).selectedColor(HitaColors.primaryFill).accessibilityText('图片缩放')
          .onChange((value: number) => this.magnify(value, this.box))
        Text(Math.round(this.zoom * 100).toString() + '%')
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
      }.width('100%')
      Row({ space: HitaDesign.spaceSm }) {
        HitaButton({ label: '取消', variant: HitaButtonVariant.NEUTRAL, onTap: (): void => { this.dismissCrop(); } })
          .width(0).layoutWeight(1)
        HitaButton({ label: '使用图片', disabled: this.widthVp <= 0, onTap: (): void => {
          this.result = this.box;
          this.dismissCrop();
        } }).width(0).layoutWeight(1)
      }.width('100%')
    }.width('92%').height('88%').constraintSize({ maxWidth: 520, maxHeight: this.avatar ? 576 : 720 })
    .padding(HitaDesign.spaceMd).backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
  }
}
