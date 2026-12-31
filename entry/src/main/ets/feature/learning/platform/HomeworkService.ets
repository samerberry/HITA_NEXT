import { RdbHelper } from '../../../common/db/RdbHelper';
import { LearningTask, LearningTaskRules, PlatformCourseLink } from '../../../common/model/learning/LearningTask';
import { newId } from '../../../common/model/timetable/TimetableModels';
import { GeniusTa } from './GeniusTa';
import { Grader } from './Grader';
import { RainClass } from './RainClass';
import { HomeworkAuth, HomeworkFailure, HomeworkItem, HomeworkSnapshot } from './HomeworkTypes';
import { HOMEWORK_REMINDER_MINUTES, HOMEWORK_SOURCES, HomeworkBoard } from './HomeworkBoard';
import { HomeworkTransport } from './HomeworkTransport';
import { HomeworkVault } from './HomeworkVault';

const AUTO_REFRESH_MS: number = 10 * 60 * 1000;

export function homeworkMessage(reason: string, platform: string, connecting: boolean = false): string {
  if (reason === 'auth') {
    if (connecting) return platform === 'genius' ? '请检查账号和密码' : '请完成网页登录后重新读取';
    return '登录已过期，请重新连接';
  }
  if (reason === 'limit') return '请求频繁，请稍后刷新';
  if (reason === 'partial') return '部分课程未更新';
  if (reason === 'storage') return '本机存储不可用，请解锁后重试';
  if (reason === 'access') return '课程暂时无法访问';
  if (reason === 'network') {
    return platform === 'genius' ? '连接失败，请检查深圳校园网或学校 VPN' : '网络请求失败，请稍后重试';
  }
  if (reason === 'busy') return '正在同步，请稍后再试';
  return '平台数据读取失败，请稍后重试';
}

export class HomeworkService {
  private static running = new Set<string>();
  private static attempted = new Map<string, number>();

  static reason(error: Error): string {
    return error instanceof HomeworkFailure ? error.reason : 'storage';
  }

  static canOpen(platform: string, url: string): boolean {
    if (platform === 'genius') return url === GeniusTa.ORIGIN + '/';
    if (platform === 'rain') return url === RainClass.LOGIN_URL;
    if (platform !== 'grader') return false;
    return (url.startsWith(Grader.DIRECT + '/') || url.startsWith(Grader.GATEWAY + '/')) &&
      /^\/courses\/\d+\/?$/.test(url.substring(url.indexOf('/', 8)));
  }

  static async boards(): Promise<HomeworkBoard[]> {
    return RdbHelper.getInstance().getHomeworkBoards();
  }

  private static async current(platform: string): Promise<HomeworkBoard | undefined> {
    return (await HomeworkService.boards()).find(board => board.platform === platform);
  }

  private static async read(auth: HomeworkAuth, active: () => boolean): Promise<HomeworkSnapshot> {
    const http = new HomeworkTransport(auth.origin, active);
    let snapshot: HomeworkSnapshot;
    if (auth.platform === 'genius') snapshot = await GeniusTa.read(auth, http);
    else if (auth.platform === 'grader') snapshot = await Grader.read(auth, http);
    else if (auth.platform === 'rain') snapshot = await RainClass.read(auth, http);
    else throw new HomeworkFailure('access');
    if (!snapshot.accountId || (auth.accountId && snapshot.accountId !== auth.accountId)) {
      throw new HomeworkFailure('auth');
    }
    return snapshot;
  }

  // 登录、刷新、断开互斥，但不阻塞其他来源。并发进入同一平台不重复发起请求。
  private static async run(platform: string, work: () => Promise<void>): Promise<void> {
    await HomeworkService.runForPlatforms([platform], work);
  }

  private static async runForPlatforms(platforms: string[], work: () => Promise<void>): Promise<void> {
    for (const platform of platforms) {
      if (!HOMEWORK_SOURCES.includes(platform)) throw new HomeworkFailure('access');
      if (HomeworkService.running.has(platform)) throw new HomeworkFailure('busy');
    }
    for (const platform of platforms) HomeworkService.running.add(platform);
    try {
      await work();
    } finally {
      for (const platform of platforms) HomeworkService.running.delete(platform);
    }
  }

  static async connectGenius(user: string, password: string, active: () => boolean): Promise<void> {
    await HomeworkService.run('genius', async () => {
      const auth = await GeniusTa.login(user, password, new HomeworkTransport(GeniusTa.ORIGIN, active));
      await HomeworkService.bind(auth, active);
    });
  }

  static async connectWeb(auth: HomeworkAuth, active: () => boolean): Promise<void> {
    if (auth.platform !== 'grader' && auth.platform !== 'rain') throw new HomeworkFailure('access');
    await HomeworkService.run(auth.platform, () => HomeworkService.bind(auth, active));
  }

  private static async bind(auth: HomeworkAuth, active: () => boolean): Promise<void> {
    const platform = auth.platform;
    const previous = await HomeworkService.current(platform);
    const snapshot = await HomeworkService.read(auth, active);
    if (!active()) throw new HomeworkFailure('cancel');
    auth.accountId = snapshot.accountId;
    // 仅核实为同一账号时才沿用课程关联、本机收起、提醒及上次核对记录。
    let same = false;
    if (previous) {
      try {
        const old = await HomeworkVault.read(previous.binding, previous.parts);
        same = old.platform === platform && old.accountId === auth.accountId;
      } catch (_) {}
    }
    const binding = newId();
    const board = HomeworkBoard.merge(platform, previous && same ? previous.binding : binding, snapshot, previous);
    board.binding = binding;
    if (!active()) throw new HomeworkFailure('cancel');
    board.parts = await HomeworkVault.save(binding, auth);
    try {
      if (!active()) throw new HomeworkFailure('cancel');
      await RdbHelper.getInstance().storeHomeworkBoard(board);
    } catch (error) {
      await HomeworkVault.remove(binding, board.parts);
      throw error as Error;
    }
    if (previous) {
      try { await HomeworkVault.remove(previous.binding, previous.parts); } catch (_) {}
    }
  }

  static async refresh(platform: string, automatic: boolean = false): Promise<void> {
    await HomeworkService.run(platform, async () => {
      const board = await HomeworkService.current(platform);
      if (!board) return;
      const now = Date.now();
      if (automatic && (board.warning === 'auth' || now - Math.max(board.updatedAt,
        HomeworkService.attempted.get(platform) ?? 0) < AUTO_REFRESH_MS)) return;
      HomeworkService.attempted.set(platform, now);
      let updated: HomeworkBoard;
      try {
        const auth = await HomeworkVault.read(board.binding, board.parts);
        if (auth.platform !== platform) throw new HomeworkFailure('auth');
        const snapshot = await HomeworkService.read(auth, () => true);
        updated = HomeworkBoard.merge(platform, board.binding, snapshot, board);
        updated.parts = board.parts;
      } catch (error) {
        const reason = HomeworkService.reason(error as Error);
        if (board.warning !== reason) {
          board.warning = reason;
          await RdbHelper.getInstance().storeHomeworkBoard(board);
        }
        throw error as Error;
      }
      await RdbHelper.getInstance().storeHomeworkBoard(updated);
    });
  }

  static async setReminder(platform: string, taskId: string, dueAt: number, minutes?: number, courseId?: string): Promise<void> {
    await HomeworkService.run(platform, async () => {
      const board = await HomeworkService.current(platform);
      if (!board) throw new HomeworkFailure('changed');
      const item = board.items.find(row => HomeworkBoard.taskId(board, row) === taskId);
      if (!item || item.hidden || item.dueAt !== dueAt || (courseId !== undefined && item.courseId !== courseId)) {
        throw new HomeworkFailure('changed');
      }
      if (minutes !== undefined && (!HOMEWORK_REMINDER_MINUTES.includes(minutes) ||
        item.dueAt - minutes * 60000 <= Date.now())) throw new HomeworkFailure('time');
      item.reminderMinutes = minutes;
      await RdbHelper.getInstance().storeHomeworkBoard(board);
    });
  }

  static async setCourse(task: LearningTask, target?: PlatformCourseLink): Promise<void> {
    await HomeworkService.run(task.platform, async () => {
      const board = await HomeworkService.current(task.platform);
      if (!board || !task.platformCourseId.trim()) throw new HomeworkFailure('changed');
      const item = board.items.find(row => HomeworkBoard.taskId(board, row) === task.id);
      const links = board.courseLinks ?? [];
      const current = links.find(link => link.courseId === task.platformCourseId);
      const before = task.platformCourseLink;
      if (!item || item.hidden || item.courseId !== task.platformCourseId || item.dueAt !== task.dueAt ||
        (item.assessment ?? '') !== task.platformKind || item.title !== task.title ||
        current?.subjectId !== before?.subjectId || current?.timetableId !== before?.timetableId ||
        current?.timetableCode !== before?.timetableCode) throw new HomeworkFailure('changed');
      const next = links.filter(link => link.courseId !== item.courseId);
      if (target) {
        if (board.warning === 'auth') throw new HomeworkFailure('auth');
        const data = await RdbHelper.getInstance().getLearningContext();
        if (target.courseId !== item.courseId ||
          !data.timetables.some(table => table.id === target.timetableId && table.code === target.timetableCode) ||
          !data.subjects.some(subject => subject.timetableId === target.timetableId && subject.id === target.subjectId &&
            subject.code === target.subjectCode && subject.name === target.subjectName)) throw new HomeworkFailure('course');
        next.push(target);
      }
      if (LearningTaskRules.platformExpired(task, Date.now())) throw new HomeworkFailure('changed');
      board.courseLinks = next;
      await RdbHelper.getInstance().storeHomeworkBoard(board);
    });
  }

  static async setHidden(task: LearningTask, hidden: boolean): Promise<void> {
    await HomeworkService.setHiddenBatch([task], hidden);
  }

  static async setHiddenBatch(tasks: LearningTask[], hidden: boolean): Promise<void> {
    if (!tasks.length) return;
    const platforms = Array.from(new Set<string>(tasks.map(task => task.platform)));
    await HomeworkService.runForPlatforms(platforms, async () => {
      const boards = (await HomeworkService.boards()).filter(board => platforms.includes(board.platform));
      const items = new Map<string, HomeworkItem>();
      for (const board of boards) {
        for (const row of board.items) items.set(HomeworkBoard.taskId(board, row), row);
      }
      const now = Date.now();
      const changed = new Set<string>();
      for (const task of tasks) {
        const item = items.get(task.id);
        if (!item || !task.id.startsWith('remote-' + task.platform + '-') || item.courseId !== task.platformCourseId ||
          (item.assessment ?? '') !== task.platformKind || item.dueAt !== task.dueAt ||
          item.title !== task.title || LearningTaskRules.platformExpired(task, now)) throw new HomeworkFailure('changed');
        if ((item.hidden === true) === hidden) continue;
        item.hidden = hidden;
        changed.add(task.platform);
        // 恢复时仅重排未来的提醒，避免补发收起期间错过或已响过的提醒。
        if (!hidden && item.reminderMinutes !== undefined && item.dueAt - item.reminderMinutes * 60000 <= now) {
          item.reminderMinutes = undefined;
        }
      }
      if (changed.size) await RdbHelper.getInstance().storeHomeworkBoards(boards.filter(board => changed.has(board.platform)));
    });
  }

  static async disconnect(platform: string): Promise<void> {
    await HomeworkService.run(platform, async () => {
      const board = await HomeworkService.current(platform);
      if (!board) return;
      await HomeworkVault.remove(board.binding, board.parts);
      await RdbHelper.getInstance().removeHomeworkBoard(platform);
      HomeworkService.attempted.delete(platform);
    });
  }
}
