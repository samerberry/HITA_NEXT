import { common } from '@kit.AbilityKit';
import { buffer, util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { EasSession } from '../eas/EasSession';
import { MailboxContact, MailboxLetter } from './MailboxLetter';

export class MailboxFolder {
  active: string = '';
  drafts: MailboxLetter[] = [];
  sent: MailboxLetter[] = [];
  contacts: MailboxContact[] = [];

  current(): MailboxLetter {
    const item = this.drafts.find(letter => letter.id === this.active);
    return item ? MailboxLetter.copy(item) : new MailboxLetter();
  }

  save(letter: MailboxLetter): void {
    this.drafts = this.drafts.filter(item => item.id !== letter.id);
    if (letter.empty()) {
      this.active = '';
      return;
    }
    if (!letter.id) letter.id = util.generateRandomUUID();
    letter.updated = Date.now();
    this.active = letter.id;
    this.drafts.unshift(MailboxLetter.copy(letter));
  }

  delivered(letter: MailboxLetter): void {
    this.drafts = this.drafts.filter(item => item.id !== letter.id);
    this.active = '';
    const record = MailboxLetter.copy(letter);
    record.id = util.generateRandomUUID();
    record.updated = Date.now();
    this.sent.unshift(record);
  }

  remember(source: MailboxContact): void {
    const contact = new MailboxContact();
    contact.fill(source);
    contact.name = contact.name.trim();
    contact.email = contact.email.trim();
    contact.phone = contact.phone.trim();
    this.contacts = this.contacts.filter(row => row.phone !== contact.phone || row.name !== contact.name);
    this.contacts.unshift(contact);
  }
}

// One sandbox file per account and destination. Preference values cannot hold the full 65,535-character form.
export class MailboxStore {
  private owner: string = '';
  private folders: MailboxFolder[] = [new MailboxFolder(), new MailboxFolder()];
  private failures: boolean[] = [false, false];

  async init(context: common.Context, session?: EasSession): Promise<void> {
    if (!session) {
      this.owner = context.filesDir + '/mailbox-v1-guest';
      return;
    }
    try {
      const identity = session.demoMode ? '' : session.stuId.trim() || session.username.trim();
      if (!identity && !session.demoMode) return;
      const scope = JSON.stringify([session.campus, session.demoMode, identity]);
      if (canIUse('SystemCapability.Security.CryptoFramework.MessageDigest')) {
        const digest = cryptoFramework.createMd('SHA256');
        await digest.update({ data: new util.TextEncoder().encodeInto(scope) });
        const bytes = (await digest.digest()).data;
        if (bytes.length === 32) this.owner = context.filesDir + '/mailbox-v1-' + buffer.from(bytes).toString('hex');
      }
    } catch (_) {
      // Stay in memory rather than falling back to another account or the shared guest file.
    }
  }

  private path(index: number): string {
    return this.owner + (index === 0 ? '-shenzhen' : '-harbin') + '.json';
  }

  folder(index: number): MailboxFolder {
    return this.folders[index];
  }

  load(index: number): boolean {
    if (!this.owner) return false;
    try {
      const path = this.path(index);
      if (fileIo.accessSync(path)) {
        const stored = JSON.parse(fileIo.readTextSync(path)) as MailboxFolder;
        const folder = new MailboxFolder();
        folder.active = stored.active;
        folder.drafts = stored.drafts.map(item => MailboxLetter.copy(item));
        folder.sent = stored.sent.map(item => MailboxLetter.copy(item));
        for (const item of stored.contacts) {
          const contact = new MailboxContact();
          contact.fill(item);
          folder.contacts.push(contact);
        }
        this.folders[index] = folder;
      }
      return true;
    } catch (_) {
      this.failures[index] = true;
      return false;
    }
  }

  flush(index: number): boolean {
    if (!this.owner || this.failures[index]) return false;
    const path = this.path(index);
    const temp = path + '.tmp';
    try {
      const data = new util.TextEncoder().encodeInto(JSON.stringify(this.folders[index]));
      const file = fileIo.openSync(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        if (fileIo.writeSync(file.fd, data.buffer) !== data.byteLength) return false;
      } finally {
        fileIo.closeSync(file);
      }
      fileIo.renameSync(temp, path);
      return true;
    } catch (_) {
      return false;
    } finally {
      try { if (fileIo.accessSync(temp)) fileIo.unlinkSync(temp); } catch (_) {}
    }
  }
}
