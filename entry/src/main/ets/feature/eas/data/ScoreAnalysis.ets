import { EasCourseScoreItem, EasTermItem } from '../model/EasModels';
import { BenbuGraduateData } from './BenbuGraduateData';
import { LocalScoreStatistics, ScoreTestType, localScoreStatistics, numericScore, scoreErrorMessage } from './ScoreData';

export class ScoreBand {
  label: string;
  count: number = 0;

  constructor(label: string) {
    this.label = label;
  }
}

export class ScoreDistribution {
  bands: ScoreBand[] = [new ScoreBand('<60'), new ScoreBand('[60, 80)'), new ScoreBand('[80, 90)'), new ScoreBand('≥90')];
  counted: number = 0;
  excluded: number = 0;

  // 使用原始显示成绩，等级、通过制和缺考不换算成百分制。
  static band(item: EasCourseScoreItem): number {
    const value = numericScore(item.displayScore());
    return value < 0 ? -1 : value < 60 ? 0 : value < 80 ? 1 : value < 90 ? 2 : 3;
  }

  constructor(items: EasCourseScoreItem[] = []) {
    for (const item of items) {
      const index = ScoreDistribution.band(item);
      if (index < 0) {
        this.excluded++;
      } else {
        this.counted++;
        this.bands[index].count++;
      }
    }
  }
}

export class ScoreTermPoint {
  label: string;
  stats: LocalScoreStatistics;

  constructor(order: number, items: EasCourseScoreItem[]) {
    this.label = Math.floor(order / 10).toString() + '冬春夏秋'.charAt(order % 10);
    this.stats = localScoreStatistics(items);
  }

  value(weighted: boolean): number {
    return weighted ? this.stats.weightedAverage : this.stats.average;
  }
}

// 教务返回的列表可能把选课学期置顶。秋季取学年首年，冬、春、夏取次年。
function orderOf(yearCode: string, termCode: string, termName: string): number {
  const year = /^(\d{4})(?:\s*[-－]\s*(\d{4}))?$/.exec(yearCode.trim());
  const season = /[秋冬寒春夏]/.exec(termName)?.[0] ?? ['', '秋', '春', '夏', '冬'][Number(termCode)];
  if (!year || !season) return 0;
  const calendarYear = season === '秋' ? year[1] : year[2] || year[1];
  return Number(calendarYear) * 10 + '冬春夏秋'.indexOf(season.replace('寒', '冬'));
}

export function termOrder(term: EasTermItem): number {
  return orderOf(term.yearCode, term.termCode, term.termName);
}

export function rowOrder(label: string): number {
  // 兼容学年学期、自然年季节、研究生成绩公布日期以及短代码。
  const normalized = label.replace(/[|｜\s]/g, '').replace(/第?([一二三四1-4])学期$/, (_match: string, ordinal: string) => {
    const index = '一二三四'.indexOf(ordinal);
    return index < 0 ? ordinal : String(index + 1);
  });
  const code = BenbuGraduateData.gradeTerm(normalized);
  const match = /^(\d{4})(?:-(\d{4}))?([1-4])$/.exec(code);
  if (!match) return 0;
  const end = match[2] || String(Number(match[1]) + 1);
  return orderOf(match[1] + '-' + end, match[3], '');
}

const WINDOW_TERMS: number = 6;

export class ScoreTrend {
  points: ScoreTermPoint[] = [];
  missingTerms: number = 0;
  unassigned: number = 0;
  noScores: number = 0;
  limited: boolean = false;
  error: string = '';

  static available(type: ScoreTestType): boolean {
    return type !== ScoreTestType.MIDTERM && type !== ScoreTestType.CREDIT;
  }

  add(order: number, items: EasCourseScoreItem[]): void {
    if (order <= 0) return;
    const point = new ScoreTermPoint(order, items);
    if (point.stats.numericCount) this.points.push(point);
    else this.noScores++;
  }

  private group(items: EasCourseScoreItem[], until: number): void {
    const groups = new Map<number, EasCourseScoreItem[]>();
    for (const item of items) {
      const order = rowOrder(item.termName);
      if (!order) {
        if (ScoreDistribution.band(item) >= 0) this.unassigned++;
        continue;
      }
      if (until && order > until) continue;
      const group = groups.get(order) ?? [];
      group.push(item);
      groups.set(order, group);
    }
    const keys: number[] = [];
    groups.forEach((_items: EasCourseScoreItem[], key: number) => keys.push(key));
    for (const order of keys.sort((a: number, b: number) => a - b)) {
      this.add(order, groups.get(order) ?? []);
    }
  }

  static async load(terms: EasTermItem[], selected: EasTermItem, type: ScoreTestType, current: EasCourseScoreItem[],
    fetch: (term: EasTermItem) => Promise<EasCourseScoreItem[]>, active: () => boolean): Promise<ScoreTrend> {
    const trend = new ScoreTrend();
    if (!ScoreTrend.available(type) || !active()) return trend;
    const end = termOrder(selected);
    const all = terms.find((term: EasTermItem) => term.name === '全部学期' && !term.termCode);
    if (all && selected.equalsKey(all)) {
      trend.group(current, 0);
      return trend;
    }
    if (!end) {
      trend.error = '无法识别所选学期';
      return trend;
    }
    if (all) {
      // 威海本科和本部研究生一次取回整张成绩单，不能把无学期标记的成绩重复计入每学期。
      const transcript = await fetch(all);
      if (active()) trend.group(transcript, end);
      return trend;
    }
    const history = new Map<number, EasTermItem>();
    for (const term of terms) {
      const order = termOrder(term);
      if (order > 0 && order < end) history.set(order, term);
    }
    const orders: number[] = [];
    history.forEach((_term: EasTermItem, order: number) => orders.push(order));
    trend.limited = orders.length >= WINDOW_TERMS;
    // 单学期接口只补查前五个学期，串行请求并在筛选、离开页面后停止。
    for (const order of orders.sort((a: number, b: number) => a - b).slice(1 - WINDOW_TERMS)) {
      const term = history.get(order);
      if (!active() || !term) break;
      try {
        const rows = await fetch(term);
        if (!active()) return trend;
        trend.add(order, rows);
      } catch (error) {
        if (!active()) return trend;
        const message = scoreErrorMessage(error instanceof Error ? error.message : '');
        if (message.includes('重新登录') || message.startsWith('请先在')) {
          trend.error = message;
          break;
        }
        trend.missingTerms++;
      }
    }
    trend.add(end, current);
    return trend;
  }
}
