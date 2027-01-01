import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { TimetableHistoryAccount } from '../../timetable/data/TimetableHistoryAccount';
import { EasCampus, EasSession } from '../EasSession';
import { EasTermItem } from '../model/EasModels';
import { planCourseCopy, planCourseValid } from './ShenzhenCoursePlan';
import { selectionCourseTitle, ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

export class SelectionGroup {
  name: string = '';
  courses: ShenzhenSelectedCourse[] = [];
}

export function selectionGroups(rows: ShenzhenSelectedCourse[], fallback: string): SelectionGroup[] {
  const groups = new Map<string, SelectionGroup>();
  for (const row of rows) {
    const label = [row.categoryName, row.selectionModeName, row.natureName]
      .find((name: string) => !!name && !/^(其他|其它|未分类)(课程)?$/.test(name)) || fallback;
    let group = groups.get(label);
    if (!group) {
      group = new SelectionGroup();
      group.name = label;
      groups.set(label, group);
    }
    group.courses.push(row);
  }
  return Array.from(groups.values());
}

export class SelectionReceipt {
  key: string = '';
  name: string = '';
  section: string = '';
  time: number = 0;
  status: string = '';
  message: string = '';

  static pending(row: ShenzhenSelectedCourse): SelectionReceipt {
    const item = new SelectionReceipt();
    item.key = row.key;
    item.name = selectionCourseTitle(row);
    item.section = [row.code, row.section, row.teacher].filter((value: string) => !!value).join(' · ');
    item.time = Date.now();
    item.status = 'unknown';
    return item;
  }
}

export function receiptTitle(status: string): string {
  switch (status) {
    case 'verified': return '已选上';
    case 'accepted': return '已受理，待核对';
    case 'rejected': return '未通过';
    case 'blocked': return '未发送';
    case 'checked': return '核对时未选中';
    default: return '结果待核对';
  }
}

// 仅保留重新查询所需的教学班和类别。提交参数来自本次在线查询，不从本地记录恢复。
const LIST_FIELDS: string[] = ['key', 'name', 'code', 'section', 'teacher', 'credits', 'lines',
  'selectionModeID', 'selectionModeName', 'categoryName', 'natureName', 'sportsProject', 'previewOnly'];
const RECEIPT_FIELDS: string[] = ['key', 'name', 'section', 'time', 'status', 'message'];
const RECEIPT_STATES: string[] = ['unknown', 'accepted', 'rejected', 'blocked', 'verified', 'checked'];

function listCopy(row: ShenzhenSelectedCourse): ShenzhenSelectedCourse {
  const copy = planCourseCopy(row);
  copy.selectionModeID = row.selectionModeID;
  copy.previewOnly = row.previewOnly === true;
  copy.selectionModeName = row.selectionModeName;
  copy.categoryName = row.categoryName;
  copy.natureName = row.natureName;
  return copy;
}

export function sameTeachingClass(saved: ShenzhenSelectedCourse, fresh: ShenzhenSelectedCourse): boolean {
  return !saved.previewOnly && !!fresh.selectionRequestID && !!fresh.selectionModeID && fresh.selectionModeID === saved.selectionModeID &&
    fresh.key === saved.key && fresh.code === saved.code && fresh.name === saved.name &&
    (!saved.sportsProject || fresh.sportsProject === saved.sportsProject) &&
    fresh.section === saved.section && fresh.teacher === saved.teacher &&
    fresh.credits === saved.credits && fresh.lines.join('\n') === saved.lines.join('\n');
}

export function needsCheck(item: SelectionReceipt): boolean {
  return item.status === 'accepted' || item.status === 'unknown';
}

/** 每个账号和学期单独保存。发出前先记录待核对，异常退出后也不会自动重发。 */
export class ShenzhenSelectionList {
  courses: ShenzhenSelectedCourse[] = [];
  receipts: SelectionReceipt[] = [];
  private storage: preferences.Preferences | undefined = undefined;
  private key: string = '';

  async open(context: common.Context, session: EasSession, term: EasTermItem): Promise<void> {
    this.storage = undefined;
    this.key = '';
    this.courses = [];
    this.receipts = [];
    if (session.campus !== EasCampus.SHENZHEN || session.demoMode || !term.yearCode || !term.termCode) {
      throw new Error('请选择深圳教务学期');
    }
    const account = await TimetableHistoryAccount.key(session);
    if (!account) throw new Error('请先登录教务');
    const key = [account, session.getStudentType(), term.yearCode, term.termCode].join(':');
    let store: preferences.Preferences;
    let raw: preferences.ValueType;
    try {
      store = await preferences.getPreferences(context, { name: 'hita_sz_course_list_v1' });
      raw = await store.get(key, ['v1'] as string[]);
    } catch (_) {
      throw new Error('无法读取选课清单');
    }
    if (!Array.isArray(raw) || raw[0] !== 'v1') throw new Error('无法读取选课清单');
    const rows: ShenzhenSelectedCourse[] = [];
    const log: SelectionReceipt[] = [];
    for (let i = 1; i < raw.length; i++) {
      const value = String(raw[i]);
      let data: Object;
      try {
        data = JSON.parse(value.slice(1)) as Object;
      } catch (_) {
        throw new Error('无法读取选课清单');
      }
      if (value.startsWith('C')) {
        const row = data as ShenzhenSelectedCourse;
        if (!planCourseValid(row) || typeof row.selectionModeID !== 'string' || !row.selectionModeID ||
          (row.previewOnly !== undefined && typeof row.previewOnly !== 'boolean')) {
          throw new Error('无法读取选课清单');
        }
        rows.push(listCopy(row));
      } else if (value.startsWith('R')) {
        const receipt = data as SelectionReceipt;
        if (!receipt || typeof receipt.key !== 'string' || !receipt.key || !Number.isFinite(receipt.time) ||
          !RECEIPT_STATES.includes(receipt.status) || typeof receipt.name !== 'string' ||
          typeof receipt.section !== 'string' || typeof receipt.message !== 'string') throw new Error('无法读取提交记录');
        log.push(receipt);
      } else {
        throw new Error('无法读取选课清单');
      }
    }
    this.storage = store;
    this.key = key;
    this.courses = rows;
    this.receipts = log;
  }

  private async save(rows: ShenzhenSelectedCourse[], log: SelectionReceipt[]): Promise<void> {
    if (!this.storage || !this.key) throw new Error('选课清单尚未就绪');
    const raw: string[] = ['v1'];
    for (const row of rows) raw.push('C' + JSON.stringify(row, LIST_FIELDS));
    for (const item of log) raw.push('R' + JSON.stringify(item, RECEIPT_FIELDS));
    try {
      await this.storage.put(this.key, raw);
      await this.storage.flush();
    } catch (_) {
      throw new Error('无法保存选课清单');
    }
    this.courses = rows;
    this.receipts = log;
  }

  pending(key: string): boolean {
    return this.receipts.some(item => item.key === key && needsCheck(item));
  }

  /** 个别教学班只有排课和任务号，不能拿任务号代替提交参数。 */
  async addPreviewOnly(row: ShenzhenSelectedCourse): Promise<void> {
    if (!row.selectionModeID || row.selectionRequestID || !planCourseValid(row) ||
      this.pending(row.key) || this.courses.some(item => item.key === row.key)) throw new Error('不可加入预览');
    const copy = listCopy(row);
    copy.previewOnly = true;
    await this.save(this.courses.concat([copy]), this.receipts);
  }

  async toggle(row: ShenzhenSelectedCourse): Promise<void> {
    if (this.pending(row.key)) throw new Error('请先核对选课结果');
    const rows = this.courses.filter(course => course.key !== row.key);
    if (rows.length === this.courses.length) {
      if (!row.selectionModeID || !row.selectionRequestID || !planCourseValid(row)) throw new Error('请从可选课程中添加');
      rows.push(listCopy(row));
    }
    await this.save(rows, this.receipts);
  }

  async start(row: ShenzhenSelectedCourse): Promise<SelectionReceipt> {
    if (this.pending(row.key) || !this.courses.some(saved => sameTeachingClass(saved, row))) {
      throw new Error('教学班已变化，请重新核对');
    }
    const item = SelectionReceipt.pending(row);
    const log = [item].concat(this.receipts);
    await this.save(this.courses, log.filter((r: SelectionReceipt, i: number) => i < 100 || needsCheck(r)));
    return item;
  }

  async finish(attempt: SelectionReceipt, status: string, message: string): Promise<void> {
    const next = new SelectionReceipt();
    next.key = attempt.key;
    next.time = attempt.time;
    next.name = attempt.name;
    next.section = attempt.section;
    next.status = status;
    next.message = message;
    await this.save(this.courses, this.receipts.map(item => item === attempt ? next : item));
  }

  async reconcile(selected: ShenzhenSelectedCourse[], checkKey: string = ''): Promise<void> {
    const ids = new Set<string>(selected.map(row => row.key));
    const rows = this.courses.filter(row => !ids.has(row.key));
    let changed = rows.length !== this.courses.length;
    const log = this.receipts.map((item: SelectionReceipt): SelectionReceipt => {
      if (!needsCheck(item) || (!ids.has(item.key) && item.key !== checkKey)) return item;
      changed = true;
      const resolved = new SelectionReceipt();
      resolved.time = item.time;
      resolved.name = item.name;
      resolved.key = item.key;
      resolved.section = item.section;
      resolved.status = ids.has(item.key) ? 'verified' : 'checked';
      return resolved;
    });
    if (changed) await this.save(rows, log);
  }
}
