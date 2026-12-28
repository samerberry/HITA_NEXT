import { LearningTask, LearningTaskRules } from '../../../common/model/learning/LearningTask';
import { HomeworkFailure, HomeworkItem, HomeworkSnapshot } from './HomeworkTypes';

export const HOMEWORK_SOURCES: string[] = ['genius', 'grader', 'rain'];
export const HOMEWORK_REMINDER_MINUTES: number[] = [0, 15, 60, 180, 1440];

export function platformName(platform: string): string {
  if (platform === 'genius') return 'GeniusTA';
  if (platform === 'grader') return 'Grader';
  return platform === 'rain' ? '雨课堂' : '';
}

/** 只持久化作业摘要和随机连接标识。凭据、账号和登录网址不参与课表与待办备份。 */
export class HomeworkBoard {
  platform: string;
  binding: string;
  // 凭据重存会轮换 binding。同一账号的任务沿用首次随机标识，使已触发的提醒仍可识别。
  taskScope?: string;
  updatedAt: number;
  items: HomeworkItem[];
  warning: string;
  parts: number = 0;

  constructor(platform: string, binding: string, updatedAt: number, items: HomeworkItem[], warning: string = '') {
    this.platform = platform;
    this.binding = binding;
    this.updatedAt = updatedAt;
    this.items = items;
    this.warning = warning;
  }

  static decode(raw: string): HomeworkBoard | undefined {
    try {
      const board = JSON.parse(raw) as HomeworkBoard;
      if (!HOMEWORK_SOURCES.includes(board.platform) || typeof board.binding !== 'string' || !board.binding ||
        (board.taskScope !== undefined && (typeof board.taskScope !== 'string' || !board.taskScope)) ||
        !Number.isInteger(board.parts) || board.parts < 1 || board.parts > 24 || !Number.isFinite(board.updatedAt) ||
        !Array.isArray(board.items) || !board.items.every(HomeworkBoard.valid)) return undefined;
      return board;
    } catch (_) {
      return undefined;
    }
  }

  private static valid(item: HomeworkItem): boolean {
    return !!item && typeof item.id === 'string' && item.id.length > 0 && typeof item.courseId === 'string' &&
      typeof item.title === 'string' && item.title.trim().length > 0 && typeof item.course === 'string' &&
      Number.isSafeInteger(item.dueAt) && item.dueAt >= 0 && item.dueAt <= 8640000000000000 &&
      typeof item.link === 'string';
  }

  static merge(platform: string, binding: string, snapshot: HomeworkSnapshot, previous?: HomeworkBoard): HomeworkBoard {
    if (!snapshot.accountId || !HOMEWORK_SOURCES.includes(platform) || !binding) throw new HomeworkFailure('format');
    const same = previous && previous.platform === platform && previous.binding === binding ? previous : undefined;
    const oldItems = new Map<string, HomeworkItem>();
    if (same) {
      for (const old of same.items) oldItems.set(old.id, old);
    }
    const rows = new Map<string, HomeworkItem>();
    const now = Date.now();
    for (const item of snapshot.items) {
      if (!HomeworkBoard.valid(item) || rows.has(item.id)) throw new HomeworkFailure('format');
      // 学校可能调整截止时间，保留提前量而非绝对时间。远端数据不能擅自开启提醒。
      const old = oldItems.get(item.id);
      const saved = new HomeworkItem(item.id, item.title, item.course, item.dueAt, item.courseId, item.link);
      saved.assessment = item.assessment;
      const sameTask = old && old.courseId === item.courseId && old.assessment === item.assessment ? old : undefined;
      const unchanged = sameTask && sameTask.dueAt === item.dueAt ? sameTask : undefined;
      saved.reminderMinutes = sameTask?.reminderMinutes;
      // “收起”只对当前账号的本次截止有效。老师改期后恢复显示和原提醒提前量。
      if (unchanged?.hidden === true) saved.hidden = true;
      if (item.checkPending) saved.checkPending = true;
      saved.checkedAt = item.checkPending ? (unchanged?.checkedAt ?? 0) : now;
      rows.set(item.id, saved);
    }
    // 成功读取的课程以最新列表为准，包括交完后返回空数组的情况。
    const failed = new Set<string>(snapshot.failedCourses);
    if (same && failed.size > 0) {
      for (const old of same.items) {
        if (failed.has(old.courseId) && !rows.has(old.id)) {
          // 只沿用上一次成功核对的时间，不把本批其他课程的刷新时间算到这里。
          const retained = new HomeworkItem(old.id, old.title, old.course, old.dueAt, old.courseId, old.link);
          retained.assessment = old.assessment;
          retained.reminderMinutes = old.reminderMinutes;
          retained.hidden = old.hidden;
          retained.checkedAt = old.checkedAt;
          retained.checkPending = true;
          rows.set(old.id, retained);
        }
      }
    }
    const board = new HomeworkBoard(platform, binding, now, Array.from(rows.values()), failed.size ? 'partial' : '');
    if (same) board.taskScope = same.taskScope ?? same.binding;
    return board;
  }

  static taskId(board: HomeworkBoard, item: HomeworkItem): string {
    return 'remote-' + board.platform + '-' + (board.taskScope ?? board.binding) + '-' + item.id;
  }

  static activeItems(board: HomeworkBoard, now: number, hidden: boolean = false): HomeworkItem[] {
    return board.items.filter(item => {
      const expiry = LearningTaskRules.assessmentExpiry(board.platform, item.assessment ?? '', item.dueAt);
      return (item.hidden === true) === hidden && (!expiry || expiry > now);
    });
  }

  static tasks(boards: HomeworkBoard[], now: number = Date.now(), hidden: boolean = false): LearningTask[] {
    const tasks: LearningTask[] = [];
    for (const board of boards) {
      for (const item of HomeworkBoard.activeItems(board, now, hidden)) {
        const task = new LearningTask();
        task.id = HomeworkBoard.taskId(board, item);
        task.title = item.title;
        task.courseName = item.course;
        task.dueAt = item.dueAt;
        if (!hidden && item.dueAt > 0 && item.reminderMinutes !== undefined && HOMEWORK_REMINDER_MINUTES.includes(item.reminderMinutes)) {
          task.remindAt = Math.max(0, item.dueAt - item.reminderMinutes * 60000);
        }
        task.platform = board.platform;
        task.platformKind = item.assessment ?? '';
        task.platformCourseId = item.courseId;
        task.platformCheckedAt = item.checkedAt ?? 0;
        task.platformCheckPending = !task.platformCheckedAt || !!item.checkPending || (!!board.warning && board.warning !== 'partial');
        task.platformLink = item.link;
        task.createdAt = board.updatedAt;
        task.updatedAt = board.updatedAt;
        tasks.push(task);
      }
    }
    return tasks;
  }
}
