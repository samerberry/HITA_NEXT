import { asset } from '@kit.AssetStoreKit';
import { buffer, util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { HomeworkAuth, HomeworkFailure } from './HomeworkTypes';

// 网关可能携带多项 Cookie。按字节分段写入，最后才发布新连接的随机标识。
const PART_SIZE: number = 900;
const MAX_PARTS: number = 24;

export class HomeworkVault {
  private static key(binding: string, index: number): asset.AssetMap {
    const attributes: asset.AssetMap = new Map();
    attributes.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('hita.homework.v1.' + binding + '.' + index));
    return attributes;
  }

  static async save(binding: string, auth: HomeworkAuth): Promise<number> {
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(auth));
    const count = Math.ceil(bytes.length / PART_SIZE);
    if (count < 1 || count > MAX_PARTS) throw new HomeworkFailure('storage');
    let saved = 0;
    try {
      for (let i = 0; i < count; i++) {
        const data = HomeworkVault.key(binding, i);
        data.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
        data.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
        data.set(asset.Tag.SECRET, bytes.slice(i * PART_SIZE, (i + 1) * PART_SIZE));
        await asset.add(data);
        saved++;
      }
      return count;
    } catch (_) {
      await HomeworkVault.remove(binding, saved);
      throw new HomeworkFailure('storage');
    }
  }

  static async read(binding: string, count: number): Promise<HomeworkAuth> {
    if (!Number.isInteger(count) || count < 1 || count > MAX_PARTS) throw new HomeworkFailure('auth');
    const bytes = new Uint8Array(count * PART_SIZE);
    let length = 0;
    try {
      for (let i = 0; i < count; i++) {
        const params = HomeworkVault.key(binding, i);
        params.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
        const records = await asset.query(params);
        const part = records[0]?.get(asset.Tag.SECRET) as Uint8Array;
        if (!part || part.length === 0 || part.length > PART_SIZE) throw new HomeworkFailure('auth');
        bytes.set(part, length);
        length += part.length;
      }
      try {
        const auth = JSON.parse(buffer.from(bytes.slice(0, length)).toString('utf-8')) as HomeworkAuth;
        if (auth && typeof auth.accountId === 'string' && auth.accountId &&
          typeof auth.cookie === 'string' && auth.cookie && typeof auth.origin === 'string' && auth.origin &&
          typeof auth.platform === 'string' && Number.isFinite(auth.expiresAt)) return auth;
      } catch (_) {}
      throw new HomeworkFailure('auth');
    } catch (error) {
      if (error instanceof HomeworkFailure) throw error;
      throw new HomeworkFailure((error as BusinessError).code === 24000002 ? 'auth' : 'storage');
    }
  }

  static async remove(binding: string, count: number): Promise<void> {
    for (let i = 0; i < Math.min(count, MAX_PARTS); i++) {
      try {
        await asset.remove(HomeworkVault.key(binding, i));
      } catch (error) {
        if ((error as BusinessError).code !== 24000002) throw new HomeworkFailure('storage');
      }
    }
  }
}
