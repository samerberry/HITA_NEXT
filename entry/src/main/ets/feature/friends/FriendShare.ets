import { common } from '@kit.AbilityKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { buffer } from '@kit.ArkTS';
import { fileIo, picker } from '@kit.CoreFileKit';
import { harmonyShare, systemShare } from '@kit.ShareKit';

const TOKEN_LIMIT: number = 65536;

function isShareToken(value: string): boolean {
  return value.length <= TOKEN_LIMIT && /^HITA1:[A-Za-z0-9_-]+$/.test(value);
}

// Share Kit 跨设备接收文本时由系统保存为 .txt，发送端无需创建文件或读取剪贴板。
function tokenData(token: string): systemShare.SharedData {
  return new systemShare.SharedData({
    utd: uniformTypeDescriptor.UniformDataType.TEXT,
    content: token,
    title: 'HITA 课表口令',
    description: '在好友课表中导入口令，查看共同空闲时间'
  });
}

export class FriendShare {
  /** 普通文本邀请仅包含单次起止时间和地点，不附带好友课表口令。 */
  static async invite(context: common.UIAbilityContext, text: string): Promise<boolean> {
    if (!canIUse('SystemCapability.Collaboration.SystemShare')) return false;
    try {
      const data = new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.TEXT, content: text, title: '一起自习'
      });
      await new systemShare.ShareController(data).show(context, { selectionMode: systemShare.SelectionMode.SINGLE });
      return true;
    } catch (_) { return false; }
  }

  private registry?: harmonyShare.SendCapabilityRegistry;
  private callback?: (target: harmonyShare.SharableTarget) => void;
  private token: string = '';

  static async show(context: common.UIAbilityContext, token: string): Promise<boolean> {
    if (!isShareToken(token) || !canIUse('SystemCapability.Collaboration.SystemShare')) return false;
    try {
      const panel = new systemShare.ShareController(tokenData(token));
      await panel.show(context, { selectionMode: systemShare.SelectionMode.SINGLE });
      return true;
    } catch (_) {
      return false;
    }
  }

  // 仅在用户主动打开的分享预览中注册，关闭或退出前台时由页面调用 disable。
  enable(context: common.UIAbilityContext, token: string, onError: () => void): boolean {
    this.disable();
    if (!isShareToken(token) || !canIUse('SystemCapability.Collaboration.HarmonyShare')) return false;
    try {
      const windowId = context.windowStage.getMainWindowSync().getWindowProperties().id;
      const registry: harmonyShare.SendCapabilityRegistry = { windowId: windowId };
      const callback = (target: harmonyShare.SharableTarget): void => {
        if (this.registry !== registry || !this.token) {
          void FriendShare.reject(target);
          return;
        }
        void this.send(target, registry, onError);
      };
      this.registry = registry;
      this.callback = callback;
      this.token = token;
      harmonyShare.on('knockShare', registry, callback);
      return true;
    } catch (_) {
      this.disable();
      return false;
    }
  }

  private static async reject(target: harmonyShare.SharableTarget): Promise<void> {
    try { await target.reject(harmonyShare.SharableErrorCode.NO_CONTENT_ERROR); } catch (_) {}
  }

  private async send(target: harmonyShare.SharableTarget, registry: harmonyShare.SendCapabilityRegistry,
    onError: () => void): Promise<void> {
    try {
      await target.share(tokenData(this.token));
    } catch (_) {
      if (this.registry === registry) onError();
    }
  }

  disable(): void {
    const registry = this.registry;
    const callback = this.callback;
    // 先使旧回调失效，防止更换分享范围时把新口令交给上一次触碰。
    this.registry = undefined;
    this.callback = undefined;
    this.token = '';
    if (registry && callback) {
      try { harmonyShare.off('knockShare', registry, callback); } catch (_) {}
    }
  }

  static async pickToken(context: common.UIAbilityContext): Promise<string> {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['课表口令(.txt)|.txt'];
    const uris = await new picker.DocumentViewPicker(context).select(options);
    if (!uris || !uris.length) return '';
    return FriendShare.readToken(uris[0]);
  }

  static async readToken(uri: string): Promise<string> {
    const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const stat = await fileIo.stat(file.fd);
      // 允许 UTF-8 BOM 和换行，分配内存前先拒绝空文件、目录和过大文件。
      if (!stat.isFile() || stat.size < 1 || stat.size > TOKEN_LIMIT + 8) throw new Error('口令文件大小无效');
      const bytes = new ArrayBuffer(stat.size);
      if (await fileIo.read(file.fd, bytes) !== stat.size) throw new Error('未能完整读取口令');
      const token = buffer.from(bytes).toString('utf-8').trim();
      if (!isShareToken(token)) throw new Error('文件中未找到有效的 HITA 课表口令');
      return token;
    } finally {
      await fileIo.close(file);
    }
  }
}
