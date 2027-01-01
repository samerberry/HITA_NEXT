import { InsightIntentExecutor, insightIntent } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AcademicAssistant } from '../feature/assistant/AcademicAssistant';
import { ContactAssistant } from '../feature/assistant/ContactAssistant';
import { RoomAssistant } from '../feature/assistant/RoomAssistant';
import { ScheduleAssistant } from '../feature/assistant/ScheduleAssistant';
import { StudyInputError } from '../feature/assistant/StudyAssistantService';
import { TimetableExecutionContext } from '../feature/assistant/TimetableExecutionContext';

const QUERY_ACTIONS: string[] = ['grades', 'credits', 'rooms', 'study', 'schedule', 'contacts'];
const DRAFT_KINDS: string[] = ['study', 'schedule'];
const RESULT_STATES: string[] = ['success', 'ok', 'invalid_params', 'login_required', 'unavailable', 'error',
  'needs_selection', 'needs_confirmation', 'request_key_conflict', 'already_exists', 'no_slot', 'conflict',
  'pending', 'saved', 'cancelled', 'expired'];

/** 只查询或准备日程草稿。确认和回执仍由 StudyIntentExecutor 处理。 */
export default class CampusIntentExecutor extends InsightIntentExecutor {
  async onExecuteInUIAbilityBackgroundMode(name: string,
    parameters: Record<string, Object>): Promise<insightIntent.ExecuteResult> {
    if (name !== 'CampusQuery' && name !== 'PrepareSchedule') return CampusIntentExecutor.unsupported();
    // Only literal labels and allowlisted values enter hilog, even for malformed inputs.
    const route = name === 'CampusQuery' ?
      'CampusQuery action=' + (QUERY_ACTIONS.find(value => value === parameters?.['action']) ?? 'unknown') :
      'PrepareSchedule kind=' + (DRAFT_KINDS.find(value => value === parameters?.['kind']) ?? 'unknown');
    hilog.info(0x0000, 'HitaCampus', 'begin tool=%{public}s', route);
    try {
      const execution = TimetableExecutionContext.current();
      if (!execution) throw new Error('Application unavailable');
      await execution.startup;
      if (execution !== TimetableExecutionContext.current()) throw new Error('Application context changed');
      let data: Record<string, Object>;
      if (name === 'PrepareSchedule') {
        const kind = parameters['kind'];
        if (kind !== 'study' && kind !== 'schedule') throw new StudyInputError('请选择日程或自习');
        data = await ScheduleAssistant.prepare(execution.context, parameters);
      } else {
        const action = parameters['action'];
        if (action === 'grades' || action === 'credits') data = await AcademicAssistant.query(execution.context, parameters);
        else if (action === 'contacts') data = await ContactAssistant.query(execution.context, parameters);
        else if (action === 'rooms') data = await RoomAssistant.query(execution.context, parameters);
        else if (action === 'schedule' || action === 'study') data = await ScheduleAssistant.query(execution.context, parameters);
        else throw new StudyInputError('请选择办事查、成绩、学分、空教室、日程或自习查询');
      }
      if (execution !== TimetableExecutionContext.current()) throw new Error('Application context changed');
      const status = data['status'];
      const code = status === 'invalid_params' ? 2 :
        status === 'login_required' || status === 'unavailable' || status === 'error' ? 3 : 0;
      return CampusIntentExecutor.result(code, data, route);
    } catch (error) {
      // Never return internal errors, account information, or raw query parameters.
      const invalid = error instanceof StudyInputError;
      return CampusIntentExecutor.result(invalid ? 2 : 3, { 'status': 'error',
        'message': invalid ? (error as Error).message : '校园工具执行失败，请打开 HITA 后重试' }, route);
    }
  }

  async onExecuteInUIAbilityForegroundMode(_name: string, _parameters: Record<string, Object>,
    _stage: window.WindowStage): Promise<insightIntent.ExecuteResult> {
    return CampusIntentExecutor.unsupported();
  }

  private static unsupported(): insightIntent.ExecuteResult {
    return CampusIntentExecutor.result(4, { 'status': 'unsupported', 'message': '不支持此工具或执行模式' });
  }

  private static result(code: number, data: Record<string, Object>, route: string = ''): insightIntent.ExecuteResult {
    const payload = JSON.stringify(data);
    if (route) {
      const status = RESULT_STATES.find(value => value === data['status']) ?? 'unknown';
      hilog.info(0x0000, 'HitaCampus', 'return tool=%{public}s code=%{public}d status=%{public}s', route, code, status);
    }
    return { code: code, result: { data: payload } };
  }
}
