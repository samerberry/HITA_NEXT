import { CampusDirectory, ContactDepartment, ContactEntry, ContactHotline } from './CampusDirectory';

export class ContactResults {
  hotlines: ContactHotline[] = [];
  departments: ContactDepartment[] = [];
  entries: ContactEntry[] = [];
}

// 快捷事项常跨两个字段，甚至同一部门的不同窗口。只拆已知组合，不把中文逐字模糊匹配。
const SCENARIOS: Map<string, string[]> = new Map<string, string[]>([
  ['报警求助', ['报警', '求助']], ['报警值班', ['报警', '值班']],
  ['后勤报修', ['后勤', '报修']], ['水电暖报修', ['水电暖', '报修']],
  ['宿舍报修', ['物业', '报修']], ['宿舍公寓', ['宿舍', '公寓']],
  ['档案证明', ['档案', '证明']], ['选课排课', ['选课', '排课']],
  ['补办学生证', ['学生证']], ['校园网一卡通', ['校园网', '一卡通']],
  ['校医院急诊', ['校医院', '急诊']], ['心理咨询', ['心理', '咨询']],
  ['报销发票', ['报销', '发票']], ['财务报销', ['财务', '报销']],
  ['医保体检', ['医保', '体检']], ['医保报销', ['医保', '报销']]
]);

function compact(text: string): string {
  return text.normalize('NFKC').toLowerCase().replace(/[\s()\-‐‑–—·]/g, '')
    .replace(/校园一卡通|校园卡|饭卡/g, '一卡通').replace(/24小时/g, '24h');
}

class Match<T> {
  item: T;
  score: number;

  constructor(item: T, score: number) {
    this.item = item;
    this.score = score;
  }
}

function ranked<T>(matches: Match<T>[]): T[] {
  // 同分保留通讯录顺序，不改变原对象或目录中各部门的排列。
  return matches.sort((a: Match<T>, b: Match<T>) => b.score - a.score).map((match: Match<T>) => match.item);
}

class ContactQuery {
  value: string;
  parts: string[];
  teacher: string;
  number: string;
  latin: boolean;
  departmentName: boolean = false;

  constructor(text: string) {
    const input = compact(text).replace(/^(请问|我想咨询)/, '').replace(/(找谁|怎么办理|怎么联系|的电话|的联系方式)[?？]?$/, '');
    this.value = input.replace(/学生证补办/, '补办学生证').replace(/([0-9])室$/, '$1');
    this.parts = SCENARIOS.get(this.value) ?? [];
    this.teacher = this.value.endsWith('老师') ? this.value.slice(0, -2) : '';
    this.number = /^\+?\d{4,}$/.test(this.value) ? this.value.replace(/^(\+86|0086)/, '') : '';
    this.latin = /^[a-z]{2,}$/.test(this.value);
  }

  contact(phones: string[], email: string, office: string): number {
    if (this.teacher) return 0;
    const key = this.value;
    if (this.number.length >= 4) {
      for (const phone of phones) {
        const digits = phone.replace(/\D/g, '');
        if (digits === this.number || digits === '0' + this.number) return 160;
        if (digits.endsWith(this.number)) return 145;
      }
    }
    if (email && (key.includes('@') || /^[a-z][a-z0-9._]{3,}$/.test(key))) {
      const address = compact(email);
      if (address === key || address.split('@')[0] === key) return 150;
      if (key.includes('@') && key.length >= 4 && address.includes(key)) return 110;
    }
    const location = compact(office);
    if (location === key) return 145;
    // “图书馆”优先查图书馆业务，精确到“图书馆南一楼”再按办公地址检索。
    return !this.departmentName && key.length >= 2 && location.includes(key) ? 95 : 0;
  }

  name(person: string, pinyin: string, initials: string): number {
    if (person && person === this.value) return 170;
    if (this.teacher) return person.startsWith(this.teacher) ? 150 : 0;
    if (person && this.value.length === 1 && person.startsWith(this.value)) return 140;
    if (!this.latin) return 0;
    if (pinyin === this.value) return 145;
    if (initials === this.value) return 135;
    return this.value.length >= 3 && pinyin.startsWith(this.value) ? 100 : 0;
  }

  business(title: string, keywords: string[], detail: string, parent: string = ''): number {
    const key = this.value;
    if (this.teacher || key.includes('@') || key.length < 2 || /^\d{1,3}$/.test(key)) return 0;
    if (this.number) return this.number.length >= 7 && detail.includes(this.number) ? 80 : 0;
    if (title.split('|').includes(key)) return 140;
    if (keywords.includes(key)) return 130;
    if (title.includes(key)) return 115;
    if (keywords.some(word => word.includes(key))) return 105;
    if (detail.includes(key)) return 90;
    if (!this.parts.length) return 0;
    const fields = [title, detail, ...keywords].join('|');
    let own = 0;
    for (const part of this.parts) {
      if (fields.includes(part)) own++;
      else if (!parent.includes(part)) return 0;
    }
    if (!own || (parent && key === '档案证明' && !fields.includes('证明'))) return 0;
    const priority = fields.includes(this.parts[this.parts.length - 1]) ? 4 : 0;
    return (own === this.parts.length ? 85 : 55) + priority + this.parts.filter(part => keywords.includes(part)).length;
  }
}

function hotlineScore(query: ContactQuery, hotline: ContactHotline): number {
  const labels = [hotline.title];
  const notes = [hotline.subtitle, hotline.badge];
  const phones = [hotline.phone];
  for (const option of hotline.options) {
    labels.push(option.title);
    notes.push(option.subtitle);
    phones.push(option.phone);
  }
  return Math.max(query.contact(phones, '', hotline.officeLocation),
    query.business(compact(labels.join('|')), [], compact(notes.join('|'))));
}

export function searchContacts(directory: CampusDirectory, query: string, category: string = ''): ContactResults {
  const result = new ContactResults();
  const departments = directory.departments.filter(dept => !category || dept.category === category);
  const hotlines = directory.emergencyHotlines.filter(row => !category ||
    departments.some(dept => dept.id === row.departmentID));
  if (!query.trim()) {
    result.departments = departments;
    result.hotlines = hotlines;
    return result;
  }
  const search = new ContactQuery(query);
  if (!search.value) return result;
  search.departmentName = departments.some(dept =>
    compact(dept.name) === search.value || compact(dept.shortName) === search.value);
  const lines: Match<ContactHotline>[] = [];
  const offices: Match<ContactDepartment>[] = [];
  const people: Match<ContactEntry>[] = [];
  for (const line of hotlines) {
    const score = hotlineScore(search, line);
    if (score) lines.push(new Match(line, score));
  }
  for (const dept of departments) {
    const title = compact(dept.shortName + '|' + dept.name);
    const summary = compact(dept.summary);
    const keywords = dept.keywords.map(compact);
    const score = Math.max(search.name('', dept.pinyin, dept.initials),
      search.contact([dept.mainPhone], dept.email, dept.officeLocation), search.business(title, keywords, summary));
    if (score) offices.push(new Match(dept, score));
    const context = [title, ...keywords].join('|');
    const handlesScenario = keywords.includes(search.value) ||
      (search.parts.length > 0 && search.parts.every(part => keywords.includes(part)));
    const before = people.length;
    for (const entry of dept.entries) {
      const job = search.business(compact(entry.unit + '|' + entry.role), entry.keywords.map(compact),
        compact(entry.duties), context);
      const rank = Math.max(search.name(entry.person, entry.pinyin, entry.initials),
        search.contact(entry.phones, entry.email, entry.officeLocation), job && handlesScenario ? job + 36 : job);
      if (rank) people.push(new Match(entry, rank));
    }
    // 只有部门标注了该业务时，可给出目录中同号的公共窗口，绝不按部门给个人推定职责。
    if (before === people.length && dept.mainPhone && keywords.includes(search.value)) {
      const desk = dept.entries.find(entry => !entry.person && entry.phones.includes(dept.mainPhone));
      if (desk) people.push(new Match(desk, 40));
    }
  }
  result.hotlines = ranked(lines);
  result.departments = ranked(offices);
  result.entries = ranked(people);
  return result;
}
