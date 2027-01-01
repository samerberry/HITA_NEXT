import {
  applyShenzhenAvailability, applyShenzhenCourseMetadata, ShenzhenSelectedCourse, ShenzhenSelectionAvailability
} from './ShenzhenWebTimetableParser';
import { EasTermItem } from '../model/EasModels';

export class ShenzhenSelectionPool extends ShenzhenSelectionAvailability {
  code: string = '';
  name: string = '';
}

export class ShenzhenCatalogFilters {
  colleges: ShenzhenSelectionPool[] = [];
  campuses: ShenzhenSelectionPool[] = [];
}

export class ShenzhenCatalogQuery {
  collegeID: string = '';
  campusID: string = '';
  categoryID: string = '';
}

export class ShenzhenCatalogPage {
  courses: ShenzhenSelectedCourse[] = [];
  more: boolean = false;
  total: number = -1;
  availability: ShenzhenSelectionAvailability = new ShenzhenSelectionAvailability();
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
    if (text && text.toLowerCase() !== 'null') return text;
  }
  return '';
}

function plain(text: string): string {
  return text.replace(/<\/?(?:li|p|br)\b[^>]*>/gi, '\n').replace(/<[^>]+>/g, '')
    .replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').trim();
}

function queryRoot(body: string): Record<string, Object> {
  const root = record(JSON.parse(body) as Object);
  const data = record(root?.['content']) ?? record(root?.['data']);
  if (!root || root['success'] === false || String(root['jg']) === '-1' ||
    data?.['success'] === false || String(data?.['jg']) === '-1') throw new Error('教学班查询失败');
  return root;
}

function filterRows(value: Object, keys: string[]): Object[] {
  if (Array.isArray(value)) return value as Object[];
  const data = record(value);
  if (!data || data['success'] === false) return [];
  let wrapped = false;
  for (const key of ['content', 'data', 'list', 'rows', 'records', 'result',
    'kkyxList', 'yxList', 'xiaoquList', 'campusList']) {
    if (data[key] === undefined) continue;
    wrapped = true;
    const rows = filterRows(data[key], keys);
    if (rows.length) return rows;
  }
  return !wrapped && field(data, keys) ? [data] : [];
}

function modeCode(row: Record<string, Object>): string {
  return field(row, ['xkfsdm', 'dm', 'code', 'id']);
}

/** 先取当前响应的选课方式列表。只有列表缺失时，才使用当前选课规则。 */
function poolRows(layers: Record<string, Object>[]): Record<string, Object>[] {
  const rows: Record<string, Object>[] = [];
  for (const layer of layers) {
    for (const key of ['xkfsList', 'xkgzList', 'xkgzszList', 'selectionModes']) {
      const list = layer[key];
      if (!Array.isArray(list)) continue;
      for (const item of list as Object[]) {
        const row = record(item);
        if (row && modeCode(row)) rows.push(row);
      }
      if (rows.length) return rows;
    }
  }
  for (const layer of layers) {
    const rule = record(layer['xkgzszOne']);
    if (rule && modeCode(rule)) return [rule];
  }
  return rows;
}

class SelectionRules {
  private layers: Record<string, Object>[] = [];
  rows: Record<string, Object>[] = [];

  constructor(root: Record<string, Object>) {
    const data = record(root['content']) ?? record(root['data']);
    const page = record(data?.['xsxkPage']) ?? record(root['xsxkPage']);
    this.layers.push(root);
    if (data) this.layers.push(data);
    if (page) this.layers.push(page);
    this.rows = poolRows(this.layers);
  }

  apply(state: ShenzhenSelectionAvailability, code: string): string {
    const row = this.rows.find(item => modeCode(item) === code);
    for (const layer of this.layers) applyShenzhenAvailability(state, layer);
    if (row) applyShenzhenAvailability(state, row);
    for (const layer of this.layers) {
      const rule = record(layer['xkgzszOne']);
      if (rule && (!field(rule, ['xkfsdm']) || field(rule, ['xkfsdm']) === code)) {
        applyShenzhenAvailability(state, rule);
      }
    }
    return row ? field(row, ['xkfsmc', 'mc', 'name']) : '';
  }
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
    const rules = new SelectionRules(queryRoot(body));
    const pools: ShenzhenSelectionPool[] = [];
    for (const row of rules.rows) {
      const pool = new ShenzhenSelectionPool();
      pool.code = modeCode(row);
      if (pool.code.toLowerCase() === 'yixuan' || pools.some(value => value.code === pool.code)) continue;
      pool.name = rules.apply(pool, pool.code) || pool.code;
      pools.push(pool);
    }
    return pools;
  }

  static availability(body: string, poolCode: string): ShenzhenSelectionAvailability {
    const result = new ShenzhenSelectionAvailability();
    new SelectionRules(queryRoot(body)).apply(result, poolCode);
    return result;
  }

  static filterOptions(body: string, campus: boolean): ShenzhenSelectionPool[] {
    const codes = campus ? ['dm', 'xiaoqu', 'id', 'code'] : ['dm', 'id', 'yxdm', 'kkyx', 'code'];
    const names = campus ? ['mc', 'xiaoqumc', 'name'] : ['mc', 'name', 'yxmc', 'kkyxmc'];
    const options: ShenzhenSelectionPool[] = [];
    for (const item of filterRows(JSON.parse(body) as Object, codes)) {
      const row = record(item);
      if (!row) continue;
      const option = new ShenzhenSelectionPool();
      option.code = field(row, codes);
      option.name = field(row, names) || option.code;
      if (option.code && !options.some(value => value.code === option.code)) options.push(option);
    }
    return options;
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

  static parse(body: string, school: boolean, page: number, pool: string = '', initialized: string = ''): ShenzhenCatalogPage {
    const root = queryRoot(body);
    const data = record(root['content']) ?? record(root['data']) ?? root;
    const source = (school ? undefined : data['kxrwList'] ?? root['kxrwList']) ?? data['rwList'] ?? root['rwList'];
    if (!source && (data['yxkcList'] || root['yxkcList'])) throw new Error('未读取到教学班列表');
    const wrapper = record(source) ?? data;
    const rows = Array.isArray(source) ? source : wrapper['list'] ?? wrapper['rows'] ?? wrapper['records'];
    if (!Array.isArray(rows)) throw new Error('未读取到教学班列表');
    const result = new ShenzhenCatalogPage();
    const counts = ['total', 'totalCount'];
    const total = field(wrapper, counts) || field(data, counts) || field(root, counts);
    if (/^\d+$/.test(total)) result.total = Number(total);
    const size = Number(field(wrapper, ['pageSize'])) || ShenzhenCourseCatalog.pageSize;
    result.more = rows.length > 0 && (result.total >= 0 ? page * size < result.total : rows.length >= size);
    const initRules = !school && initialized ? new SelectionRules(queryRoot(initialized)) : undefined;
    const rules = school ? undefined : new SelectionRules(root);
    const initName = initRules?.apply(result.availability, pool);
    const modeName = rules?.apply(result.availability, pool) || initName || '';
    const seen = new Set<string>();
    for (const item of rows as Object[]) {
      const row = record(item);
      if (!row) continue;
      const course = new ShenzhenSelectedCourse();
      course.name = field(row, school ? ['kcmc', 'rwmc'] : ['kcmc']);
      course.code = field(row, ['kcdm']);
      course.teacher = field(row, ['dgjsmc', 'jsmc', 'skjs']);
      course.lines = meetings(row, school);
      course.section = field(row, ['bjh', 'rwbh', 'jxbh', 'dgbjmc']);
      course.key = field(row, ['rwh']);
      if (school) {
        course.key = course.key || field(row, ['rwid']) ||
          JSON.stringify([course.code, course.name, course.teacher, course.section, course.lines.join(';')]);
      } else {
        // 只接受本次所选方式下的任务。id 用于选课，rwh 用于已选核对，两者不能互换。
        const mode = field(row, ['xkfsdm', 'selectionModeID']) || pool;
        if (!course.key || (pool && pool !== mode)) continue;
        initRules?.apply(course, mode);
        rules?.apply(course, mode);
        if (pool && pool.toLowerCase() !== 'yixuan') {
          course.selectionRequestID = field(row, ['id']);
          course.selectionModeID = mode;
        }
      }
      applyShenzhenCourseMetadata(course, row);
      if (!course.selectionModeName) course.selectionModeName = modeName;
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
