import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { CropWriter } from '../../common/util/PhotoCrop';
import { EasSession } from './EasSession';

export class EasAvatarStore {
  static owner(session?: EasSession): string {
    if (!session) return '';
    const id = session.stuId.trim();
    const suffix = session.demoMode ? 'demo' : id ? 'id-' + encodeURIComponent(id) :
      'session-' + session.sessionGeneration.toString();
    return session.campus.toString() + '-' + suffix;
  }

  static list(context: common.Context): string[] {
    const dir = context.filesDir + '/eas-avatars';
    if (!fileIo.accessSync(dir)) return [];
    return fileIo.listFileSync(dir).filter((name: string): boolean => name.endsWith('.png'))
      .sort().reverse().map((name: string): string => dir + '/' + name);
  }

  private static matches(path: string, owner: string): boolean {
    return owner.length > 0 && path.substring(path.lastIndexOf('/') + 1).startsWith(owner + '@');
  }

  static uri(paths: string[], session?: EasSession): string {
    const owner = EasAvatarStore.owner(session);
    const path = paths.find((item: string): boolean => EasAvatarStore.matches(item, owner));
    return path ? fileUri.getUriFromPath(path) : '';
  }

  static remove(context: common.Context, owner: string): void {
    for (const path of EasAvatarStore.list(context).reverse()) {
      if (EasAvatarStore.matches(path, owner)) fileIo.unlinkSync(path);
    }
  }

  static async pick(context: common.Context, owner: string, current: () => boolean,
    crop: CropWriter): Promise<boolean> {
    if (!owner || !current()) return false;
    const options = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = 1;
    const picked = await new photoAccessHelper.PhotoViewPicker().select(options);
    if (!picked.photoUris?.length || !current()) return false;
    const dir = context.filesDir + '/eas-avatars';
    if (!fileIo.accessSync(dir)) fileIo.mkdirSync(dir);
    const previous = EasAvatarStore.list(context).filter((path: string): boolean => EasAvatarStore.matches(path, owner));
    const target = dir + '/' + owner + '@' + Date.now().toString() + '.png';
    const temp = target + '.tmp';
    try {
      if (!await crop(picked.photoUris[0], temp)) return false;
      if (!current()) return false;
      fileIo.renameSync(temp, target);
      for (const path of previous) {
        if (path !== target) {
          try { fileIo.unlinkSync(path); } catch (_) { /* 下次替换或重置时重试 */ }
        }
      }
      return true;
    } finally {
      try { if (fileIo.accessSync(temp)) fileIo.unlinkSync(temp); } catch (_) {}
    }
  }
}
