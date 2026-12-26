import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { buffer, util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { EasSession } from '../EasSession';
import { DemoAccount } from '../demo/DemoAccount';
import { ClassroomBuilding } from './EmptyClassroomData';

// EmptyClassroomCache prunes anything other than room snapshots.
const STORE_NAME: string = 'hita_classroom_building_v1';

export class ClassroomBuildingPreference {
  private static pending: Promise<void> = Promise.resolve();

  private static scope(session: EasSession): string {
    const demo = DemoAccount.isSession(session);
    const account = demo ? '' : session.stuId.trim() || session.username.trim();
    if (!demo && !account) return '';
    return JSON.stringify([demo ? 'demo' : 'school', session.campus, session.getStudentType(), account]);
  }

  private static async key(scope: string): Promise<string | undefined> {
    try {
      if (canIUse('SystemCapability.Security.CryptoFramework.MessageDigest')) {
        const digest = cryptoFramework.createMd('SHA256');
        await digest.update({ data: new util.TextEncoder().encodeInto(scope) });
        const bytes = (await digest.digest()).data;
        if (bytes.length === 32) return buffer.from(bytes).toString('hex');
      }
    } catch (_) {
      // Never fall back to an unscoped key or the raw account identifier.
    }
    return undefined;
  }

  private static value(building: ClassroomBuilding): string {
    return JSON.stringify([building.area, building.id]);
  }

  static async load(context: common.Context, session: EasSession, buildings: ClassroomBuilding[]): Promise<number> {
    try {
      const scope = ClassroomBuildingPreference.scope(session);
      if (!scope || !buildings.length) return 0;
      await ClassroomBuildingPreference.pending;
      const key = await ClassroomBuildingPreference.key(scope);
      if (!key) return 0;
      const store = await preferences.getPreferences(context, { name: STORE_NAME });
      const saved = await store.get(key, '');
      if (typeof saved !== 'string' || !saved) return 0;
      const index = buildings.findIndex((item: ClassroomBuilding): boolean =>
        item.id.trim().length > 0 && ClassroomBuildingPreference.value(item) === saved);
      return Math.max(0, index);
    } catch (_) {
      return 0;
    }
  }

  static async save(context: common.Context, session: EasSession, building: ClassroomBuilding): Promise<void> {
    try {
      const scope = ClassroomBuildingPreference.scope(session);
      if (!scope || !building.id.trim()) return;
      const value = ClassroomBuildingPreference.value(building);
      // Capture the account and selection before yielding, then persist rapid taps in order.
      ClassroomBuildingPreference.pending = ClassroomBuildingPreference.pending.then(async (): Promise<void> => {
        const key = await ClassroomBuildingPreference.key(scope);
        if (!key) return;
        const store = await preferences.getPreferences(context, { name: STORE_NAME });
        await store.put(key, value);
        await store.flush();
      }).catch(() => {});
      await ClassroomBuildingPreference.pending;
    } catch (_) {
      // A missing identity or unavailable preference must not prevent a classroom query.
    }
  }
}
