import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { TimetableHistoryAccount } from '../../timetable/data/TimetableHistoryAccount';
import { EasCampus, EasSession } from '../EasSession';
import { EasTermItem } from '../model/EasModels';
import { PLAN_LABELS, planCourseCopy, planCourseValid } from './ShenzhenCoursePlan';
import { ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

const PLAN_FIELDS: string[] = ['key', 'name', 'code', 'section', 'teacher', 'credits', 'lines',
  'categoryName', 'selectionModeName', 'natureName'];

/** 独立的本机试排区。每个方案独立写入，清空方案与从未试排可区分。 */
export class ShenzhenPlanStore {
  private store: preferences.Preferences | undefined = undefined;
  private prefix: string = '';

  async init(context: common.Context, session: EasSession, term: EasTermItem): Promise<void> {
    this.prefix = '';
    this.store = undefined;
    if (session.demoMode || session.campus !== EasCampus.SHENZHEN || !term.yearCode || !term.termCode) return;
    try {
      const account = await TimetableHistoryAccount.key(session);
      if (!account) return;
      this.prefix = [account, session.getStudentType(), term.yearCode, term.termCode].join(':');
      this.store = await preferences.getPreferences(context, { name: 'hita_shenzhen_simulation_v1' });
    } catch (_) {
      this.prefix = '';
    }
  }

  ready(): boolean {
    return !!this.store && !!this.prefix;
  }

  async read(index: number): Promise<ShenzhenSelectedCourse[] | undefined> {
    if (!this.store || !this.prefix || !PLAN_LABELS[index]) return undefined;
    let raw: preferences.ValueType;
    try {
      raw = await this.store.get(this.prefix + '-' + index.toString(), '');
    } catch (_) {
      throw new Error('本地方案读取失败');
    }
    if (typeof raw === 'string' && !raw) return undefined;
    if (!Array.isArray(raw) || raw[0] !== 'v1') throw new Error('方案格式无效');
    const values: ShenzhenSelectedCourse[] = [];
    for (let i = 1; i < raw.length; i++) {
      const item = JSON.parse(String(raw[i])) as ShenzhenSelectedCourse;
      if (!planCourseValid(item)) throw new Error('方案格式无效');
      values.push(planCourseCopy(item));
    }
    return values;
  }

  async write(index: number, courses: ShenzhenSelectedCourse[]): Promise<void> {
    if (!this.store || !this.prefix || !PLAN_LABELS[index]) throw new Error('暂时无法保存方案');
    const rows: string[] = ['v1'];
    for (const course of courses) rows.push(JSON.stringify(planCourseCopy(course), PLAN_FIELDS));
    try {
      await this.store.put(this.prefix + '-' + index.toString(), rows);
      await this.store.flush();
    } catch (_) {
      throw new Error('本地方案保存失败');
    }
  }
}
