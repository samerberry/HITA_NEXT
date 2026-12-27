/** 公开课程目录项。只保留检索、展示和打开原站所需的字段。 */
export class CourseResource {
  source: string = '';
  name: string = '';
  code: string = '';
  url: string = '';
  aliases: string[] = [];
  detail: string = '';
  repoId?: string;
}

interface HitcsNode {
  type?: string;
  path?: string;
}

interface HitcsTree {
  tree?: HitcsNode[];
  truncated?: boolean;
}

interface FireworksEntry {
  code: string;
  name: string;
  aliases?: string[];
  hasMaterial?: boolean;
  fileCount?: number;
  repoId?: string;
}

interface FireworksCatalog {
  courses?: FireworksEntry[];
}

const HOA_SITE: string = 'https://hoa.moe';
const HITCS_FOLDER: string = 'https://github.com/radiant-abyss/HITCS/tree/main/';
const FIREWORKS_SITE: string = 'https://fireworks.jwyihao.top';

function displayText(value: string): boolean {
  return typeof value === 'string' && value.length > 0 && value.length <= 120 &&
    value.trim() === value && !/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(value);
}

function folderName(value: string): boolean {
  return displayText(value) && !value.startsWith('.') && !/[\\/%?#:]/.test(value);
}

function hitcsUrl(category: string, name: string): string {
  if (!folderName(category) || !folderName(name)) return '';
  try {
    return HITCS_FOLDER + encodeURIComponent(category) + '/' + encodeURIComponent(name);
  } catch (_) {
    return '';
  }
}

function alias(item: CourseResource, value: string): void {
  if (displayText(value) && value !== item.name && !item.aliases.includes(value) && item.aliases.length < 16) {
    item.aliases.push(value);
  }
}

export class CourseCatalog {
  static url(source: string): string {
    if (source === 'HOA') return HOA_SITE + '/docs/';
    if (source === 'HITCS') return 'https://api.github.com/repos/radiant-abyss/HITCS/git/trees/main?recursive=1';
    if (source === '薪火笔记社') return FIREWORKS_SITE + '/course-catalog.json';
    return '';
  }

  /** 对网络结果和本地缓存使用相同的校验，禁止跳到其他域名、任意路径或带参数的地址。 */
  static valid(item: CourseResource): boolean {
    if (!item || !displayText(item.name) || typeof item.url !== 'string' || !item.url || item.url.length > 2500 ||
      typeof item.code !== 'string' || typeof item.detail !== 'string' || (item.detail && !displayText(item.detail)) ||
      !Array.isArray(item.aliases) || item.aliases.length > 16 || !item.aliases.every(displayText)) return false;
    if (item.source === 'HOA') {
      const match = /^https:\/\/hoa\.moe\/docs\/20\d{2}\/[A-Za-z0-9_-]{1,64}\/[A-Za-z0-9_-]{1,64}\/([A-Z]{2,16}\d{3,10}[A-Z0-9]{0,10})$/.exec(item.url);
      return match !== null && item.code === match[1];
    }
    if (item.source === 'HITCS') return item.code === '' && item.url === hitcsUrl(item.detail, item.name);
    if (item.source === '薪火笔记社') {
      if (item.repoId !== undefined && (typeof item.repoId !== 'string' ||
        !/^[A-Za-z0-9_-]{1,80}$/.test(item.repoId))) return false;
      return /^[A-Za-z0-9_-]{1,32}$/.test(item.code) && item.url === FIREWORKS_SITE + '/courses/' + item.code;
    }
    return false;
  }

  static parse(source: string, raw: string): CourseResource[] {
    if (!raw || typeof raw !== 'string' || raw.length > 20 * 1024 * 1024) return [];
    try {
      if (source === 'HOA') return CourseCatalog.hoa(raw);
      if (source === 'HITCS') return CourseCatalog.hitcs(JSON.parse(raw) as HitcsTree);
      if (source === '薪火笔记社') return CourseCatalog.fireworks(JSON.parse(raw) as FireworksCatalog);
    } catch (_) {
      // 外部目录不可用时，调用方可继续使用其他来源。
    }
    return [];
  }

  private static hoa(raw: string): CourseResource[] {
    // Next.js 内嵌的课表树中，多份培养方案可能引用同一课号。只读页面字段，不执行脚本。
    const html = raw.replace(/\\"/g, '"');
    const page = /"type"\s*:\s*"page"\s*,\s*"name"\s*:\s*"([^"\\]{1,120})"\s*,\s*"url"\s*:\s*"(\/docs\/[^"\\]{1,180})"/g;
    const byCode = new Map<string, CourseResource>();
    let match: RegExpExecArray | null = page.exec(html);
    while (match !== null) {
      const item = new CourseResource();
      item.source = 'HOA';
      item.name = match[1].trim();
      item.code = match[2].slice(match[2].lastIndexOf('/') + 1);
      item.url = HOA_SITE + match[2];
      if (CourseCatalog.valid(item)) {
        const existing = byCode.get(item.code);
        if (existing) alias(existing, item.name);
        else byCode.set(item.code, item);
      }
      match = page.exec(html);
    }
    return Array.from(byCode.values());
  }

  private static hitcs(root: HitcsTree): CourseResource[] {
    if (!root || !Array.isArray(root.tree) || root.truncated === true) return [];
    const result: CourseResource[] = [];
    const seen = new Set<string>();
    for (const node of root.tree) {
      if (node?.type !== 'tree' || typeof node.path !== 'string' || node.path.length > 241 || seen.has(node.path)) continue;
      const parts = node.path.split('/');
      if (parts.length !== 2) continue;
      const item = new CourseResource();
      item.source = 'HITCS';
      item.detail = parts[0];
      item.name = parts[1];
      item.url = hitcsUrl(item.detail, item.name);
      if (!CourseCatalog.valid(item)) continue;
      seen.add(node.path);
      result.push(item);
    }
    return result;
  }

  private static fireworks(root: FireworksCatalog): CourseResource[] {
    if (!root || !Array.isArray(root.courses)) return [];
    const byCode = new Map<string, CourseResource>();
    for (const course of root.courses) {
      if (course?.hasMaterial !== true || !displayText(course.code) || !displayText(course.name)) continue;
      const item = new CourseResource();
      item.source = '薪火笔记社';
      item.name = course.name;
      item.code = course.code;
      item.url = FIREWORKS_SITE + '/courses/' + item.code;
      if (typeof course.repoId === 'string' && /^[A-Za-z0-9_-]{1,80}$/.test(course.repoId)) {
        item.repoId = course.repoId;
      }
      const count = course.fileCount ?? 0;
      if (Number.isSafeInteger(count) && count > 0) item.detail = count.toString() + ' 份资料';
      if (!CourseCatalog.valid(item)) continue;
      // 多个课号可能共用一个资料仓库，按课号合并才能保留精确匹配。
      const target = byCode.get(item.code) ?? item;
      alias(target, item.name);
      if (Array.isArray(course.aliases)) {
        for (const value of course.aliases.slice(0, 16)) alias(target, value);
      }
      byCode.set(item.code, target);
    }
    return Array.from(byCode.values());
  }
}
