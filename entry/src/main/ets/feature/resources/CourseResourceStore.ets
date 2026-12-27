import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { RdbHelper } from '../../common/db/RdbHelper';
import { EasTermSubject } from '../../common/model/timetable/TimetableModels';
import { CourseCatalog, CourseResource } from './CourseCatalog';
import { CourseResourceTarget } from './CourseResourceMatch';

/** 关联只记在本机，按课表和科目隔离，不写入课表分享、ICS 或教务数据。 */
export class CourseResourceStore {
  private static readonly STORE: string = 'hita_material_links';

  static async target(context: common.Context, timetableId: string, subjectId: string,
    title: string): Promise<CourseResourceTarget> {
    const db = RdbHelper.getInstance();
    await db.init(context);
    const table = await db.getTimetableById(timetableId, true);
    if (!table) throw new Error('请重新打开课程详情');
    const all = await db.getSubjectsOfTimetable(timetableId, true);
    const matches = all.filter((item: EasTermSubject) =>
      item.timetableId === timetableId && (subjectId ? item.id === subjectId : item.name === title));
    const subject = matches.length === 1 ? matches[0] : undefined;
    if (subjectId && !subject) throw new Error('课程已变化，请重新打开课程详情');
    const target = new CourseResourceTarget();
    target.timetableId = timetableId;
    target.campus = table.code.split(':')[0];
    target.title = title.trim();
    target.name = subject?.name.trim() || target.title;
    if (subject) {
      target.subjectId = subject.id;
      target.code = subject.code.trim().toUpperCase();
      // 重新导入可能重建科目 ID。仅在课号唯一时沿用教务课号，同号不同班分开关联。
      const unique = !!target.code && all.filter((s: EasTermSubject) =>
        s.code.trim().toUpperCase() === target.code).length === 1;
      target.key = JSON.stringify([timetableId, unique ? 'code' : 'id', unique ? target.code : subject.id]);
    }
    return target;
  }

  static async read(context: common.Context, target: CourseResourceTarget): Promise<CourseResource[]> {
    if (!target.key) return [];
    try {
      const store = await preferences.getPreferences(context, { name: CourseResourceStore.STORE });
      const raw = await store.get(target.key, '[]');
      if (typeof raw !== 'string') return [];
      const items = JSON.parse(raw) as CourseResource[];
      if (!Array.isArray(items)) return [];
      return items.filter((item: CourseResource) => CourseCatalog.valid(item));
    } catch (_) {
      throw new Error('读取课程资料关联失败');
    }
  }

  static async update(context: common.Context, target: CourseResourceTarget, item: CourseResource,
    link: boolean): Promise<CourseResource[]> {
    if (!target.key || !CourseCatalog.valid(item)) throw new Error('资料地址无效');
    const current = await CourseResourceStore.target(context, target.timetableId, target.subjectId, target.title);
    if (current.key !== target.key) throw new Error('课程已变化，请重新打开课程详情');
    const saved = await CourseResourceStore.read(context, current);
    const next = saved.filter((entry: CourseResource) => entry.url !== item.url);
    if (link) next.unshift(item);
    try {
      const store = await preferences.getPreferences(context, { name: CourseResourceStore.STORE });
      try {
        if (next.length) await store.put(target.key, JSON.stringify(next));
        else await store.delete(target.key);
        await store.flush();
      } catch (_) {
        // 首选项先更新内存再写盘，写盘失败时要恢复内存中的旧关联。
        if (saved.length) await store.put(target.key, JSON.stringify(saved));
        else await store.delete(target.key);
        throw new Error('写入首选项失败');
      }
      return next;
    } catch (_) {
      throw new Error('保存关联失败，请重试');
    }
  }
}
