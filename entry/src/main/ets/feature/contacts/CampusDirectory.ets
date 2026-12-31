import { UIContext } from '@kit.ArkUI';
import { util } from '@kit.ArkTS';
import { EasCampus } from '../eas/EasSession';

export interface ContactEntry {
  id: string;
  unit: string;
  person: string;
  role: string;
  duties: string;
  phones: string[];
  email: string;
  officeLocation: string;
  keywords: string[];
  pinyin: string;
  initials: string;
}

export interface ContactOption {
  id: string;
  title: string;
  subtitle: string;
  phone: string;
  externalURL: string;
}

export interface ContactHotline {
  id: string;
  title: string;
  subtitle: string;
  phone: string;
  badge: string;
  officeLocation: string;
  sourceURL: string;
  departmentID: string;
  options: ContactOption[];
}

interface ContactLink {
  title: string;
  subtitle: string;
  url: string;
}

export interface ContactDepartment {
  id: string;
  name: string;
  shortName: string;
  category: string;
  summary: string;
  officeLocation: string;
  mainPhone: string;
  email: string;
  sourceURL: string;
  accessNote: string;
  keywords: string[];
  entries: ContactEntry[];
  externalAction?: ContactLink;
  pinyin: string;
  initials: string;
}

export interface CampusDirectory {
  campus: string;
  campusTitle: string;
  areaCode: string;
  switchboard: string;
  address: string;
  postalCode: string;
  directoryURL: string;
  updatedAt: string;
  quickScenarios: string[];
  emergencyHotlines: ContactHotline[];
  departments: ContactDepartment[];
}

export class ContactCategory {
  key: string;
  title: string;

  constructor(key: string, title: string) {
    this.key = key;
    this.title = title;
  }
}

export const CONTACT_CATEGORIES: ContactCategory[] = [
  new ContactCategory('academic', '教务与招生'),
  new ContactCategory('studentAffairs', '学生工作与心理服务'),
  new ContactCategory('logisticsSecurity', '后勤、保卫与医疗'),
  new ContactCategory('financeAssets', '财务与资产'),
  new ContactCategory('itLibrary', '网络与图书馆'),
  new ContactCategory('administration', '行政与国际交流'),
  new ContactCategory('faculties', '学部与学院')
];

export const CONTACT_CAMPUSES: string[] = ['shenzhen', 'harbin', 'weihai'];
export const CONTACT_LABELS: string[] = ['深圳', '本部', '威海'];

export function contactCampusIndex(campus?: EasCampus): number {
  if (campus === EasCampus.BENBU) return 1;
  if (campus === EasCampus.WEIHAI) return 2;
  return 0;
}

// Only accept full numbers from the packaged directory. Never pass an extension or an MMI code to the dialer.
export function contactNumber(value: string): string {
  const digits = value.replace(/[\s-]/g, '');
  return /^(?:0\d{9,11}|1\d{10})$/.test(digits) ? digits : '';
}

export function entryHeading(entry: ContactEntry): string {
  return entry.person || entry.unit || entry.role || '服务窗口';
}

export function entryNote(entry: ContactEntry, department: string = ''): string {
  const heading = entryHeading(entry);
  return [department, entry.unit, entry.role].filter((item: string, index: number, all: string[]) =>
    !!item && item !== heading && all.indexOf(item) === index).join(' · ');
}

export class DirectorySource {
  private static last?: CampusDirectory;

  static async read(ui: UIContext, campus: string): Promise<CampusDirectory> {
    if (!CONTACT_CAMPUSES.includes(campus)) throw new Error('未知校区');
    if (DirectorySource.last?.campus === campus) return DirectorySource.last;
    const context = ui.getHostContext();
    if (!context) throw new Error('页面已关闭');
    let data: CampusDirectory;
    try {
      const bytes = await context.resourceManager.getRawFileContent('campus_contacts/' + campus + '.json');
      data = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(bytes)) as CampusDirectory;
    } catch (_) {
      throw new Error('校区通讯录不可用');
    }
    if (data.campus !== campus || !data.departments?.length || !data.emergencyHotlines?.length || !data.quickScenarios?.length) {
      throw new Error('校区通讯录不可用');
    }
    DirectorySource.last = data;
    return data;
  }

  // Routes carry only stable directory identifiers, never personal details or a dial string.
  static open(ui: UIContext, campus: string, id: string = '', fromDepartment: boolean = false): void {
    ui.getRouter().pushUrl({ url: 'pages/ContactDetailPage',
      params: { campus: campus, id: id, fromDepartment: fromDepartment } }).catch(() => {
      ui.getPromptAction().showToast({ message: '暂时无法打开联系方式' });
    });
  }
}

/** Resolve IDs within the active campus. Empty ID is the main switchboard. */
export class ContactCard {
  name: string = '';
  caption: string = '';
  description: string = '';
  phones: string[] = [];
  email: string = '';
  office: string = '';
  source: string = '';
  entries: ContactEntry[] = [];
  options: ContactOption[] = [];
  department?: ContactDepartment;

  // Prefer a labelled service option over displaying its number again in the header.
  primaryPhones(): string[] {
    return this.phones.filter((phone: string) => !this.options.some(option => option.phone === phone));
  }

  departmentPhone(): string {
    const phone = this.department?.mainPhone ?? '';
    return this.phones.includes(phone) || this.options.some(option => option.phone === phone) ? '' : phone;
  }

  static resolve(data: CampusDirectory, id: string): ContactCard | undefined {
    const card = new ContactCard();
    if (!id) {
      card.name = data.campusTitle;
      card.caption = '校区总机';
      card.office = data.address;
      card.phones = [data.switchboard];
      card.source = data.directoryURL;
      return card;
    }
    const line = data.emergencyHotlines.find(row => row.id === id);
    if (line) {
      card.name = line.title;
      card.description = line.subtitle;
      card.phones = line.phone ? [line.phone] : [];
      card.office = line.officeLocation;
      card.source = line.sourceURL;
      card.options = line.options;
      card.department = data.departments.find(dept => dept.id === line.departmentID);
      return card;
    }
    for (const dept of data.departments) {
      if (dept.id === id) {
        card.name = dept.name;
        card.caption = dept.summary;
        card.description = dept.accessNote;
        card.office = dept.officeLocation;
        card.phones = dept.mainPhone ? [dept.mainPhone] : [];
        card.email = dept.email;
        card.source = dept.sourceURL;
        card.entries = dept.entries;
        const link = dept.externalAction;
        if (link) {
          card.options = [{ id: dept.id, title: link.title, subtitle: link.subtitle, phone: '', externalURL: link.url }];
        }
        return card;
      }
      const entry = dept.entries.find(row => row.id === id);
      if (entry) {
        card.name = entryHeading(entry);
        card.caption = entryNote(entry, dept.shortName);
        card.description = entry.duties;
        card.office = entry.officeLocation;
        card.phones = entry.phones;
        card.email = entry.email;
        card.source = dept.sourceURL;
        // The office's main number may be useful, but is never shown as this person's direct line.
        card.department = dept;
        return card;
      }
    }
    return undefined;
  }
}
