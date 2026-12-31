import { CreditGroup, OfficialCreditProgress } from './CreditModels';
import { CreditStatus, creditStatus } from './CreditStatus';
import { WeihaiStudyPlan } from './WeihaiStudyPlan';

export class CreditGap {
  label: string;
  groupId: string;
  credits: number;
  count: number;

  constructor(label: string, groupId: string, credits: number, count: number = 0) {
    this.label = label;
    this.groupId = groupId;
    this.credits = credits;
    this.count = count;
  }
}

export class CreditCandidate {
  key: string = '';
  code: string = '';
  name: string = '';
  credits: number = 0;
  groupId: string = '';
  groupName: string = '';
  term: string = '';
  nature: string = '';
  required: boolean = false;
  status: CreditStatus = CreditStatus.UNKNOWN;

  canTry(): boolean {
    return this.credits > 0 && this.status !== CreditStatus.UNKNOWN && this.status !== CreditStatus.PENDING;
  }

  missingRequired(): boolean {
    return this.required && (this.status === CreditStatus.OPEN || this.status === CreditStatus.FAILED);
  }
}

export class CreditTrial {
  credits: number = 0;
  count: number = 0;
  remaining: number | undefined = undefined;
  gaps: CreditGap[] = [];
}

function positive(value: number): number {
  return Number.isFinite(value) ? Math.max(0, Number(value.toFixed(2))) : 0;
}

function mandatory(value: string): boolean {
  // 不能把“限选”“选修组中必选一门”等要求拆成每一门必修。
  return /^(?:公共|通识|专业|公共基础|专业基础|学科基础|学位|核心|基础)?必修(?:课|课程)?(?:[（(](?:考试|考查)[）)])?$/
    .test(value.replace(/\s/g, ''));
}

/** 只汇总方案明确返回的要求。类别、课组及总学分可能互相重叠，分别计算。 */
export class CreditAdvice {
  remaining: number | undefined = undefined;
  gaps: CreditGap[] = [];
  candidates: CreditCandidate[] = [];
  notices: string[] = [];
  requiredCount: number = 0;
  studyingCount: number = 0;

  static current(progress: OfficialCreditProgress): boolean {
    return !progress.currentTerm || progress.currentTerm === progress.term;
  }

  static openGroups(progress: OfficialCreditProgress): CreditGroup[] {
    if (!CreditAdvice.current(progress)) return [];
    const byId = new Map<string, CreditGroup>();
    for (const group of progress.groups) byId.set(group.id, group);
    return progress.groups.filter((group: CreditGroup) => {
      if (group.passed || group.hasChildren || group.name === '无') return false;
      const visited = new Set<string>();
      let parent = byId.get(group.parentId);
      while (parent) {
        if (parent.passed || visited.has(parent.id)) return false;
        visited.add(parent.id);
        parent = byId.get(parent.parentId);
      }
      return true;
    });
  }

  static shenzhen(progress: OfficialCreditProgress): CreditAdvice {
    const result = new CreditAdvice();
    if (progress.remaining !== undefined) result.remaining = positive(progress.remaining);
    if (!CreditAdvice.current(progress)) {
      result.notices.push('课组明细仅反映当前学期，请切回当前学期查看课程建议。');
      return result;
    }
    for (const item of progress.categories) {
      if (item.passed || !item.remainingKnown || !positive(item.remaining)) continue;
      const label = [item.name, item.direction, item.language, item.nature].filter((v: string) => !!v).join(' · ');
      result.gaps.push(new CreditGap(label, '', positive(item.remaining)));
    }
    const statuses = new Map<string, CreditStatus>();
    for (const record of progress.records) {
      const key = WeihaiStudyPlan.key(record.code, record.name);
      const status = creditStatus(record.score);
      if (status > (statuses.get(key) ?? CreditStatus.UNKNOWN)) statuses.set(key, status);
    }
    const options = new Map<string, CreditCandidate>();
    for (const group of CreditAdvice.openGroups(progress)) {
      const credits = group.creditsKnown ? positive((group.required ?? 0) - group.completed) : 0;
      const count = group.countKnown ? positive((group.requiredCourses ?? 0) - group.completedCourses) : 0;
      if (credits || count) result.gaps.push(new CreditGap(group.name, group.id, credits, count));
      for (const row of group.courses) {
        const key = WeihaiStudyPlan.key(row.code, row.name);
        const status = row.completed ? CreditStatus.PASSED : row.status;
        if (status > (statuses.get(key) ?? CreditStatus.UNKNOWN)) statuses.set(key, status);
        result.add(options, row.code, row.name, row.credits, row.nature, row.term, group.id, group.name);
      }
    }
    options.forEach((item: CreditCandidate) => { item.status = statuses.get(item.key) ?? CreditStatus.UNKNOWN; });
    result.finish(options);
    return result;
  }

  static weihai(plan: WeihaiStudyPlan, manualTarget: number): CreditAdvice {
    const result = new CreditAdvice();
    if (!plan.scoresReady) {
      result.notices.push('暂无完整的期末成绩，暂不能核对待修课程。');
      return result;
    }
    const target = plan.target || manualTarget;
    if (target > 0) result.remaining = positive(target - plan.matched);
    if (plan.outside.length) {
      result.notices.push('按已匹配学分估算。还有 ' + plan.outside.length + ' 门已通过课程可在下方核对关联。');
    }
    plan.groupTargets.forEach((required: number, group: string) => {
      const gap = positive(required - (plan.groupCredits.get(group) ?? 0));
      if (gap) result.gaps.push(new CreditGap(group, group, gap));
    });
    const options = new Map<string, CreditCandidate>();
    for (const year of plan.years) {
      for (const row of year.courses) {
        const key = WeihaiStudyPlan.key(row.code, row.name);
        if (plan.passed.has(key) || plan.recognized.has(key)) continue;
        const term = [year.title, row.termText.split('|')[1]].filter((s: string) => !!s).join(' ');
        const nature = row.property || (mandatory(row.category) ? row.category : '');
        result.add(options, row.code, row.name, row.credit, nature, term, row.category, row.category);
      }
    }
    options.forEach((item: CreditCandidate) => { item.status = plan.attempts.get(item.key) ?? CreditStatus.OPEN; });
    result.finish(options);
    return result;
  }

  private add(options: Map<string, CreditCandidate>, code: string, name: string, credits: number, nature: string,
    term: string, groupId: string, groupName: string): void {
    const key = WeihaiStudyPlan.key(code, name);
    const previous = options.get(key);
    if (previous) {
      // 同一课号只计一次。若归属或学分不唯一，不猜测应抵扣哪个课组。
      if (previous.groupId !== groupId) {
        previous.groupId = '';
        previous.groupName = '多课组';
      }
      if (previous.credits !== credits) previous.credits = 0;
      if (previous.nature !== nature) {
        previous.required = false;
        previous.nature = '性质待核对';
      }
      return;
    }
    const item = new CreditCandidate();
    item.key = key;
    item.code = code;
    item.name = name;
    item.credits = positive(credits);
    item.groupId = groupId;
    item.groupName = groupName;
    item.term = term;
    item.nature = nature;
    item.required = mandatory(nature);
    options.set(key, item);
  }

  private finish(options: Map<string, CreditCandidate>): void {
    options.forEach((item: CreditCandidate) => {
      if (item.status === CreditStatus.PASSED) return;
      if (item.missingRequired()) this.requiredCount++;
      if (item.status === CreditStatus.STUDYING) this.studyingCount++;
      this.candidates.push(item);
    });
    const priority = (item: CreditCandidate): number => {
      if (item.missingRequired()) return item.status === CreditStatus.FAILED ? 0 : 1;
      if (item.status === CreditStatus.STUDYING) return 2;
      if (!item.canTry()) return 5;
      return this.gaps.some((gap: CreditGap) => !!gap.groupId && gap.groupId === item.groupId) ? 3 : 4;
    };
    this.candidates.sort((a: CreditCandidate, b: CreditCandidate) => priority(a) - priority(b));
    if (this.remaining === undefined) this.notices.push('暂无总学分缺口，仅按已有要求核对。');
  }

  /** 试算不修改成绩、方案或本机认领。只抵扣归属唯一的课组，不推测跨类认定。 */
  trial(selected: string[]): CreditTrial {
    const chosen = new Set<string>(selected);
    const trial = new CreditTrial();
    trial.gaps = this.gaps.map((gap: CreditGap) => new CreditGap(gap.label, gap.groupId, gap.credits, gap.count));
    for (const item of this.candidates) {
      if (!chosen.has(item.key) || !item.canTry()) continue;
      trial.count++;
      trial.credits = positive(trial.credits + item.credits);
      const gap = trial.gaps.find((row: CreditGap) => !!row.groupId && row.groupId === item.groupId);
      if (gap) {
        gap.credits = positive(gap.credits - item.credits);
        gap.count = positive(gap.count - 1);
      }
    }
    if (this.remaining !== undefined) trial.remaining = positive(this.remaining - trial.credits);
    return trial;
  }
}
