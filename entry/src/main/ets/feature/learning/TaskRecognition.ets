import { EasEventItem, EasEventType, EasTermSubject, EasTimetable } from '../../common/model/timetable/TimetableModels';
import { LearningContext, LearningTask, LearningTaskKind, LearningTaskRules } from '../../common/model/learning/LearningTask';
import { HomeworkNotice } from './HomeworkNotice';

const DATE = /(?:20\d{2}[-年/.])?\d{1,2}[月/.]\d{1,2}(?:[日号]|(?!\d|\s*[章节题页]))|20\d{2}-\d{1,2}-\d{1,2}|\d{2}-\d{2}(?![\d:]|\s*节)|大后天|后天|明天|明晚|明早|今天|今晚|今早|(?:第\s*\d{1,2}\s*周\s*)?(?:下下|本|这|下)?(?:星期|周|礼拜)[一二三四五六日天]/;
const CLOCK = /(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上|晚|早)?\s*(\d{1,2}|[一二三四五六七八九十两]{1,3})\s*(?::\s*(\d{1,2})(?::00)?|[点时](半|\d{1,2}分?)?)/;
const PERIODS = /第\s*(\d{1,2})\s*(?:[-~—–至到、]\s*(\d{1,2})\s*)?节/;
const PLACE = /(?:(?:考试)?(?:地点|教室)|考场(?:地点|位置|名称)?|位置|地址)\s*:?\s*([^，,。；;\n]{1,64}?)(?=截止|(?:考试)?(?:时间|日期)|提交|请于|要求|座位|座号|[，,。；;\n]|$)/;
const PLACE_SHORT = /(?:正心楼|致知楼|格物楼|主楼|逸夫楼|[一二三四五六七八九十\dA-Za-z]+(?:教学楼|教|楼|馆|栋)|[A-Za-z]{1,3})\s*-?\d{2,4}[A-Z]?(?![\d年/月.:-])/;
const HEADER = /^(?:@?全体成员|通知|温馨提示|注意事项|群公告|收到请回复|大家好|各位同学)[!！,:，。 ]*$/;

export class RecognizedTask {
  homework?: HomeworkNotice;
  title: string = '';
  source: string = '';
  place: string = '';
  dueAt: number = 0;
  until: number = 0;
  allDay: boolean = false;
  warning: string = '';
  duplicate: boolean = false;
  conflict: string = '';

  asEvent(timetableId: string): EasEventItem {
    const event = new EasEventItem();
    event.type = EasEventType.OTHER;
    event.timetableId = timetableId;
    event.name = this.title;
    event.place = this.place;
    event.from = this.dueAt;
    event.to = this.until;
    return event;
  }

  looksLikeExam(): boolean {
    return /考试|考场|期中|期末|补考|缓考|测验|考核/.test(this.source);
  }

  /** 考试列表以课程名为标题。名称有歧义时留给用户选择，不把同名课跨学期关联。 */
  asExam(timetableId: string, subjects: EasTermSubject[]): EasEventItem {
    const event = this.asEvent(timetableId);
    event.type = EasEventType.EXAM;
    if (this.allDay) event.from = 0;
    const label = /(?:课程名称|考试科目|考试课程|科目|课程)\s*:\s*([^，,。\n]+?)(?=\s*(?:考试时间|考试日期|考试地点|考场|座位|座号|[，,。\n]|$))/.exec(this.source);
    const name = (label && !DATE.test(label[1]) && !CLOCK.test(label[1]) ? label[1] : this.title)
      .replace(/^(?:考试安排|考试通知|课程名称|考试科目|考试课程|科目|课程|考试)\s*:?\s*/, '')
      .replace(/\s*(?:座位号?|座号)\s*:?\s*\d+\s*$/, '')
      .replace(/\s*(?:期中考试|期末考试|考试|补考|缓考)(?:通知|安排)?\s*$/, '')
      .replace(/^[《【\s]+|[》】\s]+$/g, '');
    event.name = name.slice(0, 120);
    const key = event.name.normalize('NFKC').replace(/\s+/g, '').toLowerCase();
    const matches = subjects.filter(subject => subject.timetableId === timetableId &&
      !!key && subject.name.normalize('NFKC').replace(/\s+/g, '').toLowerCase() === key);
    if (matches.length === 1) {
      event.name = matches[0].name;
      event.subjectId = matches[0].id;
    }
    return event;
  }
}

function validDate(year: number, month: number, day: number): number {
  const value = new Date(year, month - 1, day);
  return value.getFullYear() === year && value.getMonth() === month - 1 && value.getDate() === day ? value.getTime() : 0;
}

function dayOf(token: string, now: number, table?: EasTimetable): number {
  const today = new Date(now);
  const explicit = /^(?:(20\d{2})[年/.-])?(\d{1,2})[月/.-](\d{1,2})/.exec(token);
  if (explicit) {
    const month = Number(explicit[2]);
    // 年末收到次年年初的通知时，避免把一月解析到已经过去的学期。
    const year = Number(explicit[1]) || today.getFullYear() + (today.getMonth() >= 10 && month <= 2 ? 1 : 0);
    return validDate(year, month, Number(explicit[3]));
  }
  const weekday = /(下下|本|这|下)?(?:星期|周|礼拜)([一二三四五六日天])/.exec(token);
  if (weekday) {
    const offset = Math.min(6, '一二三四五六日天'.indexOf(weekday[2]));
    const termWeek = /^第\s*(\d+)\s*周/.exec(token);
    if (termWeek) {
      if (!table || !table.startTime || !Number(termWeek[1])) return 0;
      const day = new Date(table.startTime);
      day.setDate(day.getDate() + (Number(termWeek[1]) - 1) * 7 + offset);
      return LearningTaskRules.dayStart(day.getTime()) <= table.endTime ? LearningTaskRules.dayStart(day.getTime()) : 0;
    }
    let diff = offset - ((today.getDay() + 6) % 7);
    if (weekday[1] === '下下') diff += 14;
    else if (weekday[1] === '下' || (!weekday[1] && diff < 0)) diff += 7;
    today.setDate(today.getDate() + diff);
  } else {
    const diff = token.startsWith('大后') ? 3 : token.startsWith('后') ? 2 : token.startsWith('明') ? 1 : 0;
    today.setDate(today.getDate() + diff);
  }
  return LearningTaskRules.dayStart(today.getTime());
}

function timeOf(day: number, parts: RegExpExecArray, fallback: string): number {
  let hour = Number(parts[2]);
  if (Number.isNaN(hour)) {
    const raw = parts[2].replace('两', '二');
    hour = raw === '十' ? 10 : raw.startsWith('十') ? 10 + '零一二三四五六七八九'.indexOf(raw.slice(1)) :
      '零一二三四五六七八九'.indexOf(raw);
  }
  const minute = parts[4] === '半' ? 30 : Number((parts[3] || parts[4] || '0').replace('分', ''));
  const prefix = parts[1] || fallback;
  if (hour < 0 || hour >= 24 || minute < 0 || minute > 59) return 0;
  if (hour === 12 && /晚/.test(prefix)) return 0;
  if (hour < 12 && (/下午|晚/.test(prefix) || (prefix === '中午' && hour < 6))) hour += 12;
  if (hour === 12 && prefix === '凌晨') hour = 0;
  const stamp = new Date(day);
  stamp.setHours(hour, minute, 0, 0);
  return stamp.getTime();
}

function parseLine(source: string, now: number, table?: EasTimetable): RecognizedTask {
  const item = new RecognizedTask();
  item.homework = HomeworkNotice.read(source);
  if (item.homework) source = item.homework.source;
  item.source = source;
  const content = source.normalize('NFKC')
    .replace(/^\s*(?:[一二三四五六七八九十\d]+[、)]|\d+[.](?=\s|\D|\d{1,2}月|20\d{2}))\s*/, '');
  const place = PLACE.exec(content);
  let text = content;
  if (place) {
    const rest = place[1].search(DATE);
    const room = PLACE_SHORT.exec(place[1]);
    const extra = room && room.index === 0 && place[1].charAt(room[0].length) === ' ' ? room[0].length : rest;
    item.place = (extra > 0 ? place[1].slice(0, extra) : place[1]).trim();
    text = content.replace(PLACE, extra > 0 ? ' ' + place[1].slice(extra) : ' ');
  } else {
    item.place = PLACE_SHORT.exec(content)?.[0]?.trim() ?? '';
    if (item.place) {
      text = content.replace('在' + item.place, ' ').replace(PLACE_SHORT, ' ');
    } else {
      // 分享的短消息常把地点写进一句话。只拆分明确的活动地点，保留“图书馆预约”等标题。
      const venue = /在\s*(图书馆|体育馆|体育场|操场|礼堂|活动中心)\s*(?=参加|举行|集合|开会|自习|复习|进行)/.exec(content);
      if (venue) {
        item.place = venue[1];
        text = content.replace(venue[0], ' ');
      }
    }
  }
  // 明确改期的通知只按新时间生成草稿，不会修改原有课程。
  const change = /(?:调整至|改到|改为|改至|延期至|推迟至|提前至)(.+)/.exec(text);
  if (change && DATE.test(change[1])) {
    text = text.slice(0, change.index).split(DATE)[0].replace(/(?:从|由|原定于?)\s*$/, '') + ' ' + change[1];
  }
  // 明确标出的截止时间优先，避免题号、发布日期等被当作交作业的日期。
  const deadline = item.homework?.deadline ?? '';
  const timing = DATE.test(deadline) ? deadline : text;
  const date = DATE.exec(timing);
  const day = date ? dayOf(date[0], now, table) : 0;
  const hint = date && /晚|早/.test(date[0]) ? date[0].slice(-1) : '';
  const description = text;
  text = timing.replace(DATE, ' ').replace(/[（(]?(星期|周)[一二三四五六日天][）)]?/, ' ');
  const periods = PERIODS.exec(text);
  const clock = CLOCK.exec(text);
  item.dueAt = day;
  item.allDay = day > 0;
  if (clock) {
    const rest = text.slice(clock.index + clock[0].length);
    const second = /^\s*[-~—–至到]+\s*/.exec(rest);
    text = text.replace(clock[0], ' ');
    if (day) item.dueAt = timeOf(day, clock, hint);
    item.allDay = false;
    if (second) {
      const end = CLOCK.exec(rest.slice(second[0].length));
      if (end && end.index === 0) {
        text = text.replace(second[0] + end[0], ' ');
        if (day) item.until = timeOf(day, end, clock[1] || hint);
        if (day && item.until <= item.dueAt) { item.until = 0; item.warning = '请核对结束时间'; }
      }
    }
  } else if (periods) {
    const begin = Number(periods[1]);
    const end = Number(periods[2]) || begin;
    const startTime = table?.scheduleStructure[begin - 1]?.from;
    const endTime = table?.scheduleStructure[end - 1]?.to;
    if (day && startTime && endTime && end >= begin) {
      item.dueAt = day + (startTime.hour * 60 + startTime.minute) * 60000;
      item.until = day + (endTime.hour * 60 + endTime.minute) * 60000;
      item.allDay = false;
    } else {
      item.dueAt = 0;
      item.warning = '请核对上课节次';
    }
    text = text.replace(PERIODS, ' ');
  }
  if (!item.dueAt || DATE.test(text) || CLOCK.test(text)) {
    item.dueAt = 0;
    item.until = 0;
    item.allDay = false;
    if (!item.warning) item.warning = '日期或时间待确认';
  } else if ((item.until || item.dueAt + (item.allDay ? 86400000 : 0)) < now) item.warning = '时间已过，请核对';
  if (item.homework?.title) {
    item.title = item.homework.title;
    return item;
  }
  if (timing !== description) text = description.replace(deadline, ' ');
  const title = text.replace(/^\s*(?:[-•·]|@全体成员)\s*/g, '')
    .replace(/(?:截止日期|截止时间|截止于|截止到|截至|截止|完成时间|开始时间|考试时间|考试日期|提交时间|日期|时间|标题|任务名称)\s*:?/g, ' ')
    .replace(/请于\s*|^\s*请在\s*|^\s*(?:之)?前(?=提交|完成|交)|\s+(?:之)?前(?=提交|完成|交)/g, '')
    .replace(/^[\s:，,。；;、！]+|[\s:，,。；;、！]+$/g, '').replace(/\s+/g, ' ').trim();
  const summary = item.homework ? title.replace(/^(?:各位同学|同学们|大家好)[,，:!\s]*/, '')
    .replace(/^前(?=提交|完成|交)/, '')
    .split(/[。!;]|[,，](?:请大家|并将|并以|逾期|要求|注意|提交至|上传至)/)[0].trim() : '';
  item.title = (summary || title || source).slice(0, 120);
  return item;
}

function fragments(text: string): string[] {
  const lines = text.normalize('NFKC').replace(/\r/g, '\n').replace(/([。!;])(?=\s*\S)/g, '$1\n').split(/\n+/);
  const parts: string[] = [];
  let block = '';
  let homework = false;
  for (const raw of lines) {
    const line = raw.trim().replace(/[ \t]+/g, ' ')
      .replace(/(\d)\s*(年|月|点|:)\s*(?=\d)/g, '$1$2')
      .replace(/(\d)\s+(日|号)/g, '$1$2');
    if (!line || HEADER.test(line) || /^空教室查询于 /.test(line) || /^\d{1,2}:\d{2}$/.test(line) && !block) continue;
    const newDate = DATE.test(line);
    const numbered = /^(?:[一二三四五六七八九十\d]{1,2}[、.)]\s*|[-•·]\s+)/.test(line);
    const heading = /^[【《]/.test(line) && !/^【(?:截止时间|提交方式|要求|备注|注意事项)】/.test(line);
    const hasDate = DATE.test(block);
    const nextTitle = heading || (numbered && (!homework || newDate)) || (homework && hasDate &&
      /^(?:课程名称|科目|考试日期|考试安排|考试通知|.{1,25}作业通知|.{0,15}(?:读书会|班会|自习|讲座|例会)(?:\s|地点|时间|$))/.test(line));
    const continuation = /^(?:任务地点|(?:考试)?(?:地点|教室|时间)|考场(?:地点|位置|名称)?|地址|座位号?|座号|截止|提交时间|备注|要求)\s*[:：]/.test(line);
    const onlyTime = hasDate && !homework && !block.replace(DATE, '').replace(CLOCK, '').replace(PERIODS, '')
      .replace(/(?:时间|日期|截止|[，,。: \n()])/g, '').trim();
    const anotherDate = newDate && !(homework && /^(?:截止|截至|提交时间|上交时间)/.test(line) &&
      !/(?:截止|截至|提交时间|上交时间)/.test(block));
    const independent = !homework && !onlyTime && !continuation && !CLOCK.test(line) &&
      !PERIODS.test(line) && !PLACE_SHORT.test(line) && !/^(?:请|于|在)/.test(line);
    if (block && (nextTitle || (hasDate && (anotherDate || independent)))) {
      parts.push(block);
      block = '';
      homework = false;
    }
    // 跨行的“作/业”“课后/习题”也是作业标识。保留正文标点，供备注和摘要使用。
    if (!homework) homework = HomeworkNotice.matches(block.slice(-32) + line);
    const content = homework ? line : line.replace(/[。!;]$/, '');
    block += (block ? '\n' : '') + content;
  }
  if (block) parts.push(block);
  return parts;
}

export class TaskRecognition {
  static scan(text: string, now: number, table?: EasTimetable): RecognizedTask[] {
    const result: RecognizedTask[] = [];
    for (const block of fragments(text.trim().slice(0, 8000))) {
      const draft = parseLine(block, now, table);
      if (!result.some(row => row.title === draft.title && row.dueAt === draft.dueAt &&
        row.until === draft.until && row.place === draft.place &&
        (!draft.homework || row.source.replace(/\s/g, '') === draft.source.replace(/\s/g, '')))) result.push(draft);
    }
    return result;
  }

  static fill(row: RecognizedTask, base: LearningTask, context: LearningContext, table?: EasTimetable): LearningTask {
    const next = LearningTaskRules.copy(base);
    next.title = row.title;
    next.note = [base.note.trim(), row.source].filter(value => !!value).join('\n').slice(0, 4000);
    // 每项识别结果创建独立草稿。日期不明确时不能借用上次输入的时间或提醒。
    next.dueAt = row.dueAt;
    next.allDay = next.dueAt > 0 && row.allDay;
    next.remindAt = 0;
    next.notifiedAt = 0;
    if (next.dueAt && base.dueAt && base.remindAt) {
      const lead = LearningTaskRules.deadline(base) - base.remindAt;
      if (lead >= 0) next.remindAt = Math.max(0, LearningTaskRules.deadline(next) - lead);
    }
    if (next.kind === LearningTaskKind.HOMEWORK && !next.subjectId) {
      const course = row.homework?.course.normalize('NFKC').replace(/\s/g, '') ?? '';
      const source = row.source.normalize('NFKC').replace(/\s/g, '');
      const matches = context.subjects.filter(subject => {
        const name = subject.name.normalize('NFKC').replace(/\s/g, '');
        return (!table || subject.timetableId === table.id) && !!name &&
          (course ? course === name : source.includes(name));
      });
      if (matches.length === 1) {
        next.subjectId = matches[0].id;
        next.courseName = matches[0].name;
        next.courseCode = matches[0].code;
        next.timetableId = matches[0].timetableId;
      }
    }
    return next;
  }
}
