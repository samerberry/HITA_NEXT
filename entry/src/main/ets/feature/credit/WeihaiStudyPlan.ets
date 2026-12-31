import { EasApiClient, EasApiClientOptions, EasHttpMethod } from '../eas/EasApiClient';
import { EasCampus, EasSession } from '../eas/EasSession';
import { isExpiredEasResponse } from '../eas/EasSessionStatus';
import { easWebLoginConfigFor } from '../eas/webLogin/EasWebLoginConfig';
import { DemoAccount } from '../eas/demo/DemoAccount';
import { ScoreService } from '../eas/ScoreService';
import { EasTermItem, EasCourseScoreItem } from '../eas/model/EasModels';
import { academicMajor, academicBody, academicChoices, academicPages } from '../eas/data/WeihaiAcademic';
import { EasLegacyCourseCatalogParser as Catalog, LegacyCourseAttributes } from '../eas/data/EasLegacyCourseCatalogParser';
import { scoreHtmlText, ScoreTestType } from '../eas/data/ScoreData';
import { CreditStatus, creditStatus } from './CreditStatus';

const PLAN = '/zxjh/queryZxkc';
const EXPIRED = '教务会话已失效，请重新登录';
const INVALID = '培养方案读取不完整，请刷新重试';

export class PlanYear {
  title: string = '';
  courses: LegacyCourseAttributes[] = [];
  passed: number = 0;
}

/** 本机只保存两端的键。名称、学分和是否通过均从当次教务查询取得。 */
export interface PlanClaim {
  source: string;
  target: string;
}

export interface ClaimTarget {
  key: string;
  title: string;
  detail: string;
}

export interface AppliedClaim {
  row: EasCourseScoreItem;
  target: ClaimTarget;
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
  attempts: Map<string, CreditStatus> = new Map<string, CreditStatus>();
  groupTargets: Map<string, number> = new Map<string, number>();
  groupCredits: Map<string, number> = new Map<string, number>();
  categories: string[] = [];
  outside: EasCourseScoreItem[] = [];
  groups: string[] = [];
  // 课组要求页可能暂时缺失。保存时保留全部原始记录，claims 仅用于本次可验证的匹配。
  storedClaims: PlanClaim[] = [];
  claims: PlanClaim[] = [];
  applied: AppliedClaim[] = [];
  recognized: Map<string, EasCourseScoreItem> = new Map<string, EasCourseScoreItem>();

  static key(code: string, name: string): string {
    return code.trim() ? code.trim().toUpperCase() : 'name:' + Catalog.nameKey(name);
  }

  static scoreKey(row: EasCourseScoreItem): string {
    return WeihaiStudyPlan.key(row.courseCode, row.courseName);
  }

  /** 只允许认领本方案有明确名称的课组或还没有通过的课程。 */
  claimTargets(): ClaimTarget[] {
    const targets: ClaimTarget[] = [];
    const groups = new Set<string>(this.groups);
    const listed = new Set<string>();
    for (const year of this.years) {
      for (const course of year.courses) {
        const group = course.category;
        if (group) groups.add(group);
        const key = WeihaiStudyPlan.key(course.code, course.name);
        if (this.passed.has(key) || this.recognized.has(key) || listed.has(key)) continue;
        listed.add(key);
        const detail = [year.title, course.code, group, course.credit >= 0 ? course.credit + ' 学分' : '']
          .filter((text: string) => !!text).join(' · ');
        targets.push({ key: 'course:' + key, title: course.name, detail });
      }
    }
    groups.forEach((group: string) => {
      targets.push({ key: 'group:' + group, title: group, detail: '课组' });
    });
    return targets;
  }

  /** 始终从原始通过成绩重算，撤销、刷新、重修均不能叠加学分。 */
  withClaims(claims: PlanClaim[]): WeihaiStudyPlan {
    const next = new WeihaiStudyPlan();
    next.profile = this.profile;
    next.profileKey = this.profileKey;
    next.target = this.target;
    next.groups = this.groups;
    next.groupTargets = new Map<string, number>(this.groupTargets);
    next.requirements = this.requirements;
    next.notes = this.notes;
    next.notices = this.notices;
    next.years = this.years.map((year: PlanYear) => {
      const copy = new PlanYear();
      copy.title = year.title;
      copy.courses = year.courses;
      return copy;
    });
    if (this.scoresReady) next.reconcile(Array.from(this.passed.values()), claims);
    next.attempts = new Map<string, CreditStatus>(this.attempts);
    return next;
  }

  /** 预览与保存共用同一计算，空目标仅撤销这一门课。 */
  withClaimChange(source: string, target: string): WeihaiStudyPlan {
    const updated = this.storedClaims.filter((claim: PlanClaim) => claim.source !== source);
    if (target) updated.push({ source, target });
    const next = this.withClaims(updated);
    const valid = target ? next.claims.some((claim: PlanClaim) => claim.source === source && claim.target === target) :
      this.claims.some((claim: PlanClaim) => claim.source === source);
    if (!valid) throw new Error('关联目标已变更');
    return next;
  }

  reconcile(scores: EasCourseScoreItem[], claims: PlanClaim[] = []): void {
    this.earned = 0;
    this.matched = 0;
    this.passed.clear();
    this.attempts.clear();
    this.groupCredits.clear();
    this.recognized.clear();
    this.categories = [];
    this.outside = [];
    this.storedClaims = claims.slice();
    this.claims = [];
    this.applied = [];
    const planned = new Map<string, LegacyCourseAttributes>();
    for (const year of this.years) {
      for (const course of year.courses) planned.set(WeihaiStudyPlan.key(course.code, course.name), course);
    }
    for (const row of scores) {
      const key = WeihaiStudyPlan.scoreKey(row);
      const status = row.displayScore() === '—' ? CreditStatus.PENDING : creditStatus(row.displayScore());
      if (status !== CreditStatus.PASSED) {
        if (status > (this.attempts.get(key) ?? CreditStatus.UNKNOWN)) this.attempts.set(key, status);
        continue;
      }
      const previous = this.passed.get(key);
      if (!previous || previous.credits < row.credits) this.passed.set(key, row);
    }
    const targets = new Map<string, ClaimTarget>();
    if (claims.length) {
      for (const choice of this.claimTargets()) targets.set(choice.key, choice);
    }
    const manual = new Map<string, string>();
    for (const claim of claims) {
      const row = this.passed.get(claim.source);
      const choice = targets.get(claim.target);
      if (!row || !choice || planned.has(claim.source) || manual.has(claim.source)) continue;
      if (claim.target.startsWith('course:')) {
        const key = claim.target.slice('course:'.length);
        const course = planned.get(key);
        if (!course || this.recognized.has(key)) continue;
        this.recognized.set(key, row);
        manual.set(claim.source, course.category || course.property);
      } else {
        manual.set(claim.source, choice.title);
      }
      this.claims.push(claim);
      this.applied.push({ row, target: choice });
    }
    const sums = new Map<string, number>();
    this.passed.forEach((row: EasCourseScoreItem, key: string) => {
      const course = planned.get(key);
      const credits = Number.isFinite(row.credits) ? Math.max(0, row.credits) : 0;
      if (course || manual.has(key)) {
        this.matched += credits;
        const group = manual.get(key) || course?.category;
        if (group) this.groupCredits.set(group, (this.groupCredits.get(group) ?? 0) + credits);
      } else this.outside.push(row);
      const category = manual.get(key) || course?.category || row.courseCategory || course?.property || row.courseProperty || '未分类';
      sums.set(category, (sums.get(category) ?? 0) + credits);
      this.earned += credits;
    });
    sums.forEach((credits: number, label: string) => {
      this.categories.push(label + ' · ' + Number(credits.toFixed(2)) + ' 学分');
    });
    for (const year of this.years) {
      year.passed = year.courses.filter((c: LegacyCourseAttributes) => {
        const key = WeihaiStudyPlan.key(c.code, c.name);
        return this.passed.has(key) || this.recognized.has(key);
      }).length;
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
          labels.some((v: string) => ['专业方向名称', '模块代码', '模块名称', '课程类别', '课组名称'].includes(v)) &&
          labels.some((v: string) => v.includes('学分'))) {
          headers = labels;
          continue;
        }
        if (!headers.length || !cells.length) continue;
        if (!notes && cells.length === headers.length) this.readGroupTarget(headers, cells);
        const parts: string[] = [];
        cells.forEach((value: string, i: number) => {
          const title = headers[i] ?? '';
          if (!notes && cells.length === headers.length && /^(模块名称|课程类别|课组名称)$/.test(title) &&
            value && !/^(-+|无|合计|总计)$/.test(value) && !this.groups.includes(value)) this.groups.push(value);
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

  /** 仅接收单一明确课组的学分下限。方向表、学分上限和普通“学分”列不能用于倒推毕业要求。 */
  private readGroupTarget(headers: string[], cells: string[]): void {
    const names = headers.filter((s: string) => /^(课组名称|课程类别)$/.test(s));
    const limits = headers.filter((s: string) => /^(要求学分|最低学分|应修学分|最低要求学分)$/.test(s));
    if (names.length !== 1 || limits.length !== 1 || headers.some((s: string) => /方向|模块|专业名称/.test(s))) return;
    const group = cells[headers.indexOf(names[0])].trim();
    const value = cells[headers.indexOf(limits[0])].trim();
    if (!group || /^(-+|无|合计|总计)$/.test(group) || !/^\d+(?:\.\d+)?$/.test(value)) return;
    // 同名的多个要求可能来自不同方向或课程性质，不合计。
    this.groupTargets.set(group, this.groupTargets.has(group) ? 0 : Number(value));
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
