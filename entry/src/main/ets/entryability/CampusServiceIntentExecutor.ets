import { InsightIntentExecutor, insightIntent } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { TimetableExecutionContext } from '../feature/assistant/TimetableExecutionContext';
import { EasCampus } from '../feature/eas/EasSession';
import { EasSessionStore } from '../feature/eas/EasSessionStore';

interface ServicePageParams {
  campus: EasCampus;
  studentType?: string;
}

/** Opens a local page only. Never forward plugin parameters to the page or page contents to the agent. */
export default class CampusServiceIntentExecutor extends InsightIntentExecutor {
  async onExecuteInUIAbilityBackgroundMode(_name: string,
    _parameters: Record<string, Object>): Promise<insightIntent.ExecuteResult> {
    return CampusServiceIntentExecutor.result(4, 'unsupported', '校园服务只能在前台打开');
  }

  async onExecuteInUIAbilityForegroundMode(name: string, parameters: Record<string, Object>,
    stage: window.WindowStage): Promise<insightIntent.ExecuteResult> {
    if (name !== 'OpenCampusService') {
      return CampusServiceIntentExecutor.result(4, 'unsupported', '不支持此前台工具');
    }
    const service = parameters?.['service'];
    const url = typeof service === 'string' ? CampusServiceIntentExecutor.page(service) : '';
    if (!url) {
      return CampusServiceIntentExecutor.result(2, 'invalid_params', '请选择办事查、场地借用、校长信箱、财务查询或教学评价');
    }
    try {
      const execution = TimetableExecutionContext.current();
      if (!execution) throw new Error('Application unavailable');
      await execution.startup;
      await CampusServiceIntentExecutor.waitForContent(execution, stage);
      const store = EasSessionStore.getInstance();
      await store.init(execution.context);
      const session = await store.loadPreferred();
      if (execution !== TimetableExecutionContext.current()) throw new Error('Application changed');
      const params: ServicePageParams = { campus: session?.campus ?? EasCampus.SHENZHEN };
      if (service === 'evaluation') {
        if (session?.demoMode) {
          return CampusServiceIntentExecutor.result(3, 'unavailable', '演示账号无法打开教学评价');
        }
        params.studentType = session?.getStudentType() ?? '1';
      }

      const router = stage.getMainWindowSync().getUIContext().getRouter();
      const current = router.getState();
      const previous = current.params as ServicePageParams | undefined;
      const samePage = current.name === url || 'pages/' + current.name === url;
      const sameAccountScope = previous?.campus === params.campus && previous?.studentType === params.studentType;
      if (!samePage || (service !== 'venue' && !sameAccountScope)) {
        // The venue page loads the preferred session itself and handles missing or expired logins.
        if (service === 'venue') await router.pushUrl({ url: url });
        else await router.pushUrl({ url: url, params: params });
      }
      if (execution !== TimetableExecutionContext.current()) throw new Error('Application changed');
      return CampusServiceIntentExecutor.result(0, 'opened');
    } catch (_) {
      return CampusServiceIntentExecutor.result(3, 'unavailable', '暂时无法打开校园服务，请在 HITA 中重试');
    }
  }

  private static page(service: string): string {
    switch (service) {
      case 'contacts': return 'pages/CampusContactsPage';
      case 'venue': return 'pages/VenueBorrowingPage';
      case 'mailbox': return 'pages/PresidentMailboxPage';
      case 'finance': return 'pages/FinancePage';
      case 'evaluation': return 'pages/TeachingEvaluationPage';
      default: return '';
    }
  }

  // The foreground callback can precede the first loadContent callback on a cold start.
  private static async waitForContent(execution: TimetableExecutionContext, stage: window.WindowStage): Promise<void> {
    for (let attempt = 0; attempt < 100; attempt++) {
      if (execution !== TimetableExecutionContext.current()) throw new Error('Application changed');
      try {
        if (stage.getMainWindowSync().getUIContext().getRouter().getStackSize() > 0) return;
      } catch (_) {
        // The stage may not yet have an attached UIContext.
      }
      await new Promise<void>((resolve) => { setTimeout(resolve, 50); });
    }
    throw new Error('Window unavailable');
  }

  private static result(code: number, status: string, message: string = ''): insightIntent.ExecuteResult {
    const data: Record<string, Object> = { 'status': status };
    if (message) data['message'] = message;
    return { code: code, result: { data: JSON.stringify(data) } };
  }
}
