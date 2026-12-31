import { EasEventItem, EasEventType, EasTermSubject, EasTimetable, newId } from '../timetable/TimetableModels';

export enum LearningTaskKind {
  HOMEWORK = 'HOMEWORK',
  REVIEW = 'REVIEW',
  OTHER = 'OTHER'
}

/** 关联只保存在所属平台的本机记录中，不替换平台原课程名。 */
export interface PlatformCourseLink {
  courseId: string;
  timetableId: string;
  timetableCode: string;
  subjectId: string;
  subjectCode: string;
  subjectName: string;
  ambiguous?: boolean;
}

/** Personal tasks are independent of timetables, subjects and exams. */
export class LearningTask {
  id: string = newId();
  kind: LearningTaskKind = LearningTaskKind.HOMEWORK;
  title: string = '';
  note: string = '';
  timetableId: string = '';
  subjectId: string = '';
  courseName: string = '';
  // 仅在作业列表和今日待办中投影，平台记录不写入个人待办表。
  platform: string = '';
  platformKind: string = '';
  platformLink: string = '';
  platformCourseId: string = '';
  platformCourseLink?: PlatformCourseLink;
  platformCheckedAt: number = 0;
  platformCheckPending: boolean = false;
  courseCode: string = '';
  examId: string = '';
  examName: string = '';
  examAt: number = 0;
  // 倒排复习以截止时刻为结束时间，旧待办与手动待办没有预留时段。
  reviewMinutes: number = 0;
  dueAt: number = 0;
  allDay: boolean = false;
  completedAt: number = 0;
  remindAt: number = 0;
  notifiedAt: number = 0;
  showInToday: boolean = true;
  createdAt: number = Date.now();
  updatedAt: number = Date.now();
}

export class LearningContext {
  timetables: EasTimetable[] = [];
  subjects: EasTermSubject[] = [];
  events: EasEventItem[] = [];
}

export class LearningTaskRules {
  static kindLabel(kind: LearningTaskKind): string {
    if (kind === LearningTaskKind.OTHER) return '其他';
    return kind === LearningTaskKind.REVIEW ? '复习' : '作业';
  }

  static copy(task: LearningTask): LearningTask {
    const copy: LearningTask = JSON.parse(JSON.stringify(task)) as LearningTask;
    copy.showInToday = task.showInToday ?? true;
    return copy;
  }

  static dayStart(time: number): number {
    const date: Date = new Date(time);
    return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
  }

  static deadline(task: LearningTask): number {
    if (!task.allDay || task.dueAt === 0) return task.dueAt;
    const date: Date = new Date(task.dueAt);
    return new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1).getTime() - 1;
  }

  static reviewBlock(task: LearningTask): EasEventItem | undefined {
    if (task.kind !== LearningTaskKind.REVIEW || !task.reviewMinutes || !task.dueAt || task.allDay || task.completedAt) {
      return undefined;
    }
    const event = new EasEventItem();
    event.id = task.id;
    event.name = task.title;
    event.timetableId = task.timetableId;
    event.type = EasEventType.OTHER;
    event.from = task.dueAt - task.reviewMinutes * 60000;
    event.to = task.dueAt;
    return event;
  }

  // 雨课堂试卷截止即下架，其他作业仍可标记为逾期。
  static assessmentExpiry(platform: string, kind: string, dueAt: number): number {
    return platform === 'rain' && (kind === '考试' || kind === '测验') ? dueAt : 0;
  }

  static platformExpiresAt(task: LearningTask): number {
    return LearningTaskRules.assessmentExpiry(task.platform, task.platformKind, task.dueAt);
  }

  static platformExpired(task: LearningTask, now: number): boolean {
    const end = LearningTaskRules.platformExpiresAt(task);
    return end > 0 && end <= now;
  }

  static compareDeadlines(a: LearningTask, b: LearningTask): number {
    return (LearningTaskRules.deadline(a) || Number.MAX_SAFE_INTEGER) -
      (LearningTaskRules.deadline(b) || Number.MAX_SAFE_INTEGER) || a.createdAt - b.createdAt;
  }

  static firstForToday(pending: LearningTask[]): LearningTask | undefined {
    let first: LearningTask | undefined = undefined;
    for (const task of pending) {
      if (task.showInToday && (first === undefined || LearningTaskRules.compareDeadlines(task, first) < 0)) {
        first = task;
      }
    }
    return first;
  }

  /** 0 overdue, 1 today, 2 later, 3 undated, 4 completed. */
  static group(task: LearningTask, now: number): number {
    if (task.completedAt > 0) return 4;
    if (task.dueAt === 0) return 3;
    if (LearningTaskRules.deadline(task) < now) return 0;
    return LearningTaskRules.dayStart(task.dueAt) === LearningTaskRules.dayStart(now) ? 1 : 2;
  }

  static sort(tasks: LearningTask[], now: number): LearningTask[] {
    return tasks.slice().sort((a: LearningTask, b: LearningTask): number => {
      const group: number = LearningTaskRules.group(a, now) - LearningTaskRules.group(b, now);
      if (group !== 0) return group;
      if (a.completedAt > 0) return b.completedAt - a.completedAt || a.id.localeCompare(b.id);
      return (a.dueAt || Number.MAX_SAFE_INTEGER) - (b.dueAt || Number.MAX_SAFE_INTEGER) ||
        a.createdAt - b.createdAt || a.id.localeCompare(b.id);
    });
  }

  /** Checks that hold for a saved task in any device time zone; reads and restores use only these. */
  static storedValidation(task: LearningTask): string {
    if (task.platform) return '平台作业由同步更新';
    if (task.reviewMinutes !== undefined && task.reviewMinutes !== 0 &&
      (task.kind !== LearningTaskKind.REVIEW || ![30, 45, 60, 90, 120].includes(task.reviewMinutes) ||
        task.allDay || task.dueAt <= task.reviewMinutes * 60000)) return '复习时段无效';
    if (task.id.trim().length === 0) return '待办标识无效';
    if (task.title.trim().length === 0) return '请填写待办名称';
    if (task.title.length > 120 || task.note.length > 4000) return '名称或备注过长';
    if (task.kind !== LearningTaskKind.HOMEWORK && task.kind !== LearningTaskKind.REVIEW &&
      task.kind !== LearningTaskKind.OTHER) return '待办类型无效';
    if (task.kind === LearningTaskKind.OTHER && (task.timetableId || task.subjectId || task.examId ||
      task.courseName || task.courseCode || task.examName || task.examAt)) return '其他待办不能关联课程或考试';
    for (const time of [task.dueAt, task.examAt, task.completedAt, task.remindAt, task.notifiedAt,
      task.createdAt, task.updatedAt]) {
      if (!Number.isSafeInteger(time) || time < 0 || time > 8640000000000000) return '日期无效';
    }
    if (!Number.isFinite(LearningTaskRules.deadline(task))) return '日期无效';
    return '';
  }

  static validation(task: LearningTask): string {
    const stored: string = LearningTaskRules.storedValidation(task);
    if (stored.length > 0) return stored;
    // An all-day deadline follows the device time zone, so this rule is checked when saving only.
    if (task.remindAt > 0 && task.dueAt > 0 && task.remindAt > LearningTaskRules.deadline(task)) {
      return '提醒时间不能晚于截止时间';
    }
    return '';
  }

  static belongsToSubject(task: LearningTask, data: LearningContext, timetableId: string, subjectId: string): boolean {
    if (!subjectId || task.kind !== LearningTaskKind.HOMEWORK) return false;
    if (!task.platform) return task.timetableId === timetableId && LearningTaskRules.subject(task, data)?.id === subjectId;
    return LearningTaskRules.platformSubject(task, data, timetableId)?.id === subjectId;
  }

  static platformSubject(task: LearningTask, data: LearningContext, timetableId: string): EasTermSubject | undefined {
    if (!task.platform) return undefined;
    const link = task.platformCourseLink;
    if (link) {
      // 已手动选择的课程不再跨课表按名称猜测。原课表或学期改变后须由用户重新选择。
      if (link.courseId !== task.platformCourseId || link.timetableId !== timetableId ||
        !data.timetables.some(table => table.id === timetableId && table.code === link.timetableCode)) return undefined;
      const subject = data.subjects.find(item => item.timetableId === timetableId && item.id === link.subjectId);
      if (subject) return subject;
      // 同一学期重新导入后科目 ID 可能变化，只在课号和原名共同指向唯一科目时重新识别。
      if (!link.subjectCode || link.ambiguous) return undefined;
      const restored = data.subjects.filter(item => item.timetableId === timetableId &&
        item.code === link.subjectCode && item.name === link.subjectName);
      return restored.length === 1 ? restored[0] : undefined;
    }
    const name = task.courseName.trim();
    if (!name) return undefined;
    const matches = data.subjects.filter(subject => subject.timetableId === timetableId && subject.name.trim() === name);
    return matches.length === 1 ? matches[0] : undefined;
  }

  static subject(task: LearningTask, context: LearningContext): EasTermSubject | undefined {
    const original: EasTermSubject | undefined = context.subjects.find((subject: EasTermSubject): boolean =>
      subject.id === task.subjectId && subject.timetableId === task.timetableId);
    if (original !== undefined) return original;
    // Relink only within the original timetable, and only on an unambiguous course identity.
    const matches: EasTermSubject[] = context.subjects.filter((subject: EasTermSubject): boolean =>
      subject.timetableId === task.timetableId && (task.courseCode.length > 0 ? subject.code === task.courseCode :
        task.courseName.length > 0 && subject.name === task.courseName));
    return matches.length === 1 ? matches[0] : undefined;
  }

  static exam(task: LearningTask, context: LearningContext): EasEventItem | undefined {
    return context.events.find((event: EasEventItem): boolean => event.id === task.examId &&
      event.timetableId === task.timetableId && event.type === EasEventType.EXAM);
  }

  static nextClass(subject: EasTermSubject, events: EasEventItem[], now: number): EasEventItem | undefined {
    return events.filter((event: EasEventItem): boolean => event.type === EasEventType.CLASS &&
      event.subjectId === subject.id && event.timetableId === subject.timetableId && event.from > now)
      .sort((a: EasEventItem, b: EasEventItem): number => a.from - b.from)[0];
  }

  static shifted(task: LearningTask, exam: EasEventItem): LearningTask {
    const result: LearningTask = LearningTaskRules.copy(task);
    if (task.completedAt > 0 || task.examId !== exam.id || task.timetableId !== exam.timetableId || task.examAt <= 0) {
      return result;
    }
    const delta: number = exam.from - task.examAt;
    if (result.dueAt > 0) result.dueAt += delta;
    if (result.remindAt > 0) result.remindAt += delta;
    result.examAt = exam.from;
    result.examName = exam.name;
    result.notifiedAt = 0;
    return result;
  }

  static reminderDue(task: LearningTask, now: number): boolean {
    return task.completedAt === 0 && task.remindAt > 0 && task.notifiedAt !== task.remindAt &&
      task.remindAt <= now && now - task.remindAt < 86400000;
  }
}
