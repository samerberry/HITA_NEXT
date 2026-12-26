import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { FriendCodec, SharedTimetable } from './FriendCodec';

// Keep read-only friends out of the personal timetable, calendar, reminders and course statistics.
class SavedFriend {
  alias: string;
  token: string;
  imported: number;

  constructor(alias: string, token: string, imported: number) {
    this.alias = alias;
    this.token = token;
    this.imported = imported;
  }
}

export class FriendRecord {
  table: SharedTimetable;
  token: string;
  imported: number;

  constructor(table: SharedTimetable, token: string, imported: number) {
    this.table = table;
    this.token = token;
    this.imported = imported;
  }
}

export class FriendBook {
  private static readonly LIMIT: number = 20;
  private static writing: boolean = false;
  private path: string;
  private previous: string = '';

  constructor(filesDir: string) {
    this.path = filesDir + '/friend-timetables-v1.json';
  }

  private async read(): Promise<string> {
    if (!fileIo.accessSync(this.path)) return '';
    const stat = await fileIo.stat(this.path);
    if (stat.size > 1500000 || stat.size === 0) throw new Error('好友课表文件大小异常');
    return fileIo.readText(this.path);
  }

  async load(): Promise<FriendRecord[]> {
    const text = await this.read();
    const records: FriendRecord[] = [];
    const saved = (text ? JSON.parse(text) : []) as SavedFriend[];
    if (!Array.isArray(saved) || saved.length > FriendBook.LIMIT) throw new Error('好友列表格式错误');
    for (const row of saved) {
      if (typeof row.token !== 'string' || typeof row.alias !== 'string' || !Number.isSafeInteger(row.imported)) {
        throw new Error('好友记录无效');
      }
      const table = await FriendCodec.decode(row.token);
      const record = new FriendRecord(table, row.token, row.imported);
      FriendBook.check(records, record, row.alias, '');
      table.nickname = row.alias;
      records.push(record);
    }
    this.previous = text;
    return records;
  }

  static check(records: FriendRecord[], item: FriendRecord, alias: string, replaceId: string): void {
    if (!alias.trim() || alias !== alias.trim() || alias === '我' || Array.from(alias).length > 40 ||
      /[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(alias)) {
      throw new Error('请设置 1 至 40 字的备注，不能使用“我”');
    }
    if (replaceId && !records.some((r: FriendRecord) => r.table.shareId === replaceId)) {
      throw new Error('要更新的好友已移除');
    }
    if (!replaceId && records.length >= FriendBook.LIMIT) throw new Error('最多保存 20 张好友课表');
    for (const record of records) {
      if (record.table.shareId === replaceId) continue;
      if (record.table.shareId === item.table.shareId || record.token === item.token) {
        throw new Error('已添加过这份口令，可从好友详情更新');
      }
      if (record.table.nickname === alias) throw new Error('备注已使用，请换一个名称');
    }
  }

  async save(records: FriendRecord[]): Promise<void> {
    if (FriendBook.writing) throw new Error('正在保存好友课表');
    FriendBook.writing = true;
    const temp = this.path + '.tmp';
    try {
      if (await this.read() !== this.previous) throw new Error('好友课表已更新，请重新打开');
      const text = JSON.stringify(records.map((r: FriendRecord) =>
        new SavedFriend(r.table.nickname, r.token, r.imported)));
      const data = new util.TextEncoder().encodeInto(text);
      const file = await fileIo.open(temp, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        if (await fileIo.write(file.fd, data.buffer) !== data.byteLength) throw new Error('好友课表未完整保存');
      } finally {
        await fileIo.close(file);
      }
      await fileIo.rename(temp, this.path);
      this.previous = text;
    } finally {
      FriendBook.writing = false;
      try { if (fileIo.accessSync(temp)) fileIo.unlinkSync(temp); } catch (_) {}
    }
  }
}
