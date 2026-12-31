import { ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';
import { EasTermItem } from '../model/EasModels';

export class ShenzhenSelectionPool {
  code: string = '';
  name: string = '';
}

export class ShenzhenCatalogPage {
  courses: ShenzhenSelectedCourse[] = [];
  more: boolean = false;
}

function record(value: Object | undefined): Record<string, Object> | undefined {
  if (value && typeof value === 'object' && !Array.isArray(value)) return value as Record<string, Object>;
  return undefined;
}

function field(row: Record<string, Object>, keys: string[]): string {
  for (const key of keys) {
    const value = row[key] ?? row[key.toUpperCase()];
    if (typeof value !== 'string' && typeof value !== 'number') continue;
    const text = String(value).trim();
    if (text && text !== 'null') return text;
  }
  return '';
}

function plain(text: string): string {
  return text.replace(/<\/?(?:li|p|br)\b[^>]*>/gi, '\n').replace(/<[^>]+>/g, '')
    .replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').trim();
}

function weekday(value: string): string {
  const day = value.replace(/^(?:星期|周|礼拜)/, '').replace('天', '日');
  if (/^[1-7]$/.test(day)) return '一二三四五六日'.charAt(Number(day) - 1);
  return /^[一二三四五六日]$/.test(day) ? day : '';
}

function structuredLine(row: Record<string, Object>, parent: Record<string, Object>): string {
  const get = (keys: string[]): string => field(row, keys) || field(parent, keys);
  const day = weekday(get(['xqj', 'weekday', 'xq']));
  const first = get(['ksjc', 'qsjc', 'beginPeriod']);
  const last = get(['jsjc', 'zzjc', 'endPeriod']) || first;
  let weeks = get(['zc', 'skzc', 'weeks']);
  if (/^[01]{33,34}$/.test(weeks)) {
    const mask = weeks.slice(-33);
    const list: number[] = [];
    for (let i = 0; i < mask.length; i++) if (mask.charAt(i) === '1') list.push(i + 1);
    weeks = list.join(',');
  }
  if (!day || !first || !weeks) return '';
  const place = get(['jasmc', 'cdmc', 'skdd', 'location']);
  return (weeks.replace(/^第|周$/g, '') + '周,星期' + day + '第' + first + '-' + last + '节 ' + place).trim();
}

function meetings(row: Record<string, Object>, school: boolean): string[] {
  const details = row['sksjList'] ?? row['SKSJLIST'] ?? row['timeList'];
  if (Array.isArray(details)) {
    const lines = new Set<string>();
    for (const item of details as Object[]) {
      const part = record(item);
      if (!part || field(part, ['key']).toLowerCase() === 'bz') continue;
      lines.add(structuredLine(part, row) || '时段待核对');
    }
    if (lines.size) return Array.from(lines);
  }
  const single = structuredLine(row, row);
  if (single) return [single];
  const schedule = field(row, ['pkjgmx', 'sksj']) || (school ? field(row, ['xksj']) : '');
  const result = new Set<string>();
  for (const text of plain(schedule).split(/[;；\r\n]+/)) {
    const line = text.trim().replace(/^第(?=\d)/, '')
      .replace(/周(\s*[（(][单双]周?[）)])?[\s,，]*(?:星期|周|礼拜)([一二三四五六日天1-7])\s*第?/,
        (_full: string, parity: string, day: string): string => '周' + (parity || '') + ',星期' + weekday(day) + '第')
      .replace(/节[\s,，]*[\[【]?(.*?)[\]】]?$/, '节 $1').trim();
    if (line) result.add(line);
  }
  return Array.from(result);
}

/** 只接收查询接口返回的教学班。选课字典和已选列表都不能当作搜索结果。 */
export class ShenzhenCourseCatalog {
  static readonly pageSize: number = 20;

  static pools(body: string): ShenzhenSelectionPool[] {
    const root = record(JSON.parse(body) as Object);
    if (!root) return [];
    const payload = record(root['content']) ?? record(root['data']) ?? root;
    const rows = payload['xkgzszList'] ?? root['xkgzszList'];
    if (!Array.isArray(rows)) return [];
    const pools: ShenzhenSelectionPool[] = [];
    for (const item of rows as Object[]) {
      const row = record(item);
      if (!row) continue;
      const pool = new ShenzhenSelectionPool();
      pool.code = field(row, ['xkfsdm']);
      pool.name = field(row, ['xkfsmc']) || pool.code;
      if (pool.code && pool.code !== 'yixuan' && !pools.some(value => value.code === pool.code)) pools.push(pool);
    }
    return pools;
  }

  static schoolForm(term: EasTermItem, studentType: string, keyword: string, page: number): string {
    const fields: string[] = ['p_chapylx=', 'ordertext_0=', 'p_xiaoqu=', 'p_kkyx=', 'p_rwlx=', 'p_kclb=',
      'p_kcxz=', 'p_chaxunxiaoqu=', 'p_chaxunkkyx=', 'p_chaxunnj=', 'p_chaxunglyx=', 'p_chaxunzy=',
      'p_chaxunxdm=', 'p_zc=', 'p_xqj=', 'p_ksjc=', 'p_jsjc=', 'p_skjs=', 'p_ids=', 'p_id=', 'file=',
      'p_sfhltsxx=0', 'p_xn=' + encodeURIComponent(term.yearCode), 'p_xq=' + encodeURIComponent(term.termCode),
      'p_xnxq=' + encodeURIComponent(term.getCode()), 'p_gjz=' + encodeURIComponent(keyword),
      'p_chaxungjz=' + encodeURIComponent(keyword), 'p_chaxunpylx=' + studentType, 'mxpylx=' + studentType,
      'pageNum=' + page.toString(), 'pageSize=' + ShenzhenCourseCatalog.pageSize.toString()];
    return fields.join('&');
  }

  static parse(body: string, school: boolean, page: number): ShenzhenCatalogPage {
    const root = record(JSON.parse(body) as Object);
    if (!root || root['success'] === false || String(root['jg']) === '-1') throw new Error('教学班查询失败');
    const data = record(root['content']) ?? record(root['data']) ?? root;
    const source = data[school ? 'rwList' : 'kxrwList'];
    const wrapper = record(source) ?? data;
    const rows = Array.isArray(source) ? source : wrapper['list'] ?? wrapper['rows'] ?? wrapper['records'];
    if (!Array.isArray(rows)) throw new Error('未读取到教学班列表');
    const result = new ShenzhenCatalogPage();
    const total = field(wrapper, ['total']) || field(root, ['total']);
    const size = Number(field(wrapper, ['pageSize'])) || ShenzhenCourseCatalog.pageSize;
    result.more = rows.length > 0 && (total ? page * size < Number(total) : rows.length >= size);
    const seen = new Set<string>();
    for (const item of rows as Object[]) {
      const row = record(item);
      if (!row) continue;
      const course = new ShenzhenSelectedCourse();
      course.name = field(row, ['kcmc', 'rwmc']);
      course.code = field(row, ['kcdm']);
      course.teacher = field(row, ['dgjsmc', 'jsmc', 'skjs']);
      course.lines = meetings(row, school);
      course.section = field(row, ['bjh', 'rwbh', 'jxbh', 'dgbjmc']);
      course.key = field(row, ['rwh', 'rwid', 'id']) ||
        JSON.stringify([course.code, course.name, course.teacher, course.section, course.lines.join(';')]);
      const credits = Number(field(row, ['xf']));
      course.credits = Number.isFinite(credits) && credits > 0 ? credits : 0;
      if (!course.name || seen.has(course.key)) continue;
      seen.add(course.key);
      result.courses.push(course);
    }
    if (rows.length > 0 && result.courses.length === 0) throw new Error('教学班信息不完整');
    return result;
  }
}
