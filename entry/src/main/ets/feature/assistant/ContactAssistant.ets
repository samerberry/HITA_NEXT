import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import {
  CampusDirectory, CONTACT_CAMPUSES, CONTACT_LABELS, ContactDepartment, contactCampusIndex
} from '../contacts/CampusDirectory';
import { searchContacts } from '../contacts/ContactSearch';
import { EasSessionStore } from '../eas/EasSessionStore';

function pageNumber(raw: Object | undefined, fallback: number, min: number, max: number): number {
  if (raw === undefined || raw === null || raw === '') return fallback;
  const value = typeof raw === 'number' ? raw : typeof raw === 'string' && /^\d+$/.test(raw) ? Number(raw) : -1;
  return Number.isInteger(value) && value >= min && value <= max ? value : -1;
}

function validKeyword(keyword: string): boolean {
  // ContactSearch also ignores separators. A spaced number must not become a reverse lookup there.
  const compact = keyword.replace(/[\s()\-‐‑–—·]/g, '');
  return keyword.length <= 120 && compact.replace(/[^a-zA-Z\u3400-\u9fff]/g, '').length >= 2 &&
    !/@|老师|\d{4}|^(全部|所有|通讯录|联系人|电话|联系方式)$/.test(compact);
}

// The agent sometimes passes the question verbatim. Only strip known wrappers around a single topic.
function questionSubject(keyword: string): string {
  return keyword.replace(/^(?:请问|我想咨询|(?:请帮我|帮我|请|只)查(?:询|一下)?)\s*/, '')
    .replace(/[?。!]+$/, '')
    .replace(/[?,]\s*(?:(?:请|帮我)查(?:办事窗口和)?(?:办公)?电话|不要打开页面)$/, '')
    .replace(/(?:的?(?:(?:办公)?电话(?:号码)?|联系方式)(?:是多少|是什么)?|[去在]哪[儿里]?(?:办理?)?|找谁|怎么办理|怎么联系)$/, '')
    .trim();
}

// Only the directory's dedicated landline fields may supply telephone numbers.
function landline(phone: string): boolean {
  return /^(?:(?:0451|0755)-\d{8}|0631-\d{7})$/.test(phone);
}

function publicText(text: string, names: string[]): string {
  const value = text.normalize('NFKC').trim();
  // Some free-text descriptions include private contacts in addition to the structured fields.
  if (/@|老师|QQ群|https?:|(?:\d[\s.\-]*){9}/i.test(value) ||
    names.some(name => value.includes(name))) return '';
  return value.replace(/\(\d{7,8}\)/g, '').replace(/\d{7,8}/g, '').trim();
}

function lookup(data: CampusDirectory, keyword: string, subject: string): Record<string, Object>[] {
  const owners = new Map<string, ContactDepartment>();
  const names: string[] = [];
  // This JSON is local to this request. Never mutate the UI's cached, searchable staff directory.
  for (const dept of data.departments) {
    dept.email = '';
    for (const entry of dept.entries) {
      owners.set(entry.id, dept);
      if (entry.person) {
        names.push(entry.person);
        entry.person = '*'; // Keep named entries distinct from public counters in searchContacts.
        entry.role = '';
      }
      entry.pinyin = '';
      entry.initials = '';
      entry.email = '';
    }
  }
  // Even a hit count should not disclose whether a person's name, email or mobile was in a note.
  for (const dept of data.departments) {
    for (const entry of dept.entries) {
      entry.duties = publicText(entry.duties, names);
      entry.officeLocation = publicText(entry.officeLocation, names);
      entry.phones = entry.phones.filter(landline);
    }
  }
  const records: Record<string, Object>[] = [];
  const seen = new Set<string>();
  const add = (department: string, unit: string, duties: string, location: string, phones: string[]): void => {
    const record: Record<string, Object> = {
      'department': publicText(department, names), 'unit': publicText(unit, names),
      'duties': publicText(duties, names), 'officeLocation': publicText(location, names),
      'phones': phones.filter(landline)
    };
    if (!record['department'] && !record['unit']) return;
    const key = JSON.stringify(record);
    if (seen.has(key)) return;
    seen.add(key);
    records.push(record);
  };
  let term = keyword;
  let matches = searchContacts(data, term);
  if (term !== subject && !matches.hotlines.length && !matches.entries.length && !matches.departments.length) {
    term = subject;
    matches = searchContacts(data, term);
  }
  if (/^(校区|学校)?总机$/.test(term)) {
    add(data.campusTitle, '校区总机', '', data.address, [data.switchboard]);
    return records;
  }
  for (const line of matches.hotlines) {
    const department = data.departments.find(item => item.id === line.departmentID);
    add(department?.name ?? '', line.title, line.subtitle, line.officeLocation, [line.phone]);
    for (const option of line.options) {
      if (landline(option.phone) && option.phone !== line.phone) {
        add(line.title, option.title, option.subtitle, '', [option.phone]);
      }
    }
  }
  for (const entry of matches.entries) {
    const dept = owners.get(entry.id);
    if (dept) add(dept.name, entry.unit, entry.duties, entry.officeLocation, entry.phones);
  }
  for (const dept of matches.departments) {
    add(dept.name, '', dept.summary, dept.officeLocation, [dept.mainPhone]);
  }
  return records;
}

/** Offline service lookup only. Never accept a campus, raw resource path or dial target from the agent. */
export class ContactAssistant {
  static async query(context: common.Context, params: Record<string, Object>): Promise<Record<string, Object>> {
    const raw = params['keyword'];
    const keyword = typeof raw === 'string' && raw.length <= 120 ? raw.normalize('NFKC').trim() : '';
    const subject = questionSubject(keyword);
    if (params['action'] !== 'contacts' || !validKeyword(keyword) || !validKeyword(subject)) {
      return { 'action': 'contacts', 'status': 'invalid_params', 'message': '请提供具体办事事项或部门，例如补办学生证' };
    }
    const offset = pageNumber(params['offset'], 0, 0, 1000000);
    const limit = pageNumber(params['limit'], 10, 1, 50);
    if (offset < 0 || limit < 0) {
      return { 'action': 'contacts', 'status': 'invalid_params', 'message': '分页参数无效' };
    }
    try {
      const store = EasSessionStore.getInstance();
      await store.init(context);
      const index = contactCampusIndex((await store.loadPreferred())?.campus);
      const campus = CONTACT_CAMPUSES[index];
      const bytes = await context.resourceManager.getRawFileContent('campus_contacts/' + campus + '.json');
      const data = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(bytes)) as CampusDirectory;
      if (data.campus !== campus || !data.departments?.length || !data.emergencyHotlines?.length ||
        !/^\d{4}-\d{2}-\d{2}$/.test(data.updatedAt)) throw new Error('校区通讯录不可用');
      if (index !== contactCampusIndex((await store.loadPreferred())?.campus)) {
        return { 'status': 'unavailable', 'action': 'contacts', 'message': '当前教务校区已变更，请重新查询' };
      }
      const results = lookup(data, keyword, subject);
      const records = results.slice(offset, offset + limit);
      const next = offset + records.length;
      const hasMore = next < results.length;
      return { 'status': 'ok', 'action': 'contacts', 'campus': CONTACT_LABELS[index], 'updatedAt': data.updatedAt,
        'total': results.length, 'returned': records.length, 'hasMore': hasMore,
        'nextOffset': hasMore ? next : -1, 'records': records };
    } catch (_) {
      return { 'status': 'unavailable', 'action': 'contacts', 'message': '暂时无法读取当前校区办事查目录' };
    }
  }
}
