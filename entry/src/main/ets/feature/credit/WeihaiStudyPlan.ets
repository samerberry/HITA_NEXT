import { EasApiClient, EasApiClientOptions, EasHttpMethod } from '../eas/EasApiClient';
import { EasCampus, EasSession } from '../eas/EasSession';
import { isExpiredEasResponse } from '../eas/EasSessionStatus';
import { easWebLoginConfigFor } from '../eas/webLogin/EasWebLoginConfig';
import { DemoAccount } from '../eas/demo/DemoAccount';
import { ScoreService } from '../eas/ScoreService';
import { EasTermItem, EasCourseScoreItem } from '../eas/model/EasModels';
import { academicMajor, academicBody, academicChoices, academicPages } from '../eas/data/WeihaiAcademic';
import { EasLegacyCourseCatalogParser as Catalog, LegacyCourseAttributes } from '../eas/data/EasLegacyCourseCatalogParser';
import { localScoreStatistics, scoreHtmlText, ScoreTestType } from '../eas/data/ScoreData';

const PLAN = '/zxjh/queryZxkc';
const EXPIRED = '教务会话已失效，请重新登录';
const INVALID = '培养方案读取不完整，请刷新重试';

export class PlanYear {
  title: string = '';
  courses: LegacyCourseAttributes[] = [];
  passed: number = 0;
}

export class WeihaiStudyPlan {
  profile: string = '';
  profileKey: string = '';
  years: PlanYear[] = [];
  requirements: string[] = [];
  notes: string[] = [];
  notices: string[] = [];
  target: number = 0;
  private targets: Set<number> = new Set<number>();

  private recordTarget(value: number): void {
    if (!Number.isFinite(value) || value <= 0 || value > 1000) return;
    this.targets.add(value);
    this.target = this.targets.size === 1 ? value : 0;
    if (this.targets.size > 1 && !this.notices.includes('不同方向的毕业总学分不一致，请按本人方向设置目标')) {
      this.notices.push('不同方向的毕业总学分不一致，请按本人方向设置目标');
    }
  }
  earned: number = 0;
  matched: number = 0;
  scoresReady: boolean = false;
  passed: Map<string, EasCourseScoreItem> = new Map<string, EasCourseScoreItem>();
  categories: string[] = [];
  outside: EasCourseScoreItem[] = [];

  static key(code: string, name: string): string {
    return code.trim() ? code.trim().toUpperCase() : 'name:' + Catalog.nameKey(name);
  }

  reconcile(scores: EasCourseScoreItem[]): void {
    const planned = new Map<string, LegacyCourseAttributes>();
    for (const year of this.years) {
      for (const course of year.courses) planned.set(WeihaiStudyPlan.key(course.code, course.name), course);
    }
    for (const row of scores) {
      if (localScoreStatistics([row]).passed !== 1) continue;
      const key = WeihaiStudyPlan.key(row.courseCode, row.courseName);
      const previous = this.passed.get(key);
      if (!previous || previous.credits < row.credits) this.passed.set(key, row);
    }
    const sums = new Map<string, number>();
    this.passed.forEach((row: EasCourseScoreItem, key: string) => {
      const course = planned.get(key);
      if (course) this.matched += row.credits;
      else this.outside.push(row);
      const category = course?.category || row.courseCategory || course?.property || row.courseProperty || '未分类';
      sums.set(category, (sums.get(category) ?? 0) + row.credits);
      this.earned += row.credits;
    });
    sums.forEach((credits: number, label: string) => {
      this.categories.push(label + ' · ' + Number(credits.toFixed(2)) + ' 学分');
    });
    for (const year of this.years) {
      year.passed = year.courses.filter((c: LegacyCourseAttributes) =>
        this.passed.has(WeihaiStudyPlan.key(c.code, c.name))).length;
    }
    this.scoresReady = true;
  }

  // Preserve separate module, track and category requirements. They may overlap.
  readDetails(html: string, notes: boolean): void {
    const lines = notes ? this.notes : this.requirements;
    const tables = html.match(/<table\b[^>]*>[\s\S]*?<\/table>/gi) ?? [];
    for (const table of tables) {
      let headers: string[] = [];
      const rows = table.match(/<tr\b[^>]*>[\s\S]*?<\/tr>/gi) ?? [];
      for (const row of rows) {
        const cells = (row.match(/<t[dh]\b[^>]*>[\s\S]*?<\/t[dh]>/gi) ?? [])
          .map((cell: string) => scoreHtmlText(cell));
        const labels = cells.map((v: string) => v.replace(/\s/g, ''));
        const targetIndex = headers.findIndex((label: string) => /^毕业(?:要求)?总学分$/.test(label));
        if (targetIndex >= 0 && cells.length === headers.length && /^\d+(?:\.\d+)?$/.test(cells[targetIndex] ?? '')) {
          this.recordTarget(Number(cells[targetIndex]));
        }
        if (labels.some((label: string) => /^毕业(?:要求)?总学分$/.test(label)) && cells.length > 1 &&
          !cells.some((v: string) => /^\d+(?:\.\d+)?$/.test(v))) {
          headers = labels;
          continue;
        }
        if (notes ? labels.includes('年级') && labels.includes('专业') :
          labels.some((v: string) => ['专业方向名称', '模块代码', '模块名称', '课程类别'].includes(v)) &&
          labels.some((v: string) => v.includes('学分'))) {
          headers = labels;
          continue;
        }
        if (!headers.length || !cells.length) continue;
        const parts: string[] = [];
        cells.forEach((value: string, i: number) => {
          const title = headers[i] ?? '';
          if (value && title !== '序号' && title !== '操作') {
            parts.push((title && cells.length > 1 ? title + ' ' : '') + value);
          }
        });
        if (parts.length) lines.push(parts.join(' · '));
      }
    }
    const text = scoreHtmlText(html);
    const total = /毕业(?:要求)?总学分\s*[:：]?\s*(\d+(?:\.\d+)?)/g;
    let match = total.exec(text);
    while (match) {
      this.recordTarget(Number(match[1]));
      match = total.exec(text);
    }
    if (!notes && !lines.length && !this.target) {
      this.notices.push(text.includes('尚未发布') ? '教务提示培养方案尚未发布，暂无毕业学分要求' :
        '毕业学分要求表暂无数据，可自行设置目标');
    }
  }
}

export class WeihaiPlanService {
  private api: EasApiClient;
  private scores: ScoreService;

  constructor(api: EasApiClient = new EasApiClient(), scores: ScoreService = new ScoreService()) {
    this.api = api;
    this.scores = scores;
  }

  async query(session: EasSession, active: () => boolean): Promise<WeihaiStudyPlan> {
    if (session.campus !== EasCampus.WEIHAI || session.getStudentType() !== '1' ||
      DemoAccount.isSession(session) || !session.isLogin()) throw new Error(INVALID);
    const request = async (path: string, body?: string): Promise<string> => {
      if (!active()) throw new Error(INVALID);
      const options = new EasApiClientOptions();
      options.method = body === undefined ? EasHttpMethod.GET : EasHttpMethod.POST;
      options.useCache = false;
      options.weihaiRefererPath = PLAN;
      options.body = body ?? '';
      options.extraHeaders.set('Content-Type', 'application/x-www-form-urlencoded;charset=UTF-8');
      options.extraHeaders.set('Accept', 'text/html');
      const response = await this.api.request(session, easWebLoginConfigFor(session.campus, '1'), path, options);
      if (isExpiredEasResponse(response)) throw new Error(EXPIRED);
      if (!active() || response.statusCode !== 200) throw new Error(INVALID);
      return response.body;
    };
    const plan = new WeihaiStudyPlan();
    const html = await request(PLAN);
    const form = /<form\b[^>]*\bname\s*=\s*["']?queryform\b[^>]*>[\s\S]*?<\/form>/i.exec(html)?.[0] ?? html;
    const fields = Catalog.parseFormFields(form, 'pageKkxn');
    const years = Array.from(academicChoices(form, 'pageKkxn').keys()).filter((v: string) => /^[1-9]\d?$/.test(v));
    const identity = ['pageNj', 'pageYxdm', 'pageZydm'];
    if (!fields || !years.length || years.length > 12) throw new Error(INVALID);
    if (!fields.get('pageZydm')) fields.set('pageZydm', academicMajor(html));
    const profile: string[] = [];
    for (const name of identity) {
      const value = fields.get(name);
      if (!value) throw new Error(INVALID);
      profile.push(academicChoices(form, name).get(value) || value);
    }
    plan.profile = profile.join(' · ');
    plan.profileKey = identity.map((key: string) => fields.get(key) ?? '').join(':');
    for (const year of years) {
      const filters = new Map<string, string>(fields);
      filters.set('pageKkxn', year);
      filters.set('pageKkxq', '');
      filters.set('pageKcmc', '');
      const group = new PlanYear();
      group.title = '第 ' + year + ' 学年';
      const pages = await academicPages(PLAN, filters, request);
      for (const page of pages) {
        const queryForm = /<form\b[^>]*\bname\s*=\s*["']?queryform\b[^>]*>[\s\S]*?<\/form>/i.exec(page);
        const returned = Catalog.parseFormFields(queryForm?.[0] ?? page, 'pageKkxn');
        if (returned && !returned.get('pageZydm')) returned.set('pageZydm', academicMajor(page));
        if (!returned || returned.get('pageKkxn') !== year ||
          identity.some((key: string) => returned.has(key) && returned.get(key) !== fields.get(key))) throw new Error(INVALID);
        const rows = Catalog.parseTables(page);
        if (!rows.length && !/无记录|暂无数据|没有符合|没有查询到/.test(scoreHtmlText(page)) &&
          !/课程名称[\s\S]*学分/.test(scoreHtmlText(page))) throw new Error(INVALID);
        group.courses.push(...rows);
      }
      plan.years.push(group);
    }
    if (!plan.years.some((year: PlanYear) => year.courses.length > 0)) throw new Error(INVALID);
    for (const path of ['/zxjh/queryZxfx', '/zxjh/queryZxbz']) {
      const notes = path.endsWith('Zxbz');
      try {
        plan.readDetails(await request(path, academicBody(fields)), notes);
      } catch (error) {
        if (!active()) throw new Error(INVALID);
        if (session.loginExpired || (error instanceof Error && error.message === EXPIRED)) throw new Error(EXPIRED);
        plan.notices.push(notes ? '方案备注暂不可用' : '毕业学分要求暂不可用');
      }
    }
    try {
      const rows = await this.scores.weihaiTranscript(session, new EasTermItem(), ScoreTestType.ALL, active);
      if (!active()) throw new Error(INVALID);
      if (rows.length > 0) plan.reconcile(rows);
      else plan.notices.push('暂无期末成绩，期中成绩不计入已获学分');
    } catch (error) {
      if (!active()) throw new Error(INVALID);
      if (session.loginExpired || (error instanceof Error && error.message.includes('教务会话'))) throw new Error(EXPIRED);
      plan.notices.push('期末成绩未完整读取，暂不计算已修学分');
    }
    return plan;
  }
}
