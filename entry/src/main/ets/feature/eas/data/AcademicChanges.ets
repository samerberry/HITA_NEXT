import { ExamSchedule } from '../ExamSchedule';
import { EasCourseScoreItem, EasExamItem } from '../model/EasModels';

/** 成绩按实际学期、课程区分，考试沿用同步时的课程、考试类型标识。 */
export class AcademicReading {
  key: string;
  title: string;
  value: string;
  room: string;

  constructor(key: string, title: string, value: string, room: string = '') {
    this.key = key;
    this.title = title;
    this.value = value;
    this.room = room;
  }
}

export class AcademicChange {
  index: number;
  title: string;
  label: string;
  detail: string;

  constructor(index: number, title: string, label: string, detail: string) {
    this.index = index;
    this.title = title;
    this.label = label;
    this.detail = detail;
  }
}

function meaningful(value: string): string {
  const text = value.trim().replace(/\s+/g, ' ');
  return /^(?:[-—–]+|待定|未定|暂未安排|未安排|暂无|未出分|未公布|未录入|待录入|待公布|待发布|待通知|另行通知|null)$/i.test(text) ? '' : text;
}

export class AcademicChanges {
  static scores(items: EasCourseScoreItem[], allTerms: boolean): AcademicReading[] {
    return items.map((item: EasCourseScoreItem): AcademicReading => {
      const term = allTerms ? item.termName.trim() : '';
      const title = item.courseName.trim();
      const identity = item.courseCode.trim().toUpperCase() || title;
      const raw = meaningful(item.displayScore());
      const score = /^\d+(\.\d+)?$/.test(raw) ? Number(raw).toString() : raw;
      return new AcademicReading(JSON.stringify([term, identity]), term ? title + ' · ' + term : title, score);
    });
  }

  static exams(items: EasExamItem[]): AcademicReading[] {
    return items.map((item: EasExamItem): AcademicReading => {
      const range = ExamSchedule.parseRange(item.examDate, item.examTime);
      const time = range ? ExamSchedule.dateOf(range[0]) + ' ' + ExamSchedule.timeOf(range[0]) + '–' +
        ExamSchedule.timeOf(range[1]) : '';
      const title = [item.courseName.trim(), item.examType.trim()].filter(value => !!value).join(' · ');
      return new AcademicReading(ExamSchedule.sourceKey('', item), title, time, meaningful(item.examLocation));
    });
  }

  /** 先消去相同记录。重修或多场次只在新旧条目能唯一配对时才报告更正。 */
  static compare(before: AcademicReading[], after: AcademicReading[], exam: boolean): AcademicChange[] {
    const changes: AcademicChange[] = [];
    const groups = new Map<string, AcademicReading[]>();
    for (const previous of before) {
      const rows = groups.get(previous.key) ?? [];
      rows.push(previous);
      groups.set(previous.key, rows);
    }
    const unmatched: number[] = [];
    const counts = new Map<string, number>();
    for (let i = 0; i < after.length; i++) {
      const row = after[i];
      const rows = groups.get(row.key);
      const same = rows?.findIndex(item => item.value === row.value && item.room === row.room) ?? -1;
      if (rows && same >= 0) {
        rows.splice(same, 1);
        continue;
      }
      unmatched.push(i);
      counts.set(row.key, (counts.get(row.key) ?? 0) + 1);
    }
    for (const index of unmatched) {
      const row = after[index];
      const rows = groups.get(row.key) ?? [];
      if (rows.length > 0 && (rows.length !== 1 || counts.get(row.key) !== 1)) continue;
      const old = rows[0];
      if (!exam) {
        if (row.value) {
          changes.push(new AcademicChange(index, row.title, old?.value ? '成绩更正' : '新成绩',
            old?.value ? old.value + ' → ' + row.value : row.value));
        }
        continue;
      }
      if (!old) {
        changes.push(new AcademicChange(index, row.title, '新增考试',
          [row.value || '时间待定', row.room].filter(text => !!text).join(' · ')));
        continue;
      }
      const moved = old.value !== row.value;
      const relocated = old.room !== row.room;
      const label = moved ? (!old.value ? '时间已定' : row.value ? '考试改期' : '时间待定') :
        (!old.room ? '考场已定' : '考场变更');
      const lines: string[] = [];
      if (moved) lines.push((old.value || '待定') + ' → ' + (row.value || '待定'));
      if (relocated) lines.push((old.room || '待定') + ' → ' + (row.room || '待定'));
      changes.push(new AcademicChange(index, row.title, label, lines.join('\n')));
    }
    return changes;
  }
}
