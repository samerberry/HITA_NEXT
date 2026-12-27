import { fileIo } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { textRecognition } from '@kit.CoreVisionKit';
import { ImageOrientation } from '../../common/util/ImageOrientation';

/** 仅解码系统选择器返回的这一张图片。识别后立即释放资源，不保存图片或识别历史。 */
export class TaskPhotoReader {
  private static reading: boolean = false;

  static async pick(): Promise<string> {
    if (TaskPhotoReader.reading) throw new Error('请等待上一次识别完成');
    TaskPhotoReader.reading = true;
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const selected = await new photoAccessHelper.PhotoViewPicker().select(options);
      const uri = selected.photoUris?.[0];
      if (!uri) return '';
      const text = await TaskPhotoReader.read(uri);
      if (!text) throw new Error('未识别到文字，请换一张清晰的图片');
      return text;
    } catch (error) {
      if (error instanceof Error && /[\u4e00-\u9fff]/.test(error.message)) throw error;
      throw new Error('无法读取图片，请重试或粘贴文字');
    } finally {
      TaskPhotoReader.reading = false;
    }
  }

  private static async read(uri: string): Promise<string> {
    let file: fileIo.File | undefined;
    let source: image.ImageSource | undefined;
    let pixels: image.PixelMap | undefined;
    let initialized = false;
    try {
      file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(file.fd);
      const size = (await source.getImageInfo()).size;
      if (size.width <= 0 || size.height <= 0) throw new Error('图片尺寸无效');
      const scale = Math.min(1, 3200 / Math.max(size.width, size.height));
      const orientation = await ImageOrientation.orientation(source);
      pixels = await source.createPixelMap({ editable: true, desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredSize: { width: Math.max(1, Math.round(size.width * scale)), height: Math.max(1, Math.round(size.height * scale)) } });
      await ImageOrientation.applyOrientation(pixels, orientation);
      initialized = await textRecognition.init();
      if (!initialized) throw new Error('当前设备文字识别不可用，请粘贴文字');
      const result = await textRecognition.recognizeText({ pixelMap: pixels }, { isDirectionDetectionSupported: true });
      return result.value.trim();
    } catch (error) {
      if (error instanceof Error && /[\u4e00-\u9fff]/.test(error.message)) throw error;
      throw new Error('图片识别失败，请换一张图片或粘贴文字');
    } finally {
      try { if (initialized) await textRecognition.release(); } catch (_) {}
      try { if (pixels) await pixels.release(); } catch (_) {}
      try { if (source) await source.release(); } catch (_) {}
      try { if (file) await fileIo.close(file); } catch (_) {}
    }
  }
}
