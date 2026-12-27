import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { EasSubjectType } from '../../common/model/timetable/TimetableModels';
import { CREDIT_TYPES } from './LocalCreditData';
import { PlanClaim } from './WeihaiStudyPlan';

export class CreditGoalStore {
  private store: preferences.Preferences | undefined = undefined;

  async init(context: common.Context): Promise<void> {
    this.store = await preferences.getPreferences(context, { name: 'hita_credit_goals' });
  }

  async load(): Promise<Map<string, number>> {
    const goals = new Map<string, number>();
    if (this.store === undefined) throw new Error('学分目标读取失败');
    for (const type of CREDIT_TYPES) {
      const value = Number(await this.store.get(type, 0));
      if (Number.isFinite(value) && value > 0) goals.set(type, value);
    }
    return goals;
  }

  async planTarget(key: string): Promise<number> {
    if (!this.store || !key) return 0;
    const value = Number(await this.store.get('wh-plan:' + key, 0));
    return Number.isFinite(value) && value > 0 && value <= 1000 ? value : 0;
  }

  async savePlanTarget(key: string, value: number): Promise<void> {
    if (!this.store || !key || !Number.isFinite(value) || value < 0 || value > 1000) throw new Error('学分目标无效');
    if (value > 0) await this.store.put('wh-plan:' + key, value);
    else await this.store.delete('wh-plan:' + key);
    await this.store.flush();
  }

  static claimKey(account: string, profile: string): string {
    if (!account || !profile || account === 'demo' || account === 'local') return '';
    return 'wh-claims:1:' + account + ':' + profile;
  }

  async loadClaims(key: string): Promise<PlanClaim[]> {
    if (!this.store || !key) throw new Error('无法读取课程关联');
    const raw = await this.store.get(key, '[]');
    if (typeof raw !== 'string') throw new Error('课程关联格式异常');
    const claims = JSON.parse(raw) as PlanClaim[];
    if (!Array.isArray(claims) || claims.some((item: PlanClaim) =>
      !item || typeof item.source !== 'string' || typeof item.target !== 'string')) throw new Error('课程关联格式异常');
    return claims;
  }

  async saveClaims(key: string, claims: PlanClaim[]): Promise<void> {
    if (!this.store || !key) throw new Error('无法保存课程关联');
    if (claims.length) await this.store.put(key, JSON.stringify(claims));
    else await this.store.delete(key);
    await this.store.flush();
  }

  async save(type: EasSubjectType, credits: number): Promise<void> {
    if (this.store === undefined || CREDIT_TYPES.indexOf(type) < 0 ||
      !Number.isFinite(credits) || credits < 0 || credits > 1000) {
      throw new Error('请输入 0 到 1000 之间的学分');
    }
    if (credits === 0) await this.store.delete(type);
    else await this.store.put(type, credits);
    await this.store.flush();
  }
}
