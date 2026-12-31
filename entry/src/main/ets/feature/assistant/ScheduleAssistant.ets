import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { StudyOperation, StudyScheduleDraft, samePersonalEvent } from '../../common/model/learning/StudyOperation';
import { EasEventItem, EasEventType, EasTimetable } from '../../common/model/timetable/TimetableModels';
import { STUDY_BUFFER, StudyPeriod, StudyPlanner, StudySlot } from '../learning/StudyPlanner';
import { StudyAssistantService, StudyInputError, StudyScope } from './StudyAssistantService';

/** 日程与自习均为私人事件。后台只能生成草稿，写入沿用学习操作的前台确认和事务回执。 */
export class ScheduleAssistant {
  private static period(value: string): StudyPeriod {
    if (!value || value === '全天' || value === 'any') return StudyPeriod.ANY;
    if (['早上', '上午', 'morning'].includes(value)) return StudyPeriod.MORNING;
    if (['下午', 'afternoon'].includes(value)) return StudyPeriod.AFTERNOON;
    if (['晚上', '晚间', 'evening'].includes(value)) return StudyPeriod.EVENING;
    throw new StudyInputError('自习时段可选上午、下午或晚上，不限时段可省略');
  }

  private static minutes(params: Record<string, Object>): number {
    const raw = params['minutes'];
    if (raw === undefined || raw === null || raw === '') return 60;
    const value: number = typeof raw === 'string' && /^\d+$/.test(raw) ? Number(raw) : typeof raw === 'number' ? raw : 0;
    if (![30, 45, 60, 90, 120].includes(value)) throw new StudyInputError('自习时长可选 30、45、60、90 或 120 分钟');
    return value;
  }

  private static nextDay(day: number): number {
    const date = new Date(day);
    return date.setDate(date.getDate() + 1);
  }

  private static async busy(scope: StudyScope): Promise<EasEventItem[]> {
    return StudyScheduleDraft.busy(scope.events.concat(scope.standalone),
      await RdbHelper.getInstance().getLearningTasks(), scope.table.id);
  }

  private static suggest(table: EasTimetable, busy: EasEventItem[], day: number, minutes: number,
    period: StudyPeriod): StudySlot[] {
    const end = ScheduleAssistant.nextDay(day);
    if (day >= table.endTime || end <= table.startTime) throw new StudyInputError('该日期不在当前课表内，请选择相应学期');
    return StudyPlanner.suggest(table, busy, Math.max(day, Date.now()), minutes, period, end);
  }

  static async query(context: common.Context, params: Record<string, Object>): Promise<Record<string, Object>> {
    const action = StudyAssistantService.text(params, 'action');
    if (action !== 'schedule' && action !== 'study') throw new StudyInputError('不支持此日程查询');
    const day = StudyAssistantService.day(StudyAssistantService.text(params, 'dueDate') || 'today');
    const keyword = StudyAssistantService.text(params, 'keyword').toLowerCase();
    const offset = StudyAssistantService.pagination(params, 'offset', 0, 1000000);
    const limit = StudyAssistantService.pagination(params, 'limit', 10, 50);
    const scope = await StudyAssistantService.scope(context);
    let records: Record<string, Object>[] = [];
    if (action === 'schedule') {
      const end = ScheduleAssistant.nextDay(day);
      records = scope.events.concat(scope.standalone).filter(item => item.type === EasEventType.OTHER &&
        item.to > item.from && item.from < end && item.to > day &&
        (!keyword || item.name.toLowerCase().includes(keyword) || item.place.toLowerCase().includes(keyword)))
        .sort((a, b) => a.from - b.from || a.id.localeCompare(b.id)).map(StudyAssistantService.eventView);
    } else {
      const minutes = ScheduleAssistant.minutes(params);
      const period = ScheduleAssistant.period(keyword);
      const slots = ScheduleAssistant.suggest(scope.table, await ScheduleAssistant.busy(scope), day, minutes, period);
      for (const slot of slots) {
        records.push({ 'date': StudyAssistantService.date(slot.from), 'startTime': StudyAssistantService.time(slot.from),
          'endTime': StudyAssistantService.time(slot.to), 'minutes': minutes,
          'period': ['全天', '上午', '下午', '晚上'][slot.period] });
      }
    }
    const page = records.slice(offset, offset + limit);
    const more = offset + page.length < records.length;
    return { 'status': 'success', 'action': action, 'date': StudyAssistantService.date(day),
      'timetableName': scope.table.name, 'total': records.length, 'returned': page.length, 'records': page,
      'hasMore': more, 'nextOffset': more ? offset + page.length : -1 };
  }

  static async prepare(context: common.Context, params: Record<string, Object>): Promise<Record<string, Object>> {
    const kind = StudyAssistantService.text(params, 'kind');
    if (kind !== 'schedule' && kind !== 'study') throw new StudyInputError('请指定日程或自习');
    const study = kind === 'study';
    const key = StudyAssistantService.text(params, 'requestKey', 80);
    if (!/^[a-zA-Z0-9_-]{8,80}$/.test(key)) throw new StudyInputError('requestKey 需要8至80位字母、数字、横线或下划线');
    const title = StudyAssistantService.text(params, 'title') || (study ? '自习' : '');
    const date = StudyAssistantService.text(params, 'date') || (study ? 'today' : '');
    const start = StudyAssistantService.text(params, 'startTime');
    let end = StudyAssistantService.text(params, 'endTime');
    const place = StudyAssistantService.text(params, 'place');
    if (!title || !date) throw new StudyInputError('请提供日程名称和日期');
    const day = StudyAssistantService.day(date);
    if (study && start && !end) {
      // 指定开始时间后不套用自动推荐的默认时长。推算后与明确给出起止时间的请求共用同一草稿。
      const duration = params['minutes'];
      if (duration === undefined || duration === null || duration === '') throw new StudyInputError('请提供结束时间或自习时长');
      const until = StudyAssistantService.at(day, start) + ScheduleAssistant.minutes(params) * 60000;
      if (until >= ScheduleAssistant.nextDay(day)) throw new StudyInputError('暂不支持跨日安排');
      end = StudyAssistantService.time(until);
      if (StudyAssistantService.at(day, end) !== until) throw new StudyInputError('请检查本地起止时间');
    }
    if ((!start || !end) && (!study || !!start !== !!end)) throw new StudyInputError('请同时提供开始和结束时间');
    const period = start ? StudyPeriod.ANY : ScheduleAssistant.period(StudyAssistantService.text(params, 'keyword').toLowerCase());
    const minutes = start ? 0 : ScheduleAssistant.minutes(params);
    const scope = await StudyAssistantService.scope(context);
    const signature = JSON.stringify({ kind: kind, tableId: scope.table.id, title: title, day: day,
      startTime: start, endTime: end, place: place, minutes: minutes, period: period });
    const db = RdbHelper.getInstance();
    const previous = await db.getStudyOperation(key, true);
    if (previous) {
      if (previous.signature !== signature) return { 'status': 'request_key_conflict',
        'message': '请求编号已被占用，请为当前请求换一个新编号重试一次' };
      return StudyAssistantService.operationView(previous);
    }
    const draft = new StudyScheduleDraft();
    draft.termStart = scope.table.startTime;
    draft.tableCode = scope.table.code;
    const event = draft.event;
    event.type = EasEventType.OTHER;
    event.timetableId = scope.table.id;
    event.name = title;
    event.place = place;
    const busy = await ScheduleAssistant.busy(scope);
    if (start) {
      event.from = StudyAssistantService.at(day, start);
      event.to = StudyAssistantService.at(day, end);
      if (event.to <= event.from) throw new StudyInputError('结束时间需晚于开始时间，暂不支持跨日安排');
    } else {
      const slots = ScheduleAssistant.suggest(scope.table, busy, day, minutes, period);
      if (!slots.length) return { 'status': 'no_slot', 'message': '当天未找到合适的自习时段，请更换日期、时段或时长' };
      event.from = slots[0].from;
      event.to = slots[0].to;
    }
    if (event.from <= Date.now()) throw new StudyInputError('请选择未来的时间');
    if (event.from < scope.table.startTime || (study && event.to > scope.table.endTime)) {
      throw new StudyInputError('请检查日期或切换至相应学期的课表');
    }
    if (scope.events.some(row => samePersonalEvent(row, event))) return { 'status': 'already_exists',
      'message': '相同日程已存在，没有重复添加', 'event': StudyAssistantService.eventView(event) };
    if (StudyScheduleDraft.conflict(busy, event, study ? STUDY_BUFFER : 0)) return { 'status': 'conflict',
      'message': study ? '该时段已被占用或与其他安排间隔不足 10 分钟' : '该时段已有安排，请选择其他时间' };
    const operation = new StudyOperation();
    event.id = 'study-event-' + operation.id;
    operation.kind = study ? 'create_study' : 'create_schedule';
    operation.requestKey = key;
    operation.signature = signature;
    operation.timetableName = scope.table.name;
    operation.schedule = draft;
    return StudyAssistantService.operationView(await db.prepareStudyOperation(operation));
  }
}
