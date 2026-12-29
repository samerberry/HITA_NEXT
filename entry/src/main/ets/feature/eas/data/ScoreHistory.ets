import { EasCourseScoreItem, EasTermItem } from '../model/EasModels';
import { rowOrder, ScoreTrend, termOrder } from './ScoreAnalysis';
import { scoreErrorMessage, ScoreTestType } from './ScoreData';

function normalized(text: string): string {
  return text.normalize('NFKC').toLowerCase().replace(/\s/g, '');
}

export class ScoreHistoryView {
  items: EasCourseScoreItem[] = [];
  trend?: ScoreTrend;
}

/** 成绩单按学期分组。同名课、同课号、重修及补考均保留教务原始记录。 */
export class ScoreHistory {
  private groups: Map<number, EasCourseScoreItem[]> = new Map<number, EasCourseScoreItem[]>();
  missing: string[] = [];
  unassigned: number = 0;
  error: string = '';

  static terms(terms: EasTermItem[]): EasTermItem[] {
    const found = new Map<number, EasTermItem>();
    for (const term of terms) {
      const order = termOrder(term);
      if (order && (!found.has(order) || term.isCurrent)) found.set(order, term);
    }
    const result: EasTermItem[] = [];
    found.forEach((term: EasTermItem) => result.push(term));
    return result.sort((a: EasTermItem, b: EasTermItem) => termOrder(a) - termOrder(b));
  }

  static label(term: EasTermItem | undefined): string {
    if (!term) return '';
    const order = termOrder(term);
    return Math.floor(order / 10).toString() + '冬春夏秋'.charAt(order % 10);
  }

  private groupTranscript(terms: EasTermItem[], items: EasCourseScoreItem[]): void {
    const start = termOrder(terms[0]);
    const end = termOrder(terms[terms.length - 1]);
    for (const item of items) {
      const order = rowOrder(item.termName);
      if (!order) {
        this.unassigned++;
        continue;
      }
      if (order < start || order > end) continue;
      const group = this.groups.get(order) ?? [];
      group.push(item);
      this.groups.set(order, group);
    }
  }

  /** terms 已按时间升序去重。单学期教务从最近的学期开始串行读取，身份失效时立即停止。 */
  static async load(terms: EasTermItem[], all: EasTermItem | undefined,
    fetch: (term: EasTermItem) => Promise<EasCourseScoreItem[]>, active: () => boolean): Promise<ScoreHistory> {
    const history = new ScoreHistory();
    if (!terms.length || !active()) return history;
    if (all) {
      const rows = await fetch(all);
      if (active()) history.groupTranscript(terms, rows);
      return history;
    }
    for (let i = terms.length - 1; i >= 0; i--) {
      const term = terms[i];
      if (!active()) break;
      try {
        const items = await fetch(term);
        if (!active()) break;
        history.groups.set(termOrder(term), items);
      } catch (error) {
        if (!active()) break;
        const message = scoreErrorMessage(error instanceof Error ? error.message : '');
        if (message.includes('重新登录') || message.startsWith('请先在')) {
          history.error = message;
          break;
        }
        history.missing.push(ScoreHistory.label(term));
      }
    }
    if (!history.groups.size && !history.error && history.missing.length) {
      history.error = '所选学期均读取失败，请稍后重试';
    }
    return history;
  }

  filter(keyword: string, type: ScoreTestType): ScoreHistoryView {
    const query = normalized(keyword);
    const view = new ScoreHistoryView();
    if (ScoreTrend.available(type)) view.trend = new ScoreTrend();
    const orders: number[] = [];
    this.groups.forEach((_items: EasCourseScoreItem[], order: number) => orders.push(order));
    for (const order of orders.sort((a: number, b: number) => a - b)) {
      const rows = this.groups.get(order) ?? [];
      const filtered = !query ? rows : rows.filter((item: EasCourseScoreItem) =>
        normalized(item.courseName).includes(query) || normalized(item.courseCode).includes(query));
      if (filtered.length) {
        view.items.unshift(...filtered);
        view.trend?.add(order, filtered);
      }
    }
    return view;
  }
}
