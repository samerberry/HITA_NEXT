import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { LearningContext, LearningTask, LearningTaskKind, LearningTaskRules } from '../../common/model/learning/LearningTask';
import { StudyOperation, normalizedCourseName, sameStudyCourse, studyCourseValidation } from '../../common/model/learning/StudyOperation';
import { EasEventItem, EasEventType, EasTermSubject, EasTimetable } from '../../common/model/timetable/TimetableModels';
import { TimetableSelectionStore } from '../timetable/data/TimetableSelectionStore';
import { TimetableResolver } from '../timetable/data/TimetableResolver';
import { LocalTimetableApi } from './LocalTimetableApi';
import { LearningTaskReminders } from '../learning/LearningTaskReminders';

export class StudyInputError extends Error {}

export class StudyScope {
  table: EasTimetable = new EasTimetable();
  subjects: EasTermSubject[] = [];
  events: EasEventItem[] = [];
  standalone: EasEventItem[] = [];
}

/** Device-side study tools. No model-generated field can bypass the on-device confirmation. */
export class StudyAssistantService {
  static text(parameters: Record<string, Object>, key: string, max: number = 120): string {
    const value: Object | undefined = parameters[key];
    if (value === undefined || value === null) return '';
    if (typeof value !== 'string' || value.trim().length > max) throw new StudyInputError(key + ' 参数无效');
    return value.trim();
  }

  private static normalized(value: string): string { return value.replace(/\s+/g, '').toLowerCase(); }

  static async scope(context: common.Context): Promise<StudyScope> {
    const db: RdbHelper = RdbHelper.getInstance();
    await db.init(context);
    const data: LearningContext = await db.getLearningContext();
    const selected: string = await TimetableSelectionStore.loadForQuery(context);
    const table: EasTimetable | undefined = data.timetables.find(item => item.id === selected) ??
      data.timetables.slice().sort((a, b) => b.startTime - a.startTime).find(item => TimetableResolver.isReal(item)) ??
      data.timetables.slice().sort((a, b) => b.startTime - a.startTime).find(item => TimetableResolver.isLocal(item));
    if (table === undefined) throw new StudyInputError('请先导入或选择课表');
    const scope: StudyScope = new StudyScope();
    scope.table = table;
    scope.subjects = data.subjects.filter(item => item.timetableId === table.id);
    scope.events = data.events.filter(item => item.timetableId === table.id);
    scope.standalone = data.events.filter(item => !item.timetableId);
    return scope;
  }

  private static matches(subjects: EasTermSubject[], keyword: string): EasTermSubject[] {
    const key: string = StudyAssistantService.normalized(keyword);
    const exact: EasTermSubject[] = subjects.filter(item => StudyAssistantService.normalized(item.name) === key ||
      (item.code.length > 0 && StudyAssistantService.normalized(item.code) === key));
    return exact.length > 0 ? exact : subjects.filter(item => StudyAssistantService.normalized(item.name).includes(key) ||
      (item.code.length > 0 && StudyAssistantService.normalized(item.code).includes(key)));
  }

  private static courseView(subject: EasTermSubject): Record<string, Object> {
    return { 'subjectId': subject.id, 'timetableId': subject.timetableId, 'name': subject.name, 'courseCode': subject.code };
  }

  static taskView(task: LearningTask): Record<string, Object> {
    return { 'taskId': task.id, 'title': task.title, 'note': task.note, 'subjectId': task.subjectId,
      'timetableId': task.timetableId, 'courseName': task.courseName, 'courseCode': task.courseCode,
      'dueDate': task.dueAt > 0 ? StudyAssistantService.date(task.dueAt) : '',
      'dueTime': task.dueAt > 0 && !task.allDay ? StudyAssistantService.time(task.dueAt) : '',
      'allDay': task.allDay, 'dueAt': task.dueAt, 'remindAt': task.remindAt,
      'completed': task.completedAt > 0, 'updatedAt': task.updatedAt,
      'platform': task.platform ?? '', 'readOnly': !!task.platform };
  }

  static date(value: number): string {
    const date: Date = new Date(value);
    return date.getFullYear().toString().padStart(4, '0') + '-' + (date.getMonth() + 1).toString().padStart(2, '0') +
      '-' + date.getDate().toString().padStart(2, '0');
  }

  static time(value: number): string {
    const date: Date = new Date(value);
    return date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
  }

  /** Yearless dates use the next occurrence on the device calendar. */
  static day(value: string, now: number = Date.now()): number {
    const partial: RegExpMatchArray | null = value.match(/^(\d{1,2})(?:月|-)(\d{1,2})日?$/);
    if (partial !== null) {
      let year: number = new Date(now).getFullYear();
      const month: number = Number(partial[1]);
      const day: number = Number(partial[2]);
      // Validate before rolling forward; February 30 must never normalize into March.
      const initial: Date = new Date(year, month - 1, day);
      if (initial.getMonth() !== month - 1 || initial.getDate() !== day) throw new StudyInputError('日期不存在，请提供完整日期');
      if (initial.getTime() < LearningTaskRules.dayStart(now)) year++;
      return StudyAssistantService.day(year.toString() + '-' + month.toString().padStart(2, '0') + '-' + day.toString().padStart(2, '0'), now);
    }
    if (/^\d{4}-\d{2}-\d{2}$/.test(value)) {
      const date: Date = new Date(Number(value.slice(0, 4)), Number(value.slice(5, 7)) - 1, Number(value.slice(8, 10)));
      if (Number(value.slice(0, 4)) < 1000 || StudyAssistantService.date(date.getTime()) !== value) throw new StudyInputError('日期不存在');
      return date.getTime();
    }
    try { return LocalTimetableApi.resolveSingleDay(value, now); }
    catch (_) { throw new StudyInputError('请提供明确日期，例如11月10日、2026-11-10、明天或下周一'); }
  }

  static at(day: number, time: string): number {
    if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) throw new StudyInputError('时间需要 HH:mm 格式');
    const date: Date = new Date(day);
    date.setHours(Number(time.slice(0, 2)), Number(time.slice(3, 5)), 0, 0);
    if (StudyAssistantService.time(date.getTime()) !== time) throw new StudyInputError('该本地时间不存在，请选择其他时间');
    return date.getTime();
  }

  static pagination(parameters: Record<string, Object>, key: string, fallback: number, max: number): number {
    const raw: Object | undefined = parameters[key];
    if (raw === undefined || raw === null || raw === '') return fallback;
    const value: number = typeof raw === 'string' && /^\d+$/.test(raw) ? Number(raw) : typeof raw === 'number' ? raw : -1;
    if (!Number.isSafeInteger(value) || value < (key === 'limit' ? 1 : 0) || value > max) throw new StudyInputError(key + ' 参数无效');
    return value;
  }

  static async query(context: common.Context, parameters: Record<string, Object>): Promise<Record<string, Object>> {
    const action: string = StudyAssistantService.text(parameters, 'action');
    if (action !== 'courses' && action !== 'tasks') throw new StudyInputError('action 需要 courses 或 tasks');
    const scope: StudyScope = await StudyAssistantService.scope(context);
    const keyword: string = StudyAssistantService.text(parameters, 'keyword');
    const offset: number = StudyAssistantService.pagination(parameters, 'offset', 0, 1000000);
    const limit: number = StudyAssistantService.pagination(parameters, 'limit', 10, 50);
    let records: Record<string, Object>[] = [];
    if (action === 'courses') records = StudyAssistantService.matches(scope.subjects, keyword).map(StudyAssistantService.courseView);
    else {
      const status: string = StudyAssistantService.text(parameters, 'status') || 'pending';
      if (['pending', 'completed', 'all'].indexOf(status) < 0) throw new StudyInputError('status 需要 pending、completed 或 all');
      const subjectId: string = StudyAssistantService.text(parameters, 'subjectId');
      const date: string = StudyAssistantService.text(parameters, 'dueDate');
      const day: number = date.length > 0 ? StudyAssistantService.day(date) : 0;
      const key: string = StudyAssistantService.normalized(keyword);
      const courses = new LearningContext();
      courses.timetables = [scope.table];
      courses.subjects = scope.subjects;
      // 已关联的作业只在目标课表可查，既可搜平台原名也可搜本地课程名。
      const tasks: LearningTask[] = [];
      for (const item of await RdbHelper.getInstance().getLearningTasks(true)) {
        if (item.kind !== LearningTaskKind.HOMEWORK || (!item.platform && item.timetableId !== scope.table.id) ||
          (status !== 'all' && (status === 'completed' ? item.completedAt <= 0 : item.completedAt !== 0)) ||
          (day !== 0 && (!item.dueAt || LearningTaskRules.dayStart(item.dueAt) !== day))) continue;
        const linked = item.platformCourseLink ? LearningTaskRules.platformSubject(item, courses, scope.table.id) : undefined;
        if (item.platformCourseLink && !linked) continue;
        if (subjectId && !LearningTaskRules.belongsToSubject(item, courses, scope.table.id, subjectId)) continue;
        if (key && !StudyAssistantService.normalized(item.title + item.courseName).includes(key) &&
          (!linked || !StudyAssistantService.normalized(linked.name + linked.code).includes(key))) continue;
        if (linked) {
          item.timetableId = linked.timetableId;
          item.subjectId = linked.id;
          item.courseName = linked.name;
          item.courseCode = linked.code;
        }
        tasks.push(item);
      }
      records = LearningTaskRules.sort(tasks, Date.now()).map(StudyAssistantService.taskView);
    }
    const page: Record<string, Object>[] = records.slice(offset, offset + limit);
    return { 'status': 'success', 'action': action, 'timetableId': scope.table.id, 'timetableName': scope.table.name,
      'currentDate': StudyAssistantService.date(Date.now()), 'timezoneOffsetMinutes': -new Date().getTimezoneOffset(),
      'total': records.length, 'returned': page.length, 'hasMore': offset + page.length < records.length,
      'nextOffset': offset + page.length < records.length ? offset + page.length : -1, 'records': page };
  }

  static operationView(operation: StudyOperation): Record<string, Object> {
    const result: Record<string, Object> = { 'status': operation.status === 'pending' ? 'needs_confirmation' : operation.status,
      'operationId': operation.id, 'kind': operation.kind, 'timetableName': operation.timetableName,
      'expiresAt': operation.createdAt + 30 * 60000,
      'message': operation.status === 'pending' ? '草稿尚未保存。调用 ConfirmLearningOperation 打开 HITA 确认页，再查询操作结果。' :
        operation.status === 'saved' ? '操作已保存' : operation.status === 'cancelled' ? '操作已取消，未保存' :
        operation.status === 'expired' ? '草稿已过期，未保存' : '暂时无法确认操作结果' };
    if (operation.schedule) result['event'] = StudyAssistantService.eventView(operation.schedule.event);
    else if (operation.kind === 'create_course') result['course'] = StudyAssistantService.classView(operation.course.event);
    else result['task'] = StudyAssistantService.taskView(operation.task);
    return result;
  }

  static eventView(event: EasEventItem): Record<string, Object> {
    return { 'name': event.name, 'type': event.type, 'date': StudyAssistantService.date(event.from),
      'endDate': StudyAssistantService.date(event.to), 'startTime': StudyAssistantService.time(event.from),
      'endTime': StudyAssistantService.time(event.to), 'place': event.place };
  }

  private static classView(event: EasEventItem): Record<string, Object> {
    const result = StudyAssistantService.eventView(event);
    result['eventId'] = event.id;
    result['subjectId'] = event.subjectId;
    result['timetableId'] = event.timetableId;
    result['teacher'] = event.teacher;
    return result;
  }

  private static async prepareCourse(context: common.Context, parameters: Record<string, Object>): Promise<Record<string, Object>> {
    const key: string = StudyAssistantService.text(parameters, 'requestKey', 80);
    if (!/^[a-zA-Z0-9_-]{8,80}$/.test(key)) throw new StudyInputError('requestKey 需要8至80位字母、数字、横线或下划线；重试复用同一值');
    const name: string = StudyAssistantService.text(parameters, 'courseName');
    const subjectId: string = StudyAssistantService.text(parameters, 'subjectId');
    const date: string = StudyAssistantService.text(parameters, 'date');
    const start: string = StudyAssistantService.text(parameters, 'startTime');
    const end: string = StudyAssistantService.text(parameters, 'endTime');
    const place: string = StudyAssistantService.text(parameters, 'place');
    const teacher: string = StudyAssistantService.text(parameters, 'teacher');
    const signature: string = JSON.stringify({ kind: 'create_course', courseName: name, subjectId: subjectId,
      date: date, startTime: start, endTime: end, place: place, teacher: teacher });
    const db: RdbHelper = RdbHelper.getInstance();
    await db.init(context);
    const previous: StudyOperation | undefined = await db.getStudyOperation(key, true);
    if (previous !== undefined) {
      if (previous.signature !== signature) return { 'status': 'request_key_conflict',
        'message': 'requestKey 已用于其他内容，本次未创建草稿。请为当前请求生成新的 requestKey 后重试一次。' };
      return StudyAssistantService.operationView(previous);
    }
    if (name.length === 0) throw new StudyInputError('请提供要添加的课程名称');
    if (date.length === 0 || start.length === 0 || end.length === 0) throw new StudyInputError('添加课程需要明确的上课日期、开始时间和结束时间');
    const day: number = StudyAssistantService.day(date);
    const from: number = StudyAssistantService.at(day, start);
    const to: number = StudyAssistantService.at(day, end);
    if (to <= from) throw new StudyInputError('结束时间需要晚于开始时间，暂不支持跨日课程');
    const scope: StudyScope = await StudyAssistantService.scope(context);
    // A new course does not need to exist in the timetable. Only exact names reuse a subject.
    const candidates: EasTermSubject[] = scope.subjects.filter(item => subjectId.length > 0 ? item.id === subjectId :
      normalizedCourseName(item.name) === normalizedCourseName(name));
    if (subjectId.length > 0 && (candidates.length !== 1 || normalizedCourseName(candidates[0].name) !== normalizedCourseName(name))) {
      throw new StudyInputError('所选课程已变化或不属于当前课表，请重新查询');
    }
    if (candidates.length > 1) return { 'status': 'needs_selection', 'message': '有多个同名课程，请用户选择后用 subjectId 重试',
      'candidates': candidates.map(StudyAssistantService.courseView) };
    const operation: StudyOperation = new StudyOperation();
    operation.kind = 'create_course'; operation.requestKey = key; operation.signature = signature;
    operation.timetableName = scope.table.name;
    operation.course.termStart = scope.table.startTime;
    operation.course.newSubject = candidates.length === 0;
    if (candidates.length === 1) operation.course.subject = candidates[0];
    else { operation.course.subject.name = name; operation.course.subject.timetableId = scope.table.id; }
    const event: EasEventItem = operation.course.event;
    event.id = 'study-course-' + operation.id; event.type = EasEventType.CLASS;
    event.name = operation.course.subject.name; event.subjectId = operation.course.subject.id;
    event.timetableId = scope.table.id; event.from = from; event.to = to; event.place = place; event.teacher = teacher;
    const message: string = studyCourseValidation(operation.course, scope.table);
    if (message.length > 0) throw new StudyInputError(message);
    const duplicate: EasEventItem | undefined = scope.events.find(item => sameStudyCourse(item, event));
    if (duplicate !== undefined) return { 'status': 'already_exists', 'message': '相同课程安排已存在，没有重复添加',
      'course': StudyAssistantService.classView(duplicate) };
    return StudyAssistantService.operationView(await db.prepareStudyOperation(operation));
  }

  static async operation(context: common.Context, id: string): Promise<StudyOperation> {
    if (id.length === 0 || id.length > 120) throw new StudyInputError('请提供 operationId');
    const db: RdbHelper = RdbHelper.getInstance();
    await db.init(context);
    const operation: StudyOperation | undefined = await db.getStudyOperation(id);
    if (operation === undefined) throw new StudyInputError('操作不存在或已清理');
    return operation;
  }

  static async prepare(context: common.Context, kind: string, parameters: Record<string, Object>): Promise<Record<string, Object>> {
    if (kind === 'create_course') return StudyAssistantService.prepareCourse(context, parameters);
    if (kind !== 'create' && kind !== 'complete') throw new StudyInputError('不支持此操作');
    const key: string = StudyAssistantService.text(parameters, 'requestKey', 80);
    if (!/^[a-zA-Z0-9_-]{8,80}$/.test(key)) throw new StudyInputError('requestKey 需要8至80位字母、数字、横线或下划线；重试复用同一值');
    const subjectId: string = StudyAssistantService.text(parameters, 'subjectId');
    const courseName: string = StudyAssistantService.text(parameters, 'courseName');
    const title: string = StudyAssistantService.text(parameters, 'title');
    const note: string = StudyAssistantService.text(parameters, 'note', 4000);
    const dueDate: string = StudyAssistantService.text(parameters, 'dueDate');
    const dueTime: string = StudyAssistantService.text(parameters, 'dueTime');
    const remindDate: string = StudyAssistantService.text(parameters, 'remindDate');
    const remindTime: string = StudyAssistantService.text(parameters, 'remindTime');
    const taskId: string = StudyAssistantService.text(parameters, 'taskId');
    const signature: string = JSON.stringify({ kind: kind, subjectId: subjectId, courseName: courseName,
      title: title, note: note, dueDate: dueDate, dueTime: dueTime, remindDate: remindDate, remindTime: remindTime, taskId: taskId });
    const db: RdbHelper = RdbHelper.getInstance();
    await db.init(context);
    const previous: StudyOperation | undefined = await db.getStudyOperation(key, true);
    if (previous !== undefined) {
      // A model may reuse a key from an example or a previous turn. Return a business result so it
      // can correct the key, without exposing, replacing or confirming the unrelated operation.
      if (previous.signature !== signature) return { 'status': 'request_key_conflict',
        'message': 'requestKey 已用于其他内容，本次未创建草稿。请为当前请求生成新的 requestKey 后重试一次。' };
      return StudyAssistantService.operationView(previous);
    }
    const scope: StudyScope = await StudyAssistantService.scope(context);
    const operation: StudyOperation = new StudyOperation();
    operation.kind = kind; operation.requestKey = key; operation.signature = signature; operation.timetableName = scope.table.name;
    if (kind === 'create') {
      if (subjectId.length === 0 && courseName.length === 0) throw new StudyInputError('请提供作业关联的课程名称或 subjectId');
      const candidates: EasTermSubject[] = subjectId.length > 0 ? scope.subjects.filter(item => item.id === subjectId) :
        StudyAssistantService.matches(scope.subjects, courseName);
      if (candidates.length !== 1) return { 'status': candidates.length === 0 ? 'course_not_found' : 'needs_selection',
        'message': candidates.length === 0 ? '当前课表未找到对应课程，请确认课程名称' : '找到多个课程，请用户选择后使用 subjectId 重试',
        'candidates': candidates.map(StudyAssistantService.courseView) };
      const task: LearningTask = operation.task;
      task.id = 'study-' + operation.id;
      task.timetableId = scope.table.id; task.subjectId = candidates[0].id;
      task.courseName = candidates[0].name; task.courseCode = candidates[0].code;
      task.title = title.length > 0 ? title : task.courseName + '作业'; task.note = note;
      if (dueDate.length === 0 && dueTime.length > 0) throw new StudyInputError('提供截止时间时还需要截止日期');
      if (dueDate.length > 0) {
        task.allDay = dueTime.length === 0;
        const day: number = StudyAssistantService.day(dueDate);
        task.dueAt = task.allDay ? day : StudyAssistantService.at(day, dueTime);
        if (LearningTaskRules.deadline(task) < Date.now()) throw new StudyInputError('截止日期已过，请确认日期');
      }
      if ((remindDate.length > 0) !== (remindTime.length > 0)) throw new StudyInputError('提醒需要同时提供日期和时间');
      if (remindDate.length > 0) {
        task.remindAt = StudyAssistantService.at(StudyAssistantService.day(remindDate), remindTime);
        if (task.remindAt <= Date.now()) throw new StudyInputError('请选择未来的提醒时间');
      }
      const message: string = LearningTaskRules.validation(task);
      if (message.length > 0) throw new StudyInputError(message);
      const duplicate: LearningTask | undefined = (await db.getLearningTasks()).find(item =>
        item.kind === task.kind && item.timetableId === task.timetableId && item.subjectId === task.subjectId &&
        item.title === task.title && item.note === task.note && item.dueAt === task.dueAt &&
        item.allDay === task.allDay && item.remindAt === task.remindAt);
      if (duplicate !== undefined) return { 'status': 'already_exists', 'message': '相同作业已存在，没有重复添加', 'task': StudyAssistantService.taskView(duplicate) };
    } else {
      if (taskId.length === 0) throw new StudyInputError('请先查询作业并提供准确 taskId');
      if (taskId.startsWith('remote-')) throw new StudyInputError('平台作业请前往对应平台完成');
      const task: LearningTask | undefined = (await db.getLearningTasks()).find(item => item.id === taskId &&
        item.kind === LearningTaskKind.HOMEWORK && item.timetableId === scope.table.id);
      if (task === undefined) throw new StudyInputError('当前课表找不到这条作业，请重新查询');
      if (task.completedAt > 0) return { 'status': 'already_completed', 'task': StudyAssistantService.taskView(task) };
      operation.task = LearningTaskRules.copy(task);
    }
    return StudyAssistantService.operationView(await db.prepareStudyOperation(operation));
  }

  static async finish(context: common.Context, id: string, confirm: boolean): Promise<StudyOperation> {
    const db: RdbHelper = RdbHelper.getInstance();
    await db.init(context);
    const operation: StudyOperation = await db.finishStudyOperation(id, confirm);
    if (operation.status === 'saved' && operation.kind === 'complete') await LearningTaskReminders.cancel(operation.task.id);
    return operation;
  }
}
