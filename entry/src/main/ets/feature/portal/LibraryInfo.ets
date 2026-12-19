import { http } from '@kit.NetworkKit';

export interface LibraryLine {
  title: string;
  detail: string;
  url: string;
}

function clean(value: string): string {
  return value.replace(/<\/p>/gi, ' ').replace(/<br\s*\/?>/gi, ' ').replace(/<[^>]*>/g, '').replace(/&nbsp;|&#160;/gi, ' ')
    .replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/\s+/g, ' ').trim();
}

export function searchUrl(base: string, weihai: boolean, keyword: string): string {
  const text = encodeURIComponent(keyword.trim());
  return weihai ? base + '?q0=' + text + '&sType0=any&pageSize=50&sort=score&desc=true' :
    base + '?strSearchType=keyword&strText=' + text;
}

export function hoursFromPage(html: string, weihai: boolean): LibraryLine[] {
  const body = html.split('class="wp_articlecontent">')[1]?.split('</div>')[0] ?? '';
  const rows: LibraryLine[] = [];
  if (weihai) {
    let heading = '';
    for (const paragraph of body.match(/<p\b[^>]*>[\s\S]*?<\/p>/gi) ?? []) {
      const value = clean(paragraph);
      if (/^[１-９1-9][.．]/.test(value)) {
        heading = value.slice(2).replace(/：$/, '');
      } else if (heading && value.length > 0) {
        const last = rows[rows.length - 1];
        if (last && last.title === heading) last.detail += '\n' + value;
        else rows.push({ title: heading, detail: value, url: '' });
      }
    }
  } else {
    for (const row of body.match(/<tr\b[^>]*>[\s\S]*?<\/tr>/gi) ?? []) {
      const cells = (row.match(/<td\b[^>]*>[\s\S]*?<\/td>/gi) ?? []).map((cell: string) => clean(cell));
      if (cells.length >= 3 && /\d+[:：]\d+/.test(cells[2])) {
        rows.push({ title: cells[0] + ' · ' + cells[1], detail: cells[2], url: '' });
      }
    }
  }
  return rows;
}

export function noticesFromPage(html: string, site: string, weihai: boolean): LibraryLine[] {
  const links = /<a\b[^>]*\bhref=['"]\/(\d{4})\/(\d{4})\/(c\d+a\d+)\/page\.htm['"][^>]*>([\s\S]*?)<\/a>/gi;
  const rows: LibraryLine[] = [];
  let match = links.exec(html);
  while (match && rows.length < 20) {
    if (match[3].startsWith(weihai ? 'c3547a' : 'c14793a')) {
      const url = site + match[1] + '/' + match[2] + '/' + match[3] + '/page.htm';
      const title = clean(match[4].split('</span>')[0]);
      const detail = match[1] + '-' + match[2].slice(0, 2) + '-' + match[2].slice(2);
      if (title && !rows.some((item: LibraryLine) => item.url === url)) rows.push({ title: title, detail: detail, url: url });
    }
    match = links.exec(html);
  }
  return rows;
}

export async function libraryHtml(url: string): Promise<string> {
  const client = http.createHttp();
  try {
    const response = await client.request(url, {
      method: http.RequestMethod.GET, expectDataType: http.HttpDataType.STRING, maxRedirects: 0,
      connectTimeout: 6000, readTimeout: 8000, usingCache: false
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') throw new Error('图书馆网页加载失败');
    return response.result;
  } finally {
    client.destroy();
  }
}
