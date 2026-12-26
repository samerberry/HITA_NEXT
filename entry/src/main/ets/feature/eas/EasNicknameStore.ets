import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { EasAvatarStore } from './EasAvatarStore';
import { EasSession } from './EasSession';

const FILE_NAME: string = '/eas-nicknames.json';

export class EasNicknameProfile {
  owner: string;
  nickname: string;

  constructor(owner: string, nickname: string = '') {
    this.owner = owner;
    this.nickname = nickname;
  }
}

export class EasNicknameStore {
  private static read(context: common.Context): EasNicknameProfile[] {
    const path = context.filesDir + FILE_NAME;
    if (!fileIo.accessSync(path)) return [];
    const items = JSON.parse(fileIo.readTextSync(path)) as EasNicknameProfile[];
    if (!Array.isArray(items) || items.some((item: EasNicknameProfile) =>
      !item || !item.owner || typeof item.owner !== 'string' || typeof item.nickname !== 'string')) {
      throw new Error('昵称设置读取失败');
    }
    return items.filter((item: EasNicknameProfile) => item.nickname.trim().length > 0)
      .map((item: EasNicknameProfile) => new EasNicknameProfile(item.owner, item.nickname.trim()));
  }

  static list(context: common.Context): EasNicknameProfile[] {
    try {
      return EasNicknameStore.read(context);
    } catch (_) {
      return [];
    }
  }

  static profile(items: EasNicknameProfile[], session?: EasSession): EasNicknameProfile {
    const owner = EasAvatarStore.owner(session);
    return items.find((item: EasNicknameProfile) => item.owner === owner) ?? new EasNicknameProfile(owner);
  }

  static displayOverride(items: EasNicknameProfile[], session?: EasSession): string {
    return session ? EasNicknameStore.profile(items, session).nickname : '';
  }

  static shareName(items: EasNicknameProfile[], session?: EasSession): string {
    return EasNicknameStore.displayOverride(items, session) || EasNicknameStore.academicName(session) || '同学';
  }

  // 昵称占位和分享都只使用有效的教务姓名，不用学号或登录账号代替。
  static academicName(session?: EasSession): string {
    if (!session || session.demoMode) return '';
    const name = (session.name ?? '').trim();
    if (!name || /^(?:null|undefined|[\d０-９\s]+)$/i.test(name) ||
      name.toLowerCase() === (session.stuId ?? '').trim().toLowerCase() ||
      name.toLowerCase() === (session.username ?? '').trim().toLowerCase()) return '';
    return name;
  }

  static save(context: common.Context, owner: string, nickname: string): EasNicknameProfile[] {
    const name = nickname.trim();
    if (!owner || Array.from(name).length > 40 || /[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(name)) {
      throw new Error('昵称无效');
    }
    const items = EasNicknameStore.read(context).filter((item: EasNicknameProfile) => item.owner !== owner);
    if (name) items.push(new EasNicknameProfile(owner, name));
    const path = context.filesDir + FILE_NAME;
    const temp = path + '.tmp';
    const data = new util.TextEncoder().encodeInto(JSON.stringify(items));
    try {
      const file = fileIo.openSync(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        if (fileIo.writeSync(file.fd, data.buffer) !== data.byteLength) throw new Error('昵称保存不完整');
      } finally {
        fileIo.closeSync(file);
      }
      fileIo.renameSync(temp, path);
      return items;
    } finally {
      try { if (fileIo.accessSync(temp)) fileIo.unlinkSync(temp); } catch (_) {}
    }
  }
}
