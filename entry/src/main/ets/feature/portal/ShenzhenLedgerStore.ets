import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { EasCampus } from '../eas/EasSession';
import { CardTransaction, LedgerCheckpoint, ShenzhenLedger } from './ShenzhenLedger';

// A separate encrypted database keeps the ledger out of timetable exports and backups.
export class ShenzhenLedgerStore {
  private db: relationalStore.RdbStore | undefined = undefined;
  private student: string;
  private revision: number;
  private campus: EasCampus;

  constructor(student: string, revision: number, campus: EasCampus) {
    this.campus = campus;
    // Keep the existing keys for both campuses; only Shenzhen carries history across logins.
    this.student = campus === EasCampus.SHENZHEN ? student : campus.toLowerCase() + ':' + student;
    this.revision = revision;
  }

  async open(context: common.Context, ledger: ShenzhenLedger): Promise<void> {
    const config: relationalStore.StoreConfig = {
      name: 'shenzhen_card.db', securityLevel: relationalStore.SecurityLevel.S3, encrypt: true
    };
    const db = await relationalStore.getRdbStore(context, config);
    await db.executeSql('CREATE TABLE IF NOT EXISTS ledger (student TEXT NOT NULL, revision INTEGER NOT NULL, ' +
      'item TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(student, revision, item))');
    if (this.campus === EasCampus.SHENZHEN) {
      // Carry the entire checkpoint forward atomically. Late writes by an older login
      // still target its own revision and cannot overwrite the current ledger.
      await db.executeSql('UPDATE ledger SET revision = ? WHERE student = ? AND revision < ? AND revision = ' +
        '(SELECT MAX(revision) FROM ledger WHERE student = ? AND item = ?)',
        [this.revision, this.student, this.revision, this.student, 'state']);
    }
    const result = await db.querySql('SELECT item, payload FROM ledger WHERE student = ? AND revision = ?',
      [this.student, this.revision]);
    const rows: CardTransaction[] = [];
    let state: LedgerCheckpoint | undefined = undefined;
    try {
      while (result.goToNextRow()) {
        if (result.getString(0) === 'state') state = JSON.parse(result.getString(1)) as LedgerCheckpoint;
        else rows.push(JSON.parse(result.getString(1)) as CardTransaction);
      }
    } finally {
      result.close();
    }
    if (state) ledger.restore(state, rows);
    this.db = db;
  }

  async saveMonth(state: LedgerCheckpoint, rows: CardTransaction[]): Promise<void> {
    if (!this.db) throw new Error('账本未打开');
    const tx = await this.db.createTransaction();
    try {
      const sql = 'INSERT OR REPLACE INTO ledger (student, revision, item, payload) VALUES ';
      await tx.execute(sql + '(?, ?, ?, ?)', [this.student, this.revision, 'state', JSON.stringify(state)]);
      for (let start = 0; start < rows.length; start += 50) {
        const args: relationalStore.ValueType[] = [];
        const values: string[] = [];
        for (const row of rows.slice(start, start + 50)) {
          values.push('(?, ?, ?, ?)');
          args.push(this.student, this.revision, row.id, JSON.stringify(row));
        }
        await tx.execute(sql + values.join(','), args);
      }
      await tx.execute('DELETE FROM ledger WHERE student = ? AND revision < ?', [this.student, this.revision]);
      await tx.commit();
    } catch (error) {
      await tx.rollback();
      throw error as Error;
    }
  }

  async save(state: LedgerCheckpoint, rows: CardTransaction[]): Promise<void> {
    if (!this.db) throw new Error('账本未打开');
    const args: relationalStore.ValueType[] = [this.student, this.revision, 'state', JSON.stringify(state)];
    let values = '(?, ?, ?, ?)';
    for (const row of rows) {
      values += ', (?, ?, ?, ?)';
      args.push(this.student, this.revision, row.id, JSON.stringify(row));
    }
    const insert = 'INSERT OR REPLACE INTO ledger (student, revision, item, payload) VALUES ' + values;
    // Commit the cursor and all rows of this page in one atomic statement.
    await this.db.executeSql(insert, args);
  }
}
