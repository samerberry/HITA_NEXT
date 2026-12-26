import { image } from '@kit.ImageKit';

export class ImageOrientation {
  /** EXIF Orientation 可能是数字或文本描述（如 "Right-top"），统一为 1–8。 */
  static orientationCode(raw: string): number {
    const text = (raw ?? '').trim().toLowerCase().replace(/[\s_]/g, '-');
    const numeric = Number(text);
    if (Number.isInteger(numeric) && numeric >= 1 && numeric <= 8) {
      return numeric;
    }
    const names: string[] = ['top-left', 'top-right', 'bottom-right', 'bottom-left',
      'left-top', 'right-top', 'right-bottom', 'left-bottom'];
    const index = names.indexOf(text);
    return index >= 0 ? index + 1 : 1;
  }

  static async orientation(source: image.ImageSource): Promise<number> {
    try {
      return ImageOrientation.orientationCode(await source.getImageProperty(image.PropertyKey.ORIENTATION));
    } catch (_) {
      // PNG、WebP 或没有 EXIF 的图片按原方向处理。
      return 1;
    }
  }

  /** 解码结果保持原始像素方向，这里按 EXIF 转正，保证预览、草稿和卡片一致。 */
  static async applyOrientation(pixels: image.PixelMap, code: number): Promise<void> {
    if (code === 2) {
      await pixels.flip(true, false);
    } else if (code === 3) {
      await pixels.rotate(180);
    } else if (code === 4) {
      await pixels.flip(false, true);
    } else if (code === 5) {
      await pixels.rotate(90);
      await pixels.flip(true, false);
    } else if (code === 6) {
      await pixels.rotate(90);
    } else if (code === 7) {
      await pixels.rotate(270);
      await pixels.flip(true, false);
    } else if (code === 8) {
      await pixels.rotate(270);
    }
  }
}
