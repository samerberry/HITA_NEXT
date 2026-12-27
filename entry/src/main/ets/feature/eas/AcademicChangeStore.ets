import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { newId } from '../../common/model/timetable/TimetableModels';
import { TimetableHistoryAccount } from '../timetable/data/TimetableHistoryAccount';
import { EasSession } from './EasSession';
import { EasSessionStore } from './EasSessionStore';
import { EasTermItem } from './model/EasModels';
import { AcademicChange, AcademicChanges, AcademicReading } from './data/AcademicChanges';

const MAX_BYTES = 1024 * 1024;

/** 只保留各查询范围最近一次完整的结果摘要。缓存失效后重新建立基线。 */
export class AcademicChangeStore {
  private static parse(raw: string): AcademicReading[] | undefined {
    try {
      const rows = JSON.parse(raw) as AcademicReading[];
      if (Array.isArray(rows) && rows.every(row => !!row && typeof row.key === 'string' &&
        typeof row.title === 'string' && typeof row.value === 'string' && typeof row.room === 'string')) return rows;
    } catch (_) {}
    return undefined;
  }

  private static async write(path: string, text: string, active: () => boolean): Promise<boolean> {
    const data = new util.TextEncoder().encodeInto(text);
    if (data.byteLength > MAX_BYTES || !active()) return false;
    const temp = path + '.' + newId() + '.tmp';
    try {
      const file = await fileIo.open(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        if (await fileIo.write(file.fd, data.buffer) !== data.byteLength) return false;
      } finally {
        await fileIo.close(file);
      }
      if (!active()) return false;
      fileIo.renameSync(temp, path);
      return true;
    } catch (_) {
      return false;
    } finally {
      try { if (fileIo.accessSync(temp)) fileIo.unlinkSync(temp); } catch (_) {}
    }
  }

  static async record(context: common.Context, session: EasSession, term: EasTermItem, kind: string,
    rows: AcademicReading[], active: () => boolean): Promise<AcademicChange[]> {
    if (!active() || session.demoMode || (!session.stuId && !session.username)) return [];
    try {
      const owner = await TimetableHistoryAccount.key(session);
      if (!owner || !active()) return [];
      const scope = [session.campus, session.getStudentType(), term.yearCode, term.termCode, kind];
      const path = context.cacheDir + '/academic-v1-' + owner + '-' + encodeURIComponent(JSON.stringify(scope)) + '.json';
      const before = fileIo.accessSync(path) && (await fileIo.stat(path)).size <= MAX_BYTES ?
        AcademicChangeStore.parse(await fileIo.readText(path)) : undefined;
      const current = await EasSessionStore.getInstance().load(session.campus);
      if (!active() || !current || current.demoMode || current.loginExpired || !current.isLogin() ||
        current.sessionGeneration !== session.sessionGeneration || current.getStudentType() !== session.getStudentType() ||
        (current.stuId.trim() || current.username.trim()) !== (session.stuId.trim() || session.username.trim())) return [];
      const text = JSON.stringify(rows);
      if (before && JSON.stringify(before) === text) return [];
      const changes = before ? AcademicChanges.compare(before, rows, kind === 'EXAM') : [];
      return await AcademicChangeStore.write(path, text, active) ? changes : [];
    } catch (_) {
      // 本机缓存不可用时，仍正常展示本次的教务结果。
      return [];
    }
  }
}
