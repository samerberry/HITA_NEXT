import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { ImageOrientation } from './ImageOrientation';

export type CropWriter = (uri: string, path: string) => Promise<boolean>;

// Coordinates are fractions of the upright photo, independent of preview resolution.
export class CropBox {
  x: number;
  y: number;
  width: number;
  height: number;

  constructor(x: number, y: number, width: number, height: number) {
    this.x = x;
    this.y = y;
    this.width = width;
    this.height = height;
  }

  static fit(aspect: number, frame: number, zoom: number, cx: number, cy: number): CropBox {
    const w = Math.min(1, frame / aspect) / zoom;
    const h = Math.min(1, aspect / frame) / zoom;
    return new CropBox(Math.max(0, Math.min(1 - w, cx - w / 2)),
      Math.max(0, Math.min(1 - h, cy - h / 2)), w, h);
  }

  // Map the visible selection back to the encoded image before doing a full-quality decode.
  region(code: number, width: number, height: number): image.Region {
    const swap = code >= 5;
    const left = swap ? this.y : this.x;
    const top = swap ? this.x : this.y;
    const w = Math.max(1, Math.round(width * (swap ? this.height : this.width)));
    const h = Math.max(1, Math.round(height * (swap ? this.width : this.height)));
    const x = Math.max(0, Math.min(width - w, Math.round(width * left)));
    const y = Math.max(0, Math.min(height - h, Math.round(height * top)));
    return {
      x: [2, 3, 7, 8].includes(code) ? width - w - x : x,
      y: [3, 4, 6, 7].includes(code) ? height - h - y : y,
      size: { width: w, height: h }
    };
  }
}

type ChooseCrop = (preview: image.PixelMap, aspect: number) => Promise<CropBox | undefined>;

export class PhotoCrop {
  private static bounded(size: image.Size, limit: number): image.Size {
    const scale = Math.min(1, limit / Math.max(size.width, size.height));
    return { width: Math.max(1, Math.round(size.width * scale)),
      height: Math.max(1, Math.round(size.height * scale)) };
  }

  static async write(uri: string, path: string, avatar: boolean, choose: ChooseCrop): Promise<boolean> {
    const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    let source: image.ImageSource | undefined = undefined;
    let preview: image.PixelMap | undefined = undefined;
    let pixels: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      source = image.createImageSource(file.fd);
      const size = (await source.getImageInfo()).size;
      if (Math.min(size.width, size.height) < 1) throw new Error('图片尺寸无效');
      const code = await ImageOrientation.orientation(source);
      preview = await source.createPixelMap({ editable: true, desiredSize: PhotoCrop.bounded(size, 1440),
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
      await ImageOrientation.applyOrientation(preview, code);
      const box = await choose(preview, code >= 5 ? size.height / size.width : size.width / size.height);
      if (!box) return false;
      const region = box.region(code, size.width, size.height);
      pixels = await source.createPixelMap({
        editable: true, desiredRegion: region, desiredSize: PhotoCrop.bounded(region.size, avatar ? 320 : 2880),
        cropAndScaleStrategy: image.CropAndScaleStrategy.CROP_FIRST,
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      });
      await ImageOrientation.applyOrientation(pixels, code);
      packer = image.createImagePacker();
      const out = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        await packer.packToFile(pixels, out.fd, { format: avatar ? 'image/png' : 'image/webp', quality: avatar ? 100 : 94 });
      } finally { await fileIo.close(out); }
      return true;
    } finally {
      try { if (packer) await packer.release(); } finally {
        try { if (pixels) await pixels.release(); } finally {
          try { if (preview) await preview.release(); } finally {
            try { if (source) await source.release(); } finally { await fileIo.close(file); }
          }
        }
      }
    }
  }
}
