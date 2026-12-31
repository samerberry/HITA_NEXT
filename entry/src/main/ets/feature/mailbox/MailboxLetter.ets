export const SZ_SITE: string = 'https://www.hitsz.edu.cn';
export const SZ_FORM: string = SZ_SITE + '/ldxx/main.htm';
export const HIT_MAILBOX: string = 'https://www.hit.edu.cn/ldxx/list.htm';
export const WH_MAILBOX: string = 'http://box.hitwh.edu.cn/';
export const WH_VPN: string = 'https://webvpn.hitwh.edu.cn/';
export const WH_OFFICE: string = '0631-5687002';

export class MailboxOptions {
  topics: string[] = ['咨询', '求助', '感谢/表扬', '建议', '投诉', '其他诉求'];
  senders: string[] = ['学生', '学生家长', '教职工', '校外人员'];
}

export function mailboxChoices(text: string): string[] {
  const rows = JSON.parse(text.trim()) as Object[];
  if (!Array.isArray(rows)) return [];
  const result: string[] = [];
  for (const row of rows) {
    if (!row) continue;
    const fields = row as Record<string, string>;
    const value = typeof row === 'string' ? row : fields['value'] ?? fields['code'] ?? fields['name'] ?? fields['label'];
    if (typeof value === 'string' && value.trim() && !result.includes(value.trim())) result.push(value.trim());
  }
  return result;
}

export function validMailboxPhone(value: string): boolean {
  return /^1[1-9]\d{9}$/.test(value.trim());
}

// Deliberately separate SMS code, cookies and submission payload from persistent letter data.
export class MailboxContact {
  name: string = '';
  gender: string = '0';
  email: string = '';
  phone: string = '';
  sender: string = '学生';

  fill(source: MailboxContact): void {
    this.name = source.name;
    this.gender = source.gender;
    this.email = source.email;
    this.phone = source.phone;
    this.sender = source.sender;
  }
}

export class MailboxLetter extends MailboxContact {
  id: string = '';
  updated: number = 0;
  title: string = '';
  content: string = '';
  topic: string = '咨询';
  secretary: boolean = false;

  static copy(source: MailboxLetter): MailboxLetter {
    const copy = new MailboxLetter();
    copy.id = source.id;
    copy.updated = source.updated;
    copy.fill(source);
    copy.title = source.title;
    copy.content = source.content;
    copy.topic = source.topic;
    copy.secretary = source.secretary;
    return copy;
  }

  empty(): boolean {
    return !this.title.trim() && !this.content.trim() && !this.name.trim() && !this.phone.trim() && !this.email.trim();
  }

  issue(options: MailboxOptions): string {
    if (!this.title.trim() || this.title.trim().length > 255) return '请填写 255 字以内的主题';
    if (!this.content.trim() || this.content.trim().length > 65535) return '请填写 65535 字以内的正文';
    if (!options.topics.includes(this.topic)) return '请选择信件类别';
    if (!this.name.trim() || this.name.trim().length > 50) return '请填写 50 字以内的真实姓名';
    if (!['0', '1'].includes(this.gender)) return '请选择称谓';
    if (!options.senders.includes(this.sender)) return '请选择来信人身份';
    if (this.email.trim().length > 50 ||
      !/^\w+([.-]\w+)*@[a-z0-9]+([.-][a-z0-9]+)*\.[a-z0-9]+$/i.test(this.email.trim())) return '请填写有效邮箱';
    if (!validMailboxPhone(this.phone)) return '请填写 11 位手机号码';
    return '';
  }

  address(): string {
    return this.secretary ? 'sjxx@hit.edu.cn' : 'xzxx@hit.edu.cn';
  }

  mailto(): string {
    const fields: string[] = [];
    const subject = this.title.replace(/[\r\n]+/g, ' ').trim();
    if (subject) fields.push('subject=' + encodeURIComponent(subject));
    if (this.content.trim()) fields.push('body=' + encodeURIComponent(this.content.trim()));
    return 'mailto:' + this.address() + (fields.length ? '?' + fields.join('&') : '');
  }

  payload(): string {
    // The official Chinese form supplies these constants and does not accept an SMS code in commit.rst.
    const body: Record<string, Object> = {
      'leaderName': '书记', 'title': this.title.trim(), 'senderName': this.name.trim(), 'gender': this.gender,
      'senderEmail': this.email.trim(), 'senderPhone': this.phone.trim(), 'content': this.content.trim(),
      'newType': this.topic, 'fromType': this.sender, 'localeCH': true
    };
    return JSON.stringify(body);
  }
}
