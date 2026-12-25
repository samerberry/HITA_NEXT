import { asset } from '@kit.AssetStoreKit';
import { buffer, util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { EasCampus } from '../EasSession';

const CREDENTIAL_ALIAS_PREFIX: string = 'hita.eas.credentials.v1.';
const CREDENTIAL_VERSION: number = 1;
const ASSET_NOT_FOUND: number = 24000002;
const CREDENTIAL_SAVE_FAILED: string = '教务凭据保存失败';
const CREDENTIAL_READ_FAILED: string = '教务凭据读取失败';
const CREDENTIAL_CLEAR_FAILED: string = '教务凭据清除失败';

export class EasCredentials {
  studentId: string;
  password: string;
  totpSecret: string;

  constructor(studentId: string, password: string, totpSecret: string) {
    this.studentId = studentId;
    this.password = password;
    this.totpSecret = totpSecret;
  }
}

interface StoredEasCredentials {
  version: number;
  studentId: string;
  password: string;
  totpSecret: string;
}

function campusAlias(campus: EasCampus): string {
  if (campus !== EasCampus.SHENZHEN) {
    throw new Error('教务校区无效');
  }
  return CREDENTIAL_ALIAS_PREFIX + String(campus);
}

function baseAttributes(alias: string): asset.AssetMap {
  const attributes: asset.AssetMap = new Map();
  attributes.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto(alias));
  return attributes;
}

export class EasCredentialStore {
  private static operations: Map<EasCampus, Promise<void>> = new Map<EasCampus, Promise<void>>();

  private static enqueue(campus: EasCampus, operation: () => Promise<void>): Promise<void> {
    const previous: Promise<void> = EasCredentialStore.operations.get(campus) ?? Promise.resolve();
    const start: () => Promise<void> = (): Promise<void> => operation();
    const current: Promise<void> = previous.then(start, start);
    EasCredentialStore.operations.set(campus, current);
    const finish: () => void = (): void => {
      if (EasCredentialStore.operations.get(campus) === current) {
        EasCredentialStore.operations.delete(campus);
      }
    };
    current.then(finish, finish);
    return current;
  }

  private static async readStored(campus: EasCampus): Promise<StoredEasCredentials | undefined> {
    const query: asset.AssetMap = baseAttributes(campusAlias(campus));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    let records: Array<asset.AssetMap>;
    try {
      records = await asset.query(query);
    } catch (error) {
      if ((error as BusinessError).code === ASSET_NOT_FOUND) return undefined;
      throw error as Error;
    }
    if (!Array.isArray(records) || records.length !== 1) return undefined;
    const value = records[0].get(asset.Tag.SECRET);
    if (!value || typeof value === 'boolean' || typeof value === 'number') return undefined;
    let parsed: Object;
    try {
      const raw: string = buffer.from(value as Uint8Array).toString('utf-8');
      parsed = JSON.parse(raw) as Object;
    } catch (_) {
      return undefined;
    }
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined;
    const saved: StoredEasCredentials = parsed as StoredEasCredentials;
    if (saved.version !== CREDENTIAL_VERSION ||
      typeof saved.studentId !== 'string' || saved.studentId.trim().length === 0 ||
      typeof saved.password !== 'string' || saved.password.length === 0 ||
      typeof saved.totpSecret !== 'string') {
      return undefined;
    }
    return saved;
  }

  static async save(campus: EasCampus, credentials: EasCredentials): Promise<void> {
    try {
      if (!credentials ||
        typeof credentials.studentId !== 'string' || credentials.studentId.trim().length === 0 ||
        typeof credentials.password !== 'string' || credentials.password.length === 0 ||
        typeof credentials.totpSecret !== 'string') {
        throw new Error(CREDENTIAL_SAVE_FAILED);
      }
      const alias: string = campusAlias(campus);
      const snapshot: EasCredentials = new EasCredentials(
        credentials.studentId, credentials.password, credentials.totpSecret);
      await EasCredentialStore.enqueue(campus, async (): Promise<void> => {
        const attributes: asset.AssetMap = baseAttributes(alias);
        attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
        attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
        attributes.set(asset.Tag.WRAP_TYPE, asset.WrapType.NEVER);
        attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
        const stored: StoredEasCredentials = {
          version: CREDENTIAL_VERSION,
          studentId: snapshot.studentId,
          password: snapshot.password,
          totpSecret: snapshot.totpSecret
        };
        attributes.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(JSON.stringify(stored)));
        await asset.add(attributes);
      });
    } catch (_) {
      throw new Error(CREDENTIAL_SAVE_FAILED);
    }
  }

  static async load(campus: EasCampus, studentId: string): Promise<EasCredentials | undefined> {
    if (typeof studentId !== 'string' || studentId.trim().length === 0) return undefined;
    let result: EasCredentials | undefined = undefined;
    try {
      await EasCredentialStore.enqueue(campus, async (): Promise<void> => {
        const saved: StoredEasCredentials | undefined = await EasCredentialStore.readStored(campus);
        if (saved && saved.studentId === studentId) {
          result = new EasCredentials(saved.studentId, saved.password, saved.totpSecret);
        }
      });
    } catch (_) {
      throw new Error(CREDENTIAL_READ_FAILED);
    }
    return result;
  }

  static async clear(campus: EasCampus): Promise<void> {
    try {
      const alias: string = campusAlias(campus);
      await EasCredentialStore.enqueue(campus, async (): Promise<void> => {
        try {
          await asset.remove(baseAttributes(alias));
        } catch (error) {
          if ((error as BusinessError).code === ASSET_NOT_FOUND) return;
          throw error as Error;
        }
      });
    } catch (_) {
      throw new Error(CREDENTIAL_CLEAR_FAILED);
    }
  }
}
