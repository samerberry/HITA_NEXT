import { bundleManager } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { textRecognition } from '@kit.CoreVisionKit';
import { ImageOrientation } from '../../common/util/ImageOrientation';

const SHARE_MAX_BYTES: number = 20 * 1024 * 1024;
const SHARE_MAX_PIXELS: number = 64000000;
class PhotoInputError extends Error {}

/** 只读取本次分享或选择的一张图片。识别后释放资源，不保存图片或识别历史。 */
export class TaskPhotoReader {
  private static reading: boolean = false;
  private static sharedRead?: Promise<string>;

  static async pick(): Promise<string> {
    return TaskPhotoReader.recognize();
  }

  static async readShared(uri: string): Promise<string> {
    // 预览可以提前关闭，下一张分享需等上一次 OCR 释放图片和识别器。
    while (TaskPhotoReader.sharedRead) {
      try { await TaskPhotoReader.sharedRead; } catch (_) {}
    }
    const current = TaskPhotoReader.recognize(uri);
    TaskPhotoReader.sharedRead = current;
    try {
      return await current;
    } finally {
      TaskPhotoReader.sharedRead = undefined;
    }
  }

  // 共享 URI 必须有明确的外部文件提供者。保留原 URI 交给系统校验临时读取授权。
  private static async validShareUri(uri: string): Promise<boolean> {
    if (!uri || uri.length > 4096 || /[?#\\\x00-\x1f\x7f]/.test(uri)) return false;
    const parts = /^file:\/\/([a-zA-Z0-9_][a-zA-Z0-9_.-]*)\/(.+)$/.exec(uri);
    if (!parts || parts[1].endsWith('.')) return false;
    const provider = parts[1].toLowerCase();
    if (provider === 'localhost' || /^[\d.]+$/.test(provider)) return false;
    const path = decodeURIComponent(parts[2]);
    if (path.startsWith('/') || /[\\\x00-\x1f\x7f]|%[0-9a-fA-F]{2}/.test(path) ||
      path.split('/').some(part => part === '..' || part === '.')) return false;
    const app = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    return !!app.name && provider !== app.name.toLowerCase();
  }

  private static async recognize(sharedUri?: string): Promise<string> {
    if (TaskPhotoReader.reading) throw new Error('请等待上一次识别完成');
    TaskPhotoReader.reading = true;
    try {
      let uri: string;
      if (sharedUri !== undefined) {
        if (!await TaskPhotoReader.validShareUri(sharedUri)) throw new PhotoInputError('图片地址无效，请从相册重新分享');
        uri = sharedUri;
      } else {
        const options = new photoAccessHelper.PhotoSelectOptions();
        options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
        options.maxSelectNumber = 1;
        const selected = await new photoAccessHelper.PhotoViewPicker().select(options);
        if (!selected.photoUris?.[0]) return '';
        uri = selected.photoUris[0];
      }
      const text = await TaskPhotoReader.read(uri, sharedUri !== undefined);
      if (!text) throw new PhotoInputError('未识别到文字，请换一张清晰的图片');
      return text;
    } catch (error) {
      if (error instanceof PhotoInputError) throw error;
      throw new Error('无法读取图片，请重试或粘贴文字');
    } finally {
      TaskPhotoReader.reading = false;
    }
  }

  private static async read(uri: string, shared: boolean): Promise<string> {
    let file: fileIo.File | undefined;
    let source: image.ImageSource | undefined;
    let pixels: image.PixelMap | undefined;
    let initialized = false;
    try {
      file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
      if (shared) {
        const stat = await fileIo.stat(file.fd);
        if (!stat.isFile() || !Number.isSafeInteger(stat.size) || stat.size < 1) throw new PhotoInputError('图片文件无效');
        if (stat.size > SHARE_MAX_BYTES) throw new PhotoInputError('图片超过 20 MB，请压缩或裁切后分享');
      }
      source = image.createImageSource(file.fd);
      const size = (await source.getImageInfo()).size;
      if (!Number.isSafeInteger(size.width) || !Number.isSafeInteger(size.height) || size.width <= 0 || size.height <= 0) {
        throw new PhotoInputError('图片尺寸无效');
      }
      if (shared && size.width * size.height > SHARE_MAX_PIXELS) throw new PhotoInputError('图片尺寸过大，请裁切后分享');
      const scale = Math.min(1, 3200 / Math.max(size.width, size.height));
      const orientation = await ImageOrientation.orientation(source);
      pixels = await source.createPixelMap({ editable: true, desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredSize: { width: Math.max(1, Math.round(size.width * scale)), height: Math.max(1, Math.round(size.height * scale)) } });
      await ImageOrientation.applyOrientation(pixels, orientation);
      initialized = await textRecognition.init();
      if (!initialized) throw new PhotoInputError('当前设备文字识别不可用，请粘贴文字');
      const result = await textRecognition.recognizeText({ pixelMap: pixels }, { isDirectionDetectionSupported: true });
      return result.value.trim();
    } catch (error) {
      if (error instanceof PhotoInputError) throw error;
      throw new PhotoInputError('图片识别失败，请换一张图片或粘贴文字');
    } finally {
      try { if (initialized) await textRecognition.release(); } catch (_) {}
      try { if (pixels) await pixels.release(); } catch (_) {}
      try { if (source) await source.release(); } catch (_) {}
      try { if (file) await fileIo.close(file); } catch (_) {}
    }
  }
}
