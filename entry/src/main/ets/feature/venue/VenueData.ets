// Shenzhen teaching portal, web session. See HIT-A/HITA-Aura eeb081a1,
// HITACampusServices/Venue/ShenzhenVenueBorrowingClient.swift.
export class VenueError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'VenueError';
  }
}

export function venueMessage(error: Object): string {
  if (error instanceof VenueError) return error.message;
  if (error instanceof Error && /登录|会话|账号已变化/.test(error.message)) return '请重新登录深圳教务';
  return '暂时无法读取场地信息，请稍后重试';
}

export class VenueOption {
  code: string;
  name: string;
  note: string;

  constructor(code: string = '', name: string = '', note: string = '') {
    this.code = code;
    this.name = name;
    this.note = note;
  }
}

export class VenuePeriod {
  section: number;
  start: string;
  end: string;

  constructor(section: number, start: string, end: string) {
    this.section = section;
    this.start = start;
    this.end = end;
  }
}

export class VenueCalendar {
  start: string = '';
  end: string = '';
  open: boolean = false;
  periods: VenuePeriod[] = [];

  includes(day: string): boolean {
    return (!this.start || day >= this.start) && (!this.end || day <= this.end);
  }
}

export class VenueSlot {
  year: string;
  term: string;
  date: string;
  start: number;
  end: number;
  week: string = '';

  constructor(year: string, term: string, date: string, start: number, end: number) {
    this.year = year;
    this.term = term;
    this.date = date;
    this.start = start;
    this.end = end;
  }

  weekday(): string {
    const date = new Date(this.date + 'T00:00:00Z');
    if (!/^\d{4}-\d{2}-\d{2}$/.test(this.date) || isNaN(date.getTime()) ||
      date.toISOString().slice(0, 10) !== this.date || this.start < 1 || this.end < this.start) {
      throw new VenueError('请选择有效日期和节次');
    }
    return String(date.getUTCDay() || 7);
  }

  label(): string {
    return this.date + ' 第' + this.start + (this.start === this.end ? '' : '–' + this.end) + '节';
  }
}

export function venueDate(days: number = 0): string {
  return new Date(Date.now() + 8 * 3600000 + days * 86400000).toISOString().slice(0, 10);
}

export class VenueRoom {
  code: string = '';
  name: string = '';
  building: string = '';
  category: string = '';
  seats: number = 0;
  multimedia: boolean = false;
  steps: boolean = false;

  details(): string {
    return [this.building, this.category, this.seats ? String(this.seats) + ' 座' : '',
      this.multimedia ? '多媒体' : '', this.steps ? '阶梯教室' : ''].filter((v: string) => !!v).join(' · ');
  }

  matches(building: string, category: string, capacity: number, media: boolean, keyword: string): boolean {
    return (!building || this.building === building) && (!category || this.category === category) &&
      (!media || this.multimedia) && this.seats >= capacity &&
      [this.code, this.name, this.building, this.category].join(' ').toLowerCase().includes(keyword.trim().toLowerCase());
  }
}

export class VenueRooms {
  rooms: VenueRoom[] = [];
  hasMore: boolean = false;
}

export class VenueApplicant {
  code: string = '';
  name: string = '';
  english: string = '';
  department: VenueOption = new VenueOption();
  phone: string = '';
}

export class VenueDraft {
  applicant: VenueApplicant = new VenueApplicant();
  department: VenueOption = new VenueOption();
  reviewer: VenueOption = new VenueOption();
  count: string = '';
  reason: string = '';
  phone: string = '';
  equipment: boolean = false;
  steps: string = '2';
  movable: string = '2';

  issue(slot: VenueSlot, needsReviewer: boolean): string {
    if (!this.applicant.name || !this.applicant.code) return '未获取到申请人，请重新登录教务';
    if (!/^0*10*$/.test(slot.week) || slot.week.length !== 34) return '未能确认申请日期的教学周';
    if (slot.date <= venueDate() || slot.date > venueDate(28)) return '请提前一个工作日申请，最早可提前四周';
    if (!/^[1-9]\d{0,3}$/.test(this.count)) return '请填写有效的使用人数';
    if (!this.reason.trim()) return '请填写借用原因';
    if (!/^\+?[\d -]{7,20}$/.test(this.phone.trim()) || this.phone.replace(/\D/g, '').length < 7) return '请填写联系方式';
    if (!this.department.code) return '请选择使用单位';
    if (needsReviewer && !this.reviewer.code) return '请选择审核教师';
    return '';
  }

  // The school assigns the room. A search result never becomes a room reservation.
  payload(slot: VenueSlot, needsReviewer: boolean): string {
    const issue = this.issue(slot, needsReviewer);
    if (issue) throw new VenueError(issue);
    const count = Number(this.count);
    const reason = this.reason.trim();
    const user = this.applicant;
    const detail: Record<string, Object> = {
      'xuhhao': 1, 'jhdh': '', 'id': '', 'xn': slot.year, 'xq': slot.term, 'xiaoqu': '1',
      'ksrq': slot.date, 'jsrq': slot.date, 'zc': slot.week, 'qsjsz': String(slot.week.indexOf('1') + 1),
      'xqj': slot.weekday(), 'ksjc': String(slot.start), 'jsjc': String(slot.end), 'cddm': '', 'cdmc': '',
      'sfsysb': this.equipment ? '1' : '0', 'jyyy': reason, 'rs': count, 'sfjtjs': this.steps,
      'zysfkyd': this.movable, 'hlddct': false, 'bjrs': '0', 'yxwkycd': '0'
    };
    const body: Record<string, Object> = {
      'id': '', 'jhdh': '', 'xn': slot.year, 'xq': slot.term, 'xiaoqu': '1', 'rs': count,
      'sqr': user.name, 'sqr_en': user.english, 'sqrzgh': user.code, 'sqrdh': this.phone.trim(),
      'sqrdw': user.department.name, 'sqrdw_en': user.department.note, 'sqrdwdh': '',
      'syr': user.name, 'syr_en': '', 'syrzgh': user.code, 'syrdh': this.phone.trim(),
      'syrdwdm': this.department.code, 'jyrdh': '', 'shjs': this.reviewer.code, 'shjsxm': this.reviewer.name,
      'shjsxm_en': '', 'shyj': '', 'jyyy': reason, 'zc': '', 'qsjsz': '', 'shbj': '1', 'hlddct': false,
      'sfsjysxtly': '', 'xnxw': '', 'jtsjlist': [], 'cdjymxlist': [detail]
    };
    return JSON.stringify(body);
  }
}

export class VenueRecord {
  id: string = '';
  status: string = '';
  purpose: string = '';
  time: string = '';
  hasDetails: boolean = false;
}

type Row = Record<string, Object>;

function object(value?: Object): Row {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return {};
  return value as Row;
}

function field(row: Row, keys: string[]): string {
  for (const key of keys) {
    const value = row[key] ?? row[key.toUpperCase()];
    if (typeof value === 'string' || typeof value === 'number') {
      const text = String(value).trim();
      if (text && text !== 'null') return text;
    }
  }
  return '';
}

function array(value?: Object): Row[] {
  return Array.isArray(value) ? value as Row[] : [];
}

function page(value: Object): Row[] {
  const list = object(value)['list'];
  if (!Array.isArray(list)) throw new VenueError('未获取到有效的场地列表');
  return list as Row[];
}

export class VenueData {
  static unwrap(body: string): Object {
    let raw: Object;
    try {
      raw = JSON.parse(body) as Object;
    } catch (_) {
      throw new VenueError('教务未返回有效列表，请重试或查看校方网页');
    }
    const row = object(raw);
    const code = field(row, ['code']);
    if (code === '401') throw new VenueError('请重新登录深圳教务');
    if (code === '403') throw new VenueError('当前账号无权访问场地借用');
    if ((code && code !== '0' && code !== '200') || row['success'] === false) {
      throw new VenueError('教务暂未开放此项服务');
    }
    return row['content'] ?? row['data'] ?? raw;
  }

  static role(value: Object): string {
    const code = typeof value === 'string' ? value.trim() : field(object(value), ['roleCode', 'rolecode', 'jsdm']);
    return /^\d{2}$/.test(code) ? code : '01';
  }

  static isOpen(value: Object): boolean {
    return value === '1' || value === 1 || value === true || field(object(value), ['kgzt']) === '1';
  }

  static calendar(times: Object, dates: Object, state: Object): VenueCalendar {
    const result = new VenueCalendar();
    for (const row of array(times)) {
      const section = Number(field(row, ['xj', 'jc']));
      if (Number.isInteger(section) && section > 0 && !result.periods.some(p => p.section === section)) {
        result.periods.push(new VenuePeriod(section, field(row, ['kssj']), field(row, ['jssj'])));
      }
    }
    result.periods.sort((a: VenuePeriod, b: VenuePeriod) => a.section - b.section);
    if (!result.periods.length) {
      for (let i = 1; i <= 12; i++) result.periods.push(new VenuePeriod(i, '', ''));
    }
    const bounds = array(dates)[0] ?? object(dates);
    result.start = field(bounds, ['ksrq']).slice(0, 10);
    result.end = field(bounds, ['jsrq']).slice(0, 10);
    result.open = VenueData.isOpen(state);
    return result;
  }

  static week(value: Object): string {
    const raw = Array.isArray(value) ? (value as Object[])[0] : value;
    const mask = typeof raw === 'string' ? raw.trim() : field(object(raw), ['zc']);
    if (!/^0*10*$/.test(mask) || mask.length > 34) throw new VenueError('所选日期未匹配到教学周，请核对学期和日期');
    return mask.padEnd(34, '0');
  }

  static rooms(value: Object, slot: VenueSlot, pageNo: number): VenueRooms {
    const rows = page(value);
    const result = new VenueRooms();
    const root = object(value);
    const pageSize = Number(field(root, ['pageSize'])) || rows.length;
    const total = Number(field(root, ['total']));
    result.hasMore = rows.length > 0 && (pageNo < Number(field(root, ['pages'])) || pageNo * pageSize < total);
    for (const row of rows) {
      const room = new VenueRoom();
      room.code = field(row, ['dm', 'cddm', 'id']);
      const mask = field(row, ['kxzc']);
      if (!room.code || field(row, ['kgzt']) === '0' ||
        (mask && (!/^[01]+$/.test(mask) || mask.charAt(slot.week.indexOf('1')) !== '1'))) continue;
      room.name = field(row, ['mc', 'cdmc']) || room.code;
      room.building = field(row, ['jxlmc', 'lhdm']);
      room.category = field(row, ['lbmc', 'cdlb']);
      room.seats = Number(field(row, ['zws'])) || 0;
      room.multimedia = field(row, ['sfdmt']) === '1';
      room.steps = field(row, ['sfjtjs']) === '1';
      result.rooms.push(room);
    }
    return result;
  }

  static applicant(value: Object): VenueApplicant {
    const row = object(value);
    const user = new VenueApplicant();
    user.code = field(row, ['yhdm', 'username', 'userCode', 'xh']);
    user.name = field(row, ['xm', 'userName', 'name']);
    user.english = field(row, ['xm_en', 'xmEn']);
    user.phone = field(row, ['lxdh', 'dh', 'sjh']);
    user.department = new VenueOption(field(row, ['bmdm', 'yxdm']), field(row, ['bmmc', 'yxmc']),
      field(row, ['bmmc_en', 'bmmcEn']));
    return user;
  }

  static choices(value: Object, teacher: boolean): VenueOption[] {
    const options: VenueOption[] = [];
    for (const row of page(value)) {
      const code = field(row, teacher ? ['zgh'] : ['yxdm', 'dm']);
      const name = field(row, teacher ? ['xm'] : ['yxmc', 'mc']);
      const note = teacher ? [field(row, ['glyxmc']), field(row, ['zcmc', 'gwmc'])].filter((v: string) => !!v).join(' · ') : '';
      if (code && name) options.push(new VenueOption(code, name, note));
    }
    return options;
  }

  static records(value: Object): VenueRecord[] {
    const result: VenueRecord[] = [];
    for (const row of page(value)) {
      const record = new VenueRecord();
      record.id = field(row, ['id']);
      if (!record.id) continue;
      record.status = field(row, ['yshjdztxsmc']) || (field(row, ['slsfytj']) === '1' ? '已提交' : '状态待核对');
      record.purpose = field(row, ['jyyy', 'yt']);
      const blocks = array(row['xuhs'] ?? row['XUHS'] ?? row['cdjymxlist']);
      const details: string[] = [];
      for (const block of blocks) {
        const slot = array(block['sjs'] ?? block['SJS'])[0] ?? block;
        const start = field(slot, ['ksjc']);
        const end = field(slot, ['jsjc']);
        const rooms = array(block['cds'] ?? block['CDS']).map(r => field(r, ['cdmc'])).join('、');
        if (!record.purpose) record.purpose = field(block, ['jyyy', 'yt']);
        details.push([field(block, ['ksrq']), start && end ? '第' + start + '–' + end + '节' : '',
          rooms || field(block, ['cdmc'])].filter((v: string) => !!v).join(' '));
      }
      record.hasDetails = details.some((text: string) => !!text);
      const created = field(row, ['sqsj']);
      record.time = record.hasDetails ? details.join('\n') : (created ? '申请时间 ' + created : '');
      result.push(record);
    }
    return result;
  }
}
