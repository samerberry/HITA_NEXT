import { EasLegacyCourseCatalogParser as Catalog } from './EasLegacyCourseCatalogParser';
import { scoreHtmlText } from './ScoreData';

export type AcademicPost = (path: string, body: string) => Promise<string>;

export function academicBody(fields: Map<string, string>): string {
  const pairs: string[] = [];
  fields.forEach((value: string, key: string) => {
    pairs.push(encodeURIComponent(key) + '=' + encodeURIComponent(value));
  });
  return pairs.join('&');
}

function pageFields(html: string): Map<string, string> {
  const page = /<form\b[^>]*\bname\s*=\s*["']?page\b[^>]*>[\s\S]*?<\/form>/i.exec(html);
  return Catalog.parseFormFields(page ? page[0] : html, 'pageNo') ?? new Map<string, string>();
}

// The pager and query filters are separate forms. Keep both sets of hidden fields.
export async function academicPages(path: string, filters: Map<string, string>, post: AcademicPost,
  firstPage?: string): Promise<string[]> {
  const pages: string[] = [];
  let fields = new Map<string, string>(filters);
  let count = 1;
  for (let n = 1; n <= count; n++) {
    // The first query submits only queryform. Sending pageNo here can return an empty table.
    if (n > 1) fields.set('pageNo', String(n));
    const html = n === 1 && firstPage !== undefined ? firstPage : await post(path, academicBody(fields));
    const pager = pageFields(html);
    const start = html.search(/<[^>]*class\s*=\s*["'][^"']*\blist-page\b[^"']*["'][^>]*>/i);
    const nav = start >= 0 ? html.slice(start, start + 12000).split(/<\/(?:ul|nav)>/i)[0] : '';
    const selected = /(?:class\s*=\s*["'][^"']*\bcur\b[^"']*["']|aria-current\s*=\s*["']page["'])[^>]*>(?:\s*<[^>]*>)*\s*(\d+)/i.exec(nav);
    const current = Number(selected?.[1] || pager.get('pageNo') || '1');
    const links = /<(?:a|button)\b[^>]*>\s*(\d+)\s*<\//gi;
    let link = links.exec(nav);
    while (link) {
      count = Math.max(count, Number(link[1]));
      link = links.exec(nav);
    }
    count = Math.max(count, Number(pager.get('pageCount') || '1'));
    if (current !== n || !Number.isInteger(count) || count > 80 || pages.includes(html)) {
      throw new Error('教务分页不完整，请重试');
    }
    const marker = filters.has('pageKkxn') ? 'pageKkxn' : filters.has('pageXnxqks') ? 'pageXnxqks' : 'pageXnxq';
    const form = /<form\b[^>]*\bname\s*=\s*["']?queryform\b[^>]*>[\s\S]*?<\/form>/i.exec(html);
    const query = Catalog.parseFormFields(form ? form[0] : html, marker);
    if (query && query.get(marker) !== filters.get(marker)) throw new Error('教务返回了其他学期或学年');
    pages.push(html);
    fields = pager;
    filters.forEach((value: string, key: string) => fields.set(key, value));
    query?.forEach((value: string, key: string) => {
      if (!filters.has(key)) fields.set(key, value);
    });
  }
  return pages;
}

export function academicChoices(html: string, name: string): Map<string, string> {
  const result = new Map<string, string>();
  const select = new RegExp('<select\\b[^>]*\\bname\\s*=\\s*["\']?' + name +
    '\\b[^>]*>([\\s\\S]*?)<\\/select>', 'i').exec(html);
  if (!select) return result;
  const pattern = /<option\b([^>]*)>([\s\S]*?)(?=<option\b|<\/option>|$)/gi;
  let row = pattern.exec(select[1]);
  while (row) {
    const value = /\bvalue\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i.exec(row[1]);
    if (value) result.set(value[1] ?? value[2] ?? value[3], scoreHtmlText(row[2]).replace(/^\[[^\]]+\]\s*/, ''));
    row = pattern.exec(select[1]);
  }
  return result;
}

// The linked major select is populated after load from this server-rendered initial value.
export function academicMajor(html: string): string {
  const code = /\bvar\s+zydm\s*=\s*["']([A-Za-z0-9._-]{1,40})["']/.exec(html)?.[1] ?? '';
  return code === 'null' || code === 'undefined' ? '' : code;
}
