import { EasApiClient, EasApiClientOptions, EasHttpMethod } from '../eas/EasApiClient';
import { EasCampus, EasSession } from '../eas/EasSession';
import { EasCampusUrls, easWebLoginConfigFor, shenzhenTeachingBase } from '../eas/webLogin/EasWebLoginConfig';
import { EasDataProvider } from '../eas/EasDataProvider';
import { EasTermItem } from '../eas/model/EasModels';
import { VenueCalendar, VenueData, VenueDraft, VenueError, VenueOption, VenueRecord, VenueRooms, VenueSlot } from './VenueData';

const ENTRY_PATH: string = '/cdjy/query/1/sq';
const SUBMIT_PATH: string = '/cdjy/addChangDiJieYongShenQing/1';
// Fixed web-form sort value from Aura's webCookie client. The trailing space in "sysj nulls last " matters.
const APPLICATION_ORDER: string = 'hlntnODrjkXdrJDVt1/EOA==';

export function venuePortal(campus: EasCampus, base: string = ''): string {
  if (campus === EasCampus.BENBU) return 'https://booking.hit.edu.cn/';
  if (campus === EasCampus.WEIHAI) return 'https://space.hit.edu.cn/cdyygl';
  return (shenzhenTeachingBase(base) || EasCampusUrls.SHENZHEN_DIRECT_BASE) + ENTRY_PATH;
}

export enum VenueOutcome {
  SUBMITTED,
  CONFLICT,
  REJECTED,
  UNKNOWN
}

export class VenueService {
  private api: EasApiClient = new EasApiClient();
  private session: EasSession;
  private role: string = '01';
  private pending: boolean = false;

  constructor(session: EasSession) {
    if (session.campus !== EasCampus.SHENZHEN || session.demoMode || !session.stuId) {
      throw new VenueError('请先登录深圳教务');
    }
    this.session = session;
  }

  get needsReviewer(): boolean {
    return this.role === '01' || this.role === '02';
  }

  private async request(path: string, body: string): Promise<string> {
    const options = new EasApiClientOptions();
    options.method = EasHttpMethod.POST;
    options.body = body;
    options.shenzhenReadOnly = path !== SUBMIT_PATH;
    options.followRedirects = options.shenzhenReadOnly;
    options.useCache = false;
    const base = shenzhenTeachingBase(this.session.webBaseUrl) || EasCampusUrls.SHENZHEN_DIRECT_BASE;
    options.extraHeaders.set('Content-Type', options.shenzhenReadOnly ?
      'application/x-www-form-urlencoded; charset=UTF-8' : 'application/json; charset=UTF-8');
    options.extraHeaders.set('X-Requested-With', 'XMLHttpRequest');
    options.extraHeaders.set('RoleCode', this.role);
    options.extraHeaders.set('Origin', base);
    options.extraHeaders.set('Referer', base + ENTRY_PATH);
    const reply = await this.api.request(this.session, easWebLoginConfigFor(this.session.campus,
      this.session.getStudentType()), path, options);
    if (reply.statusCode === 401 || this.session.loginExpired) throw new VenueError('请重新登录深圳教务');
    if (reply.statusCode === 403) throw new VenueError('当前账号无权访问场地借用');
    if (reply.statusCode !== 200) throw new VenueError('教务系统暂时无法连接');
    return reply.body;
  }

  private async read(path: string, fields: Record<string, string>): Promise<Object> {
    const body = Object.keys(fields).map((key: string) => encodeURIComponent(key) + '=' +
      encodeURIComponent(fields[key])).join('&');
    return VenueData.unwrap(await this.request(path, body));
  }

  async terms(): Promise<EasTermItem[]> {
    this.role = VenueData.role(await this.read('/cdjy/fhz', {}));
    // Use the teaching term, not the selection term which can switch a semester early.
    return new EasDataProvider(this.api).getShenzhenTeachingTerms(this.session);
  }

  private async state(term: EasTermItem): Promise<Object> {
    return this.read('/cdjy/queryKgzt', { 'xn': term.yearCode, 'xq': term.termCode, 'pylx': '1', 'sfqy': '1', 'flag': 'sq' });
  }

  async calendar(term: EasTermItem): Promise<VenueCalendar> {
    const year = term.yearCode;
    const code = term.termCode;
    const values = await Promise.all([
      this.read('/sgpk/queryKbjg', { 'xn': year, 'xq': code, 'jglx': 'jysy' }).catch((): Object => []),
      this.read('/component/queryJxrlKsJsRq', { 'xn': year, 'xq': code }).catch((): Object => []),
      this.state(term)
    ]);
    return VenueData.calendar(values[0], values[1], values[2]);
  }

  private async week(slot: VenueSlot): Promise<string> {
    return VenueData.week(await this.read('/component/queryZcByRiQiAndXqj', {
      'xn': slot.year, 'xq': slot.term, 'ksrq': slot.date, 'jsrq': slot.date, 'xqjList': '[' + slot.weekday() + ']'
    }));
  }

  async search(slot: VenueSlot, active: () => boolean): Promise<VenueRooms> {
    slot.week = await this.week(slot);
    const result = new VenueRooms();
    const seen = new Set<string>();
    for (let page = 1; page <= 20 && active(); page++) {
      const value = await this.read('/component/queryDiDian', {
        'enabled_cdsjkg': '1', 'sfjysy': '1', 'pylx': '1', 'xn': slot.year, 'xq': slot.term,
        'ksrq': slot.date, 'jsrq': slot.date, 'xiaoqu': '1', 'lhdm': '', 'cdlb': '', 'zws': '', 'sfdmt': '', 'key': '',
        'sysj[0][xn]': slot.year, 'sysj[0][xq]': slot.term, 'sysj[0][xqj]': slot.weekday(),
        'sysj[0][ksjc]': String(slot.start), 'sysj[0][jsjc]': String(slot.end), 'sysj[0][zc]': slot.week,
        'pageNum': String(page), 'pageSize': '100'
      });
      const batch = VenueData.rooms(value, slot, page);
      for (const room of batch.rooms) {
        if (!seen.has(room.code)) result.rooms.push(room);
        seen.add(room.code);
      }
      result.hasMore = batch.hasMore;
      if (!batch.hasMore) break;
    }
    return result;
  }

  async draft(): Promise<VenueDraft> {
    const draft = new VenueDraft();
    const user = VenueData.applicant(await this.read('/user/me', {}));
    if (!user.code || user.code !== this.session.stuId || !user.name) throw new VenueError('无法核对申请人，请重新登录深圳教务');
    draft.applicant = user;
    draft.department = user.department;
    draft.phone = user.phone;
    return draft;
  }

  async lookup(key: string, teacher: boolean): Promise<VenueOption[]> {
    if (!key.trim()) return [];
    const fields: Record<string, string> = { 'key': key.trim(), 'pageNum': '1', 'pageSize': '30' };
    if (teacher) {
      fields['pylx'] = '1';
      fields['yxdm'] = '';
      fields['jysdm'] = '';
      fields['sfcfdy'] = '';
    } else {
      fields['sfglbm'] = '';
      fields['sfkkbm'] = '';
    }
    return VenueData.choices(await this.read(teacher ? '/component/queryTeacher' : '/component/queryYuanXi', fields), teacher);
  }

  private async applications(term: EasTermItem, scope: string): Promise<VenueRecord[]> {
    return VenueData.records(await this.read('/cdjy/queryChangDiJieYong/1', {
      'xn': term.yearCode, 'xq': term.termCode, 'shzt': scope, 'flag': 'sq',
      'myorder': APPLICATION_ORDER, 'pageNum': '1', 'pageSize': '100'
    }));
  }

  async records(term: EasTermItem): Promise<VenueRecord[]> {
    const items = await this.applications(term, 'A');
    // Some servers omit xuhs in the all-status response. Only hydrate matching records.
    if (items.some(record => !record.hasDetails)) {
      const details = await this.applications(term, '0').catch((): VenueRecord[] => []);
      for (const item of items) {
        const detail = details.find(row => row.id === item.id && row.hasDetails);
        if (!item.hasDetails && detail) {
          item.purpose = item.purpose || detail.purpose;
          item.time = detail.time;
          item.hasDetails = true;
        }
      }
    }
    return items;
  }

  // Only the confirmation dialog calls this. Never retry or set the ignore-conflict flag.
  async submit(draft: VenueDraft, slot: VenueSlot, active: () => boolean): Promise<VenueOutcome> {
    if (this.pending || !active()) throw new VenueError('请勿重复提交');
    const payload = draft.payload(slot, this.needsReviewer);
    this.pending = true;
    try {
      if (slot.week !== await this.week(slot)) throw new VenueError('教学周已变化，请重新查询');
      const gate = await this.read('/cdjy/yzkg', { 'xn': slot.year, 'xq': slot.term });
      const state = gate as Record<string, Object>;
      if (gate === false || gate === '0' || gate === 0 || String(state['kgzt'] ?? state['KGZT']) === '0') {
        throw new VenueError('当前学期尚未开放场地申请');
      }
      const user = VenueData.applicant(await this.read('/user/me', {}));
      if (!active() || !user.code || user.code !== this.session.stuId || user.code !== draft.applicant.code ||
        user.name !== draft.applicant.name) throw new VenueError('申请人已变化，请重新核对');
      try {
        const reply = await this.request(SUBMIT_PATH, payload);
        const response = JSON.parse(reply) as Record<string, Object>;
        const code = String(response['code'] ?? '');
        if (code === '100500') return VenueOutcome.CONFLICT;
        if (response['success'] === false || response['content'] === false) return VenueOutcome.REJECTED;
        if (code === '200' || code === '0') return VenueOutcome.SUBMITTED;
        return code ? VenueOutcome.REJECTED : VenueOutcome.UNKNOWN;
      } catch (_) {
        return VenueOutcome.UNKNOWN;
      }
    } finally {
      this.pending = false;
    }
  }
}
