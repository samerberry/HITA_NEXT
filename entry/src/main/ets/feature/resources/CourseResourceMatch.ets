import { CourseResource } from './CourseCatalog';

/** Only course metadata is needed to match the public catalogues locally. */
export class CourseResourceTarget {
  timetableId: string = '';
  subjectId: string = '';
  campus: string = '';
  name: string = '';
  code: string = '';
  title: string = '';
  key: string = '';
}

class Match {
  item: CourseResource;
  score: number;
  constructor(item: CourseResource, score: number) {
    this.item = item;
    this.score = score;
  }
}

export class CourseResourceMatch {
  static readonly SOURCES: string[] = ['HOA', 'HITCS', '薪火笔记社'];

  static normalize(text: string): string {
    return text.toUpperCase().replace(/Ⅳ/g, 'IV').replace(/Ⅲ/g, 'III').replace(/Ⅱ/g, 'II').replace(/Ⅰ/g, 'I')
      .replace(/（一）|\(一\)/g, 'I').replace(/（二）|\(二\)/g, 'II')
      .replace(/[\s·•._\-—－（）()《》【】[\]、,，：:]/g, '');
  }

  private static baseName(text: string): string {
    // 同名的不同难度和分册只作候选，不能把它们当成相同课号。
    const base = text.replace(/[ⅠⅡⅢⅣ一二三四上中下ABCDXIV1234]+$/, '');
    return base.length >= 2 ? base : text;
  }

  private static similarity(term: string, label: string, manual: boolean): number {
    if (!term || !label) return 0;
    if (label === term) return 800;
    if (manual) return label.includes(term) ? (label.startsWith(term) ? 440 : 380) : 0;
    const a = CourseResourceMatch.baseName(term);
    const b = CourseResourceMatch.baseName(label);
    if (a === b) return 650;
    if (Math.min(a.length, b.length) >= 3 && (a.includes(b) || b.includes(a))) return 420;
    return 0;
  }

  /** 先按课号匹配度排序，再折叠同名且指向同一份资料的课号。原始目录仍可按课号搜索。 */
  static distinct(results: CourseResource[], linked: CourseResource[]): CourseResource[] {
    const seen = new Set<string>();
    const keep = (item: CourseResource): boolean => {
      if (item.source !== '薪火笔记社' || !item.repoId) return true;
      const key = item.repoId + ':' + item.name;
      if (seen.has(key)) return false;
      seen.add(key);
      return true;
    };
    linked.forEach(keep);
    return results.filter(keep);
  }

  /** An empty user query restores course recommendations. A manual query never mixes in unrelated matches. */
  static search(items: CourseResource[], target: CourseResourceTarget, query: string, selectedSource: string,
    linked: CourseResource[]): CourseResource[] {
    const typed = CourseResourceMatch.normalize(query.trim());
    const name = typed || CourseResourceMatch.normalize(target.name);
    const title = typed || CourseResourceMatch.normalize(target.title);
    const code = typed || CourseResourceMatch.normalize(target.code);
    const manual = !!typed;
    const matches: Match[] = [];
    const seen = new Set<string>(linked.map((item: CourseResource) => item.url));
    for (const item of items) {
      if ((selectedSource && item.source !== selectedSource) || seen.has(item.url)) continue;
      const id = CourseResourceMatch.normalize(item.code);
      const label = CourseResourceMatch.normalize(item.name);
      let score = CourseResourceMatch.similarity(name, label, manual);
      if (title && title !== name) score = Math.max(score, CourseResourceMatch.similarity(title, label, manual));
      if (code && id) {
        if (id === code) score = 1100;
        else if (/^PE100[A-Z0-9]$/.test(code) && id === 'PE100X') score = 950;
        else if (manual && id.includes(code)) score = Math.max(score, 500);
      }
      if (score < 800) {
        for (const alias of item.aliases) {
          const value = CourseResourceMatch.normalize(alias);
          score = Math.max(score, CourseResourceMatch.similarity(name, value, manual) - 40);
        }
      }
      if (score <= 0) continue;
      if ((target.campus === 'SHENZHEN' && item.source === 'HOA') ||
        (target.campus === 'BENBU' && item.source !== 'HOA')) score += 15;
      matches.push(new Match(item, score));
      seen.add(item.url);
    }
    matches.sort((a: Match, b: Match): number => b.score - a.score ||
      a.item.name.length - b.item.name.length || a.item.name.localeCompare(b.item.name) ||
      a.item.code.localeCompare(b.item.code));
    return matches.map((match: Match) => match.item);
  }
}
