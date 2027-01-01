import { EasTimePeriodInDay } from '../../../common/model/timetable/TimetableModels';
import { EasApiClient } from '../EasApiClient';
import { EasDataProvider } from '../EasDataProvider';
import { EasCampus, EasSession } from '../EasSession';
import { EasTermItem } from '../model/EasModels';
import { SelectedCourseReader } from './SelectedCourseReader';
import { planMeeting } from './ShenzhenCoursePlan';
import { parseShenzhenSelection, ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';
import { isWeihaiGraduate, WeihaiGraduateTimetable } from './WeihaiGraduateTimetable';

const MISMATCH: string = '威海研究生已选课程与所选学期不匹配';

function record(value: Object | undefined): Record<string, Object> | undefined {
  if (!value || Array.isArray(value) || typeof value !== 'object') return undefined;
  return value as Record<string, Object>;
}

function checkTerm(row: Record<string, Object>, term: EasTermItem): void {
  const year = String(row['XN'] ?? row['xn'] ?? '');
  const semester = String(row['XQ'] ?? row['xq'] ?? '');
  const combined = String(row['XNXQ'] ?? row['xnxq'] ?? '');
  if ((year && year !== term.yearCode) || (semester && semester !== term.termCode) ||
    (combined && combined !== term.getCode())) throw new Error(MISMATCH);
}

/** 某些教学班只返回结构化 sksjList。缺一段就不将这门课标记为完整排课。 */
function structuredLines(list: Object[]): string[] {
  const lines: Set<string> = new Set<string>();
  for (const value of list) {
    const item = record(value);
    if (!item) return [];
    if (String(item['KEY'] ?? '').toLowerCase() === 'bz') continue;
    const day = Number(item['XQJ']);
    const first = Number(item['KSJC']);
    const last = Number(item['JSJC'] ?? item['CXJC'] ?? first);
    let weeks = String(item['ZC'] ?? '').trim();
    if (/^[01]{34}$/.test(weeks)) {
      const values: number[] = [];
      for (let i = 1; i <= 33; i++) if (weeks.charAt(i) === '1') values.push(i);
      weeks = values.join(',');
    }
    if (!weeks || !Number.isInteger(day) || day < 1 || day > 7 || !Number.isInteger(first) ||
      !Number.isInteger(last) || first < 1 || last < first) return [];
    lines.add(planMeeting(weeks, day, first, last, String(item['CDMC'] ?? item['JASMC'] ?? '')));
  }
  return Array.from(lines);
}

/** 本科沿用个人总课表，研究生单独读取已选清单，不以总课表是否发布为前提。 */
export class WeihaiSelectionReader {
  static async read(provider: EasDataProvider, session: EasSession, term: EasTermItem, active: () => boolean,
    periods?: EasTimePeriodInDay[]): Promise<ShenzhenSelectedCourse[]> {
    if (session.campus !== EasCampus.WEIHAI || session.demoMode || !session.isLogin()) throw new Error('请先登录威海教务');
    if (!term.yearCode.trim() || !term.termCode.trim()) throw new Error('请选择学期');
    if (!isWeihaiGraduate(session)) return SelectedCourseReader.read(provider, session, term, active);
    const student = session.stuId;
    const generation = session.sessionGeneration;
    const code = term.getCode();
    const current = (): boolean => active() && isWeihaiGraduate(session) && session.isLogin() && !session.demoMode &&
      session.stuId === student && session.sessionGeneration === generation && term.getCode() === code;
    const client = new WeihaiGraduateTimetable(new EasApiClient());
    const source = await client.selected(session, term, current);
    if (!current()) throw new Error('已取消查询');
    if (source['success'] === false || String(source['jg']) === '-1') throw new Error('威海研究生已选课程查询失败');
    const page = record(source['xsxkPage']);
    if (source['xsxkPage'] !== undefined && (!page || String(page['p_xn']) !== term.yearCode ||
      String(page['p_xq']) !== term.termCode || String(page['p_xnxq']) !== code ||
      String(page['p_pylx'] ?? '2') !== '2')) throw new Error(MISMATCH);
    const clocks = source['kbjclist'];
    if (Array.isArray(clocks)) {
      for (const clock of clocks as Object[]) {
        const item = record(clock);
        if (item) checkTerm(item, term);
      }
    }
    const rows = source['yxkcList'] as Record<string, Object>[];
    const modes: Map<string, string> = new Map<string, string>();
    if (Array.isArray(source['xkgzszList'])) {
      for (const value of source['xkgzszList'] as Object[]) {
        const mode = record(value);
        if (mode && mode['xkfsdm'] && mode['xkfsmc']) modes.set(String(mode['xkfsdm']), String(mode['xkfsmc']));
      }
    }
    // 仅投影已选行，不将选课页面的隐藏字段传入课表或试排。
    const payload: Record<string, Object> = { 'yxkcList': rows };
    const courses = parseShenzhenSelection(JSON.stringify(payload), modes);
    if (courses.length !== rows.length) throw new Error('威海研究生已选课程数据不完整');
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      checkTerm(row, term);
      if (String(row['pylx'] ?? row['PYLX'] ?? '2') !== '2') throw new Error('当前会话未进入威海研究生教务');
      if (!courses[i].lines.length && Array.isArray(row['sksjList'])) {
        courses[i].lines = structuredLines(row['sksjList'] as Object[]);
      }
    }
    if (periods && Array.isArray(clocks) && clocks.length) {
      try {
        periods.push(...WeihaiGraduateTimetable.parseSchedule(source, term));
      } catch (_) {
        // 节次尚未公布或不完整时，仍可查看已选清单，预览组件会标明使用默认作息。
      }
    }
    return courses;
  }
}
