import { SelectionSheetOption } from '../../../common/components/SelectionSheetList';
import { LearningContext, LearningTask, LearningTaskRules, PlatformCourseLink } from '../../../common/model/learning/LearningTask';
import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';
import { EasTimeTools } from '../../../common/util/EasTimeTools';

/** 选择器打开期间保留课程快照，避免刷新后同一位置指向另一门课。 */
export class HomeworkCourses {
  options: SelectionSheetOption[] = [];
  targets: Map<string, PlatformCourseLink> = new Map<string, PlatformCourseLink>();

  constructor(task: LearningTask, data: LearningContext) {
    const link = task.platformCourseLink;
    if (link) this.options.push({ id: '', title: '解除关联', subtitle: '恢复按课程名称自动匹配' });
    const selected = link ? LearningTaskRules.platformSubject(task, data, link.timetableId) : undefined;
    const first = new Map<string, EasEventItem>();
    for (const event of data.events) {
      if (event.type !== EasEventType.CLASS || !event.subjectId) continue;
      const old = first.get(event.subjectId);
      if (!old || old.from > event.from) first.set(event.subjectId, event);
    }
    const when = task.dueAt || Date.now();
    const tables = data.timetables.slice().sort((a, b) =>
      Number(b.startTime <= when && when <= b.endTime) - Number(a.startTime <= when && when <= a.endTime) ||
      b.startTime - a.startTime);
    for (const table of tables) {
      const subjects = data.subjects.filter(row => row.timetableId === table.id);
      for (const subject of subjects) {
        const id = subject.id;
        const event = first.get(id);
        const detail = [table.name, subject.code, event?.teacher ?? ''];
        if (event && subjects.some(row => row.name === subject.name && row.id !== id)) {
          detail.push(EasTimeTools.printDate(event.from) + ' ' + EasTimeTools.printTime(event.from), event.place);
        }
        if (selected?.id === id) detail.unshift('当前关联');
        this.options.push({ id: id, title: subject.name, subtitle: detail.filter(part => !!part).join(' · ') });
        this.targets.set(id, { courseId: task.platformCourseId, timetableId: table.id, timetableCode: table.code,
          subjectId: id, subjectCode: subject.code, subjectName: subject.name,
          ambiguous: subjects.some(row => row.id !== id && row.name === subject.name && row.code === subject.code) });
      }
    }
  }
}
