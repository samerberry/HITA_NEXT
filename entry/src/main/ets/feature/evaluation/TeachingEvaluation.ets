export const EVALUATION_SITE: string = 'https://hitsz.mycospxk.com';
export const EVALUATION_INDEX: string = EVALUATION_SITE + '/index.html?v=4.9.0';

/** The SSO value is in the site's own SPA fragment. Never accept a token in a redirect query. */
export function evaluationCallback(url: string): string {
  const fragment = /^https:\/\/hitsz\.mycospxk\.com\/(?:index\.html)?(?:\?[^#]*)?#\/user\/init\?([^#]+)$/.exec(url);
  if (!fragment) return '';
  const match = /(?:^|&)token=([^&]+)/.exec(fragment[1]);
  if (!match) return '';
  try {
    return encodeURIComponent(decodeURIComponent(match[1]));
  } catch (_) {
    return '';
  }
}

interface TeacherRow {
  ClassCode?: string;
  TeacherName?: string;
  AnswerStatus?: number;
  EndTime?: string;
}

export interface EvaluationRow {
  TaskId?: string | number;
  QuestionnaireName?: string;
  QuestionnaireId?: string | number;
  Semester?: string;
  EvaType?: number;
  EvaCode?: string;
  AnsweredCount?: number;
  TotalAnswerCount?: number;
  StartTime?: string;
  EndTime?: string;
  TaskStatus?: number;
  CourseCode?: string;
  ClassCode?: string;
  CourseName?: string;
  TeacherNames?: string;
  Status?: number;
  TeacherList?: TeacherRow[];
}

function displayTime(raw: string): string {
  return raw.replace('T', ' ').slice(0, 16);
}

export class EvaluationTask {
  id: number;
  name: string;
  semester: string;
  kind: number;
  code: string;
  questionnaire: number;
  status: number;
  end: string;
  start: string;
  progress: string;
  finishedList: boolean;

  constructor(row: EvaluationRow, finished: boolean) {
    this.id = Number(row.TaskId);
    this.name = row.QuestionnaireName || '教学评价任务';
    this.semester = row.Semester || '';
    this.kind = Number(row.EvaType) || 1;
    this.code = row.EvaCode || 'Final';
    this.questionnaire = Number(row.QuestionnaireId) || 0;
    this.status = Number(row.TaskStatus ?? (finished ? 2 : 1));
    this.end = displayTime(row.EndTime || '');
    this.start = displayTime(row.StartTime || '');
    this.progress = Number(row.TotalAnswerCount) > 0 ?
      String(row.AnsweredCount ?? 0) + '/' + String(row.TotalAnswerCount) : '';
    this.finishedList = finished;
  }

  summary(): string {
    const state = ['未开始', '进行中', '已完成', '已截止'][this.status] || '查看任务';
    const time = this.status === 0 && this.start ? this.start + ' 开始' : (this.end ? this.end + ' 截止' : '');
    return [state, this.progress, time].filter((part: string) => part.length > 0).join(' · ');
  }

  /** Link only to the official task. Course selection and every response stay on the school site. */
  webUrl(): string {
    if (!/^[A-Za-z0-9_]+$/.test(this.code) || !Number.isSafeInteger(this.kind) || this.kind <= 0 ||
      !this.semester) return EVALUATION_INDEX;
    const group = this.finishedList ? 'Finished' : 'UnFinished';
    return EVALUATION_INDEX + '#/my-task/details/' + group + '/0/' + this.kind + '/' + this.code +
      '/undefined/' + this.id + '?semester=' + encodeURIComponent(this.semester);
  }
}

export function evaluationTasks(pending: EvaluationRow[], finished: EvaluationRow[]): EvaluationTask[] {
  const tasks = new Map<number, EvaluationTask>();
  const append = (rows: EvaluationRow[], done: boolean): void => {
    rows.forEach((row: EvaluationRow) => {
      const task = new EvaluationTask(row, done);
      if (!Number.isSafeInteger(task.id) || task.id <= 0) return;
      const previous = tasks.get(task.id);
      if (!previous || (previous.status !== 1 && task.status === 1)) tasks.set(task.id, task);
    });
  };
  append(pending, false);
  append(finished, true);
  if (!tasks.size && pending.length + finished.length > 0) throw new Error('评教任务格式异常');
  const rank = (task: EvaluationTask): number => task.status === 1 ? 0 : (task.status === 0 ? 1 : 2);
  return Array.from(tasks.values()).sort((a: EvaluationTask, b: EvaluationTask) =>
    rank(a) - rank(b) || b.end.localeCompare(a.end) || b.id - a.id);
}

export class EvaluationCourse {
  id: string;
  name: string;
  teachers: string;
  end: string;
  answered: boolean;
  status: number;

  constructor(task: EvaluationTask, row: EvaluationRow, done: boolean) {
    const teachers = row.TeacherList || [];
    const code = row.CourseCode || '';
    const group = row.ClassCode || teachers[0]?.ClassCode || code;
    this.id = JSON.stringify([String(task.id), code, group]);
    this.name = row.CourseName || code;
    this.teachers = row.TeacherNames || teachers.map((item: TeacherRow) => item.TeacherName || '')
      .filter((name: string) => name.length > 0).join('、');
    this.end = displayTime(row.EndTime || teachers[0]?.EndTime || task.end);
    this.answered = done || Number(row.Status) >= 2 ||
      (teachers.length > 0 && teachers.every((item: TeacherRow) => Number(item.AnswerStatus) >= 2));
    this.status = task.status === 1 ? Number(row.TaskStatus ?? task.status) : task.status;
  }

  subtitle(): string {
    return [this.teachers, this.end ? this.end + ' 截止' : ''].filter((part: string) => part.length > 0).join(' · ');
  }
}

export function evaluationCourses(task: EvaluationTask, pending: EvaluationRow[],
  answered: EvaluationRow[]): EvaluationCourse[] {
  const courses = new Map<string, EvaluationCourse>();
  const append = (rows: EvaluationRow[], done: boolean): void => {
    rows.forEach((row: EvaluationRow) => {
      if (!row.CourseCode) return;
      const item = new EvaluationCourse(task, row, done);
      if (!courses.get(item.id)?.answered || done) courses.set(item.id, item);
    });
  };
  append(pending, false);
  append(answered, true);
  if (!courses.size && pending.length + answered.length > 0) throw new Error('评教课程格式异常');
  return Array.from(courses.values());
}
