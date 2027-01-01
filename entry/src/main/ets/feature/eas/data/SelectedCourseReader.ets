import { EasDataProvider } from '../EasDataProvider';
import { EasSession } from '../EasSession';
import { EasCourseItem, EasTermItem } from '../model/EasModels';
import { planMeeting, planWeekLabel } from './ShenzhenCoursePlan';
import { ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

class Meeting {
  row: EasCourseItem;
  weeks: Set<number> = new Set<number>();

  constructor(row: EasCourseItem) {
    this.row = row;
  }
}

class Subject {
  course: ShenzhenSelectedCourse = new ShenzhenSelectedCourse();
  teachers: Set<string> = new Set<string>();
  meetings: Map<string, Meeting> = new Map<string, Meeting>();
  incomplete: boolean = false;

  add(row: EasCourseItem): void {
    const item = this.course;
    const teacher = (row.teacher || '').trim();
    if (teacher) this.teachers.add(teacher);
    if (!item.credits && Number.isFinite(row.credit) && row.credit > 0) item.credits = row.credit;
    item.categoryName = item.categoryName || (row.courseCategory || '').trim();
    item.natureName = item.natureName || (row.courseProperty || '').trim();
    item.selectionModeName = item.selectionModeName || (row.selectionCategory || '').trim();
    if (!Number.isInteger(row.dayOfWeek) || row.dayOfWeek < 1 || row.dayOfWeek > 7 ||
      !Number.isInteger(row.beginSection) || row.beginSection < 1 ||
      !Number.isInteger(row.sectionCount) || row.sectionCount < 1 ||
      !row.weekNumbers?.length || row.weekNumbers.some(week => !Number.isInteger(week) || week < 1 || week > 33)) {
      this.incomplete = true;
      return;
    }
    const key = JSON.stringify([row.dayOfWeek, row.beginSection, row.sectionCount, (row.classroom || '').trim()]);
    let slot = this.meetings.get(key);
    if (!slot) {
      slot = new Meeting(row);
      this.meetings.set(key, slot);
    }
    for (const week of row.weekNumbers) slot.weeks.add(week);
  }

  result(): ShenzhenSelectedCourse {
    this.course.teacher = Array.from(this.teachers).join('、');
    // 不把缺周次或节次的课程显示为完整排课，课程名仍保留在列表。
    if (!this.incomplete) {
      for (const slot of Array.from(this.meetings.values())) {
        const row = slot.row;
        this.course.lines.push(planMeeting(planWeekLabel(Array.from(slot.weeks)), row.dayOfWeek, row.beginSection,
          row.beginSection + row.sectionCount - 1, row.classroom || ''));
      }
    }
    return this.course;
  }
}

/** 无单独已选清单时，只读对应学期个人课表。执行计划、成绩和本地草稿均不能证明已选。 */
export class SelectedCourseReader {
  static async read(provider: EasDataProvider, session: EasSession, term: EasTermItem,
    active: () => boolean): Promise<ShenzhenSelectedCourse[]> {
    if (!active()) throw new Error('已取消查询');
    if (session.demoMode || !session.isLogin()) throw new Error('请先登录教务');
    if (!term.yearCode.trim() || !term.termCode.trim()) throw new Error('请选择学期');
    const campus = session.campus;
    const student = session.stuId;
    const generation = session.sessionGeneration;
    const type = session.getStudentType();
    const code = term.getCode();
    const courses = await provider.getTimetableOfTerm(session, term, false);
    if (!active() || !session.isLogin() || session.sessionGeneration !== generation ||
      session.campus !== campus || session.stuId !== student ||
      session.getStudentType() !== type || term.getCode() !== code) throw new Error('已取消查询');
    return SelectedCourseReader.convert(courses);
  }

  static convert(courses: EasCourseItem[]): ShenzhenSelectedCourse[] {
    const subjects = new Map<string, Subject>();
    for (const row of courses) {
      const name = (row.name || '').trim();
      if (!name) continue;
      const code = (row.code || '').trim();
      const key = JSON.stringify([code, name]);
      let subject = subjects.get(key);
      if (!subject) {
        subject = new Subject();
        subject.course.key = key;
        subject.course.name = name;
        subject.course.code = code;
        subjects.set(key, subject);
      }
      subject.add(row);
    }
    return Array.from(subjects.values()).map((item: Subject): ShenzhenSelectedCourse => item.result());
  }
}
