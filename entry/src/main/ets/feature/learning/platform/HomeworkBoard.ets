import { LearningTask } from '../../../common/model/learning/LearningTask';
import { HomeworkFailure, HomeworkItem, HomeworkSnapshot } from './HomeworkTypes';

export const HOMEWORK_SOURCES: string[] = ['genius', 'grader', 'rain'];

export function platformName(platform: string): string {
  if (platform === 'genius') return 'GeniusTA';
  if (platform === 'grader') return 'Grader';
  return platform === 'rain' ? '雨课堂' : '';
}

/** 只持久化作业摘要和随机连接标识。凭据、账号和登录网址不参与课表与待办备份。 */
export class HomeworkBoard {
  platform: string;
  binding: string;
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
    const rows = new Map<string, HomeworkItem>();
    for (const item of snapshot.items) {
      if (!HomeworkBoard.valid(item) || rows.has(item.id)) throw new HomeworkFailure('format');
      rows.set(item.id, item);
    }
    // 成功读取的课程以最新列表为准，包括交完后返回空数组的情况。
    const failed = new Set<string>(snapshot.failedCourses);
    if (previous && previous.platform === platform && previous.binding === binding && failed.size > 0) {
      for (const old of previous.items) {
        if (failed.has(old.courseId) && !rows.has(old.id)) rows.set(old.id, old);
      }
    }
    return new HomeworkBoard(platform, binding, Date.now(), Array.from(rows.values()), failed.size ? 'partial' : '');
  }

  static tasks(boards: HomeworkBoard[]): LearningTask[] {
    const tasks: LearningTask[] = [];
    for (const board of boards) {
      for (const item of board.items) {
        const task = new LearningTask();
        task.id = 'remote-' + board.platform + '-' + board.binding + '-' + item.id;
        task.title = item.title;
        task.courseName = item.course;
        task.dueAt = item.dueAt;
        task.platform = board.platform;
        task.platformKind = item.assessment ?? '';
        task.platformLink = item.link;
        task.createdAt = board.updatedAt;
        task.updatedAt = board.updatedAt;
        tasks.push(task);
      }
    }
    return tasks;
  }
}
