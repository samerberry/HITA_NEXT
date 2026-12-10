import { NextClassView } from './NextClassModel';
import { WeekItem, WidgetWeek } from './WidgetWeek';
import { WIDGET_BG_COMPACT_ASPECT, WIDGET_BG_WIDE_ASPECT, WIDGET_BG_TALL_ASPECT } from './WidgetBackgroundModel';

export enum WidgetKind { COUNTDOWN, STUDY, WEEK }
export enum WidgetSize { SMALL = 2, WIDE = 3, LARGE = 4, TALL = 7 }

export class WidgetPreviewModel {
  static readonly names: string[] = ['课程进度', '学习日程', '课表'];

  static sizes(kind: WidgetKind): WidgetSize[] {
    if (kind === WidgetKind.COUNTDOWN) return [WidgetSize.SMALL, WidgetSize.WIDE];
    if (kind === WidgetKind.STUDY) return [WidgetSize.SMALL, WidgetSize.WIDE, WidgetSize.LARGE];
    return [WidgetSize.SMALL, WidgetSize.WIDE, WidgetSize.LARGE, WidgetSize.TALL];
  }

  // 桌面尺寸向用户显示为宽 × 高，系统注册值为行 × 列。
  static label(size: WidgetSize): string {
    if (size === WidgetSize.WIDE) return '4×2';
    if (size === WidgetSize.LARGE) return '4×4';
    if (size === WidgetSize.TALL) return '4×6';
    return '2×2';
  }

  static aspect(size: WidgetSize): number {
    if (size === WidgetSize.WIDE) return WIDGET_BG_WIDE_ASPECT;
    if (size === WidgetSize.TALL) return WIDGET_BG_TALL_ASPECT;
    return WIDGET_BG_COMPACT_ASPECT;
  }

  static course(): NextClassView {
    const course = new NextClassView();
    course.hasCourse = true;
    course.isOngoing = true;
    course.title = '高等数学';
    course.place = '正心楼 101';
    course.teacher = '王老师';
    course.timeLabel = '今天 08:00–09:45';
    course.minutes = '35';
    course.countdown = '35分';
    course.countdownUnit = '后下课';
    course.progressPercent = 66;
    return course;
  }

  static week(calendar: boolean): WidgetWeek {
    const now = new Date(2026, 8, 16, 9, 10).getTime();
    const week = WidgetWeek.view('', false, 'ready', now, calendar);
    week.message = '';
    const day = week.days[week.today];
    const names = ['高等数学', '大学物理', '程序设计', '大学英语', '线性代数'];
    const places = ['正心楼 101', '格物楼 302', '实验楼 204', '正心楼 305', '致知楼 201'];
    const hours = [8, 10, 13, 15, 18];
    for (let i = 0; i < names.length; i++) {
      const item = new WeekItem();
      item.id = 'sample-' + i;
      item.name = names[i];
      item.place = places[i];
      item.start = new Date(2026, 8, 16, hours[i], 0).getTime();
      item.end = item.start + 105 * 60 * 1000;
      item.period = '第' + (i * 2 + 1) + '–' + (i * 2 + 2) + '节';
      item.status = i === 0 ? '进行中' : '未开始';
      day.items.push(item);
    }
    day.hasEvents = true;
    day.teachingWeek = 3;
    return week;
  }
}
