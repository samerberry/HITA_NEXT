import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { http } from '@kit.NetworkKit';
import { EVALUATION_INDEX, EVALUATION_SITE, EvaluationCourse, EvaluationRow, EvaluationTask,
  evaluationCourses, evaluationTasks } from './TeachingEvaluation';

enum Query {
  LOGIN = 'Login/GetUserContextByToken',
  TASKS = 'Mycos.JP.MyTask.MyTask.GetMyTaskItemByAnswerStatus',
  PENDING = 'FinalMyTask/GetMyTaskItemDetailAsync',
  ANSWERED = 'FinalMyTask/GetMyTaskItemDetailHadAnswerAsync',
  ROSTER = 'FinalTaskAndQuestionnaire/GetFinalQuestionnaireHeaderAsync'
}

interface ResultValue {
  Code?: string;
  Token?: string;
  UniversityCode?: string;
  CurrentSemester?: string;
  Items?: EvaluationRow[];
  CourseList?: EvaluationRow[];
}

interface ApiResult {
  Code?: number;
  Status?: number;
  Success?: boolean;
  Token?: string;
  Value?: ResultValue;
}

interface QueryParams {
  Filters?: Record<string, string>;
  Source?: string;
  Status?: string;
  IsIncludeHistorySemester?: number;
  TaskId?: number;
  EvaType?: string;
  EvaCode?: number;
  StatusNew?: number;
  PersonCode?: string;
  QuestionnaireType?: string;
  QuestionnaireId?: string;
  QId?: string;
}

interface PageContext {
  PageIndex: number;
  PageSize: number;
  SortBy: string;
  Direction: string;
  IsGBKSort: boolean;
}

interface SystemParams {
  DegreeLevel: number;
  Token: string;
  UserCode: string;
  UniversityCode: string;
  ApiName: string;
  ClientTime: string;
  ClientId: string;
  ClientType: number;
  RequestOriginPageAddress: string;
  SERVICE_TYPE?: string;
  Semester?: string;
  PageContext?: PageContext;
}

interface RequestBody {
  SystemParams: SystemParams;
  RequestParams: string | QueryParams;
}

const UNIVERSITY = '40039';
const TASK_PAGE_SIZE = 50;

/** MyCOS's required request encoding, matching Aura. The transport is always HTTPS. */
async function encodeBody(body: RequestBody): Promise<string> {
  try {
    if (canIUse('SystemCapability.Security.CryptoFramework.Key.SymKey')) {
      const encoder = new util.TextEncoder();
      const keyData: cryptoFramework.DataBlob = { data: encoder.encodeInto('nfZYwnW2ppQc3CXr') };
      const key = await cryptoFramework.createSymKeyGenerator('AES128').convertKey(keyData);
      if (canIUse('SystemCapability.Security.CryptoFramework.Cipher')) {
        const cipher = cryptoFramework.createCipher('AES128|ECB|PKCS7');
        await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, null);
        const plain: cryptoFramework.DataBlob = { data: encoder.encodeInto(JSON.stringify(body) + 'd^PrEK&c') };
        const encoded = await cipher.doFinal(plain);
        return new util.Base64Helper().encodeToStringSync(encoded.data);
      }
    }
  } catch (_) {
    throw new Error('评教请求编码失败');
  }
  throw new Error('请在学校网页中查看教学评价');
}

/** Page-scoped read-only session. Never persist a CAS callback, account, token or course list. */
export class TeachingEvaluationClient {
  private clientId: string = util.generateRandomUUID().replace(/-/g, '').toLowerCase();
  private userCode: string = '';
  private token: string = '';
  private semester: string = '';
  private closed: boolean = false;
  private request?: http.HttpRequest;

  close(): void {
    this.closed = true;
    this.request?.destroy();
    this.request = undefined;
    this.userCode = '';
    this.token = '';
    this.semester = '';
  }

  async login(callback: string, expectedStudent: string): Promise<void> {
    if (!callback || this.token) throw new Error('请重新进入评教系统');
    const value = await this.query(Query.LOGIN, callback);
    if (!value.Token || !value.Code || (value.UniversityCode && String(value.UniversityCode) !== UNIVERSITY) ||
      (expectedStudent && expectedStudent !== String(value.Code))) {
      this.close();
      throw new Error('请核对评教账号');
    }
    this.userCode = String(value.Code);
    this.token = value.Token;
    this.semester = value.CurrentSemester || '';
  }

  private async taskRows(finished: boolean): Promise<EvaluationRow[]> {
    const filters: Record<string, string> = {};
    const params: QueryParams = {
      Source: 'pc', Status: finished ? 'Finished' : 'UnFinished', IsIncludeHistorySemester: 1, Filters: filters
    };
    const rows: EvaluationRow[] = [];
    const pageHeads = new Set<string>();
    for (let page = 1; page <= 20; page++) {
      const result = await this.query(Query.TASKS, params, this.semester, page);
      if (!Array.isArray(result.Items)) throw new Error('评教任务读取失败');
      if (!result.Items.length) break;
      const head = String(result.Items[0].TaskId);
      if (pageHeads.has(head)) break;
      pageHeads.add(head);
      rows.push(...result.Items);
      if (result.Items.length < TASK_PAGE_SIZE) break;
    }
    return rows;
  }

  async tasks(): Promise<EvaluationTask[]> {
    // A successful response may rotate the token. Keep successive requests in order.
    const pending = await this.taskRows(false);
    const finished = await this.taskRows(true);
    return evaluationTasks(pending, finished);
  }

  async courses(task: EvaluationTask): Promise<EvaluationCourse[]> {
    const filters: Record<string, string> = {};
    // The detail API reverses the task list's EvaType and EvaCode fields.
    const params: QueryParams = {
      TaskId: task.id, EvaType: task.code, EvaCode: task.kind, StatusNew: task.status === 1 ? 1 : 2, Filters: filters
    };
    const pending = await this.query(Query.PENDING, params, task.semester, 1);
    const answered = await this.query(Query.ANSWERED, params, task.semester, 1);
    if (!Array.isArray(pending.Items) || !Array.isArray(answered.Items)) throw new Error('评教课程读取失败');
    if (!pending.Items.length && !answered.Items.length && task.questionnaire > 0) {
      // Some closed and mid-term tasks expose the course list only in the questionnaire header.
      const roster: QueryParams = {
        TaskId: task.id, PersonCode: this.userCode, QuestionnaireType: task.code,
        QuestionnaireId: String(task.questionnaire), QId: String(task.questionnaire)
      };
      const header = await this.query(Query.ROSTER, roster, task.semester);
      if (!Array.isArray(header.CourseList)) throw new Error('评教课程读取失败');
      return evaluationCourses(task, header.CourseList, []);
    }
    return evaluationCourses(task, pending.Items, answered.Items);
  }

  private async query(api: Query, params: string | QueryParams, semester: string = '',
    page: number = 0): Promise<ResultValue> {
    if (this.closed || (api !== Query.LOGIN && !this.token)) throw new Error('评教登录已过期');
    const service = api === Query.LOGIN ? 'apiservice' : 'questionnaire';
    const path = api === Query.TASKS ? '/service/apis.do?ApiName=' + api : '/' + service + '/' + api;
    const system: SystemParams = {
      DegreeLevel: 0, Token: this.token, UserCode: this.userCode, UniversityCode: UNIVERSITY, ApiName: api,
      ClientTime: new Date(Date.now() + 8 * 3600000).toISOString().slice(0, 19).replace('T', ' '),
      ClientId: this.clientId, ClientType: 0, RequestOriginPageAddress: EVALUATION_INDEX
    };
    if (api !== Query.TASKS) system.SERVICE_TYPE = service;
    if (semester) system.Semester = semester.slice(0, 11);
    if (page > 0) {
      const context: PageContext = {
        PageIndex: page, PageSize: api === Query.TASKS ? TASK_PAGE_SIZE : 9999,
        SortBy: api === Query.TASKS ? 'QuestionnaireName' : 'CourseName', Direction: 'asc', IsGBKSort: false
      };
      system.PageContext = context;
    }
    const data = await encodeBody({ SystemParams: system, RequestParams: params });
    if (this.closed) throw new Error('已退出教学评价');
    const request = http.createHttp();
    this.request = request;
    try {
      const headers: Record<string, string> = {
        'Content-Type': 'application/json; charset=utf-8', 'Accept': 'application/json',
        'Origin': EVALUATION_SITE, 'Referer': EVALUATION_INDEX
      };
      const response = await request.request(EVALUATION_SITE + path, {
        method: http.RequestMethod.POST, header: headers, extraData: data, expectDataType: http.HttpDataType.STRING,
        maxRedirects: 0, usingCache: false, connectTimeout: 8000, readTimeout: 15000
      });
      if (this.closed || response.responseCode !== 200 || typeof response.result !== 'string') {
        throw new Error('评教服务暂不可用');
      }
      const result = JSON.parse(response.result) as ApiResult;
      if (!result?.Value || Number(result.Code ?? 0) !== 0 || result.Success === false ||
        Number(result.Status ?? 200) >= 400) throw new Error('评教服务暂不可用');
      if (result.Token) this.token = result.Token;
      return result.Value;
    } catch (_) {
      throw new Error('评教服务暂不可用');
    } finally {
      if (this.request === request) {
        request.destroy();
        this.request = undefined;
      }
    }
  }
}
