import { EasCampus, EasSession, ShenzhenCookieScope } from './EasSession';

const TEACHING_NAMES: string[] = ['SESSION', 'JSESSIONID', 'route', 'session', 'platformMultilingual_-_edu.cn'];

export function sameShenzhenSession(a: EasSession, b: EasSession): boolean {
  return a.campus === EasCampus.SHENZHEN && b.campus === a.campus && !a.demoMode && !b.demoMode &&
    a.stuId === b.stuId && a.getStudentType() === b.getStudentType() &&
    a.sessionGeneration === b.sessionGeneration && a.webBaseUrl === b.webBaseUrl;
}

export function validShenzhenPayload(body: string): boolean {
  try {
    const parsed = JSON.parse(body) as Object;
    if (Array.isArray(parsed)) {
      const rows = parsed as Object[];
      return rows.length > 0 && typeof rows[0] === 'object' && rows[0] !== null;
    }
    const data = parsed as Record<string, Object>;
    if (data['success'] === false || data['error']) return false;
    const code = data['code'];
    if (code !== undefined && !['0', '200'].includes(String(code))) return false;
    const payload = data['content'] ?? data['data'] ?? data['list'];
    return payload !== null && typeof payload === 'object';
  } catch (_) {
    return false;
  }
}

export function shenzhenCookiesFor(session: EasSession, path: string): Map<string, string> {
  const result = new Map<string, string>(session.webCookies);
  const scopes = session.shenzhenScopes.slice().sort((a: ShenzhenCookieScope, b: ShenzhenCookieScope) =>
    a.path.length - b.path.length);
  for (const item of scopes) {
    if (item.expires > 0 && item.expires <= Date.now()) {
      if (item.path === '/') result.delete(item.name);
      continue;
    }
    if (path === item.path || path.startsWith(item.path.endsWith('/') ? item.path : item.path + '/')) {
      result.set(item.name, item.value);
    }
  }
  return result;
}

// Only accept teaching cookies from the verified route. Even parent-domain cookies stay on this route.
export function shenzhenUpdates(base: string, path: string, header: string): ShenzhenCookieScope[] {
  const updates: ShenzhenCookieScope[] = [];
  for (const line of header.split(/\n|,(?=\s*[\w.-]+=)/)) {
    const parts = line.trim().split(';');
    const equals = parts[0].indexOf('=');
    const item = new ShenzhenCookieScope();
    item.name = parts[0].substring(0, equals).trim();
    if (!TEACHING_NAMES.includes(item.name)) continue;
    item.value = parts[0].substring(equals + 1).trim();
    if (/[^\x21-\x7e]/.test(item.value) || item.value.length > 4096) continue;
    item.path = path.substring(0, path.lastIndexOf('/')) || '/';
    let valid = true;
    let persistent = false;
    let age: number | undefined = undefined;
    for (let i = 1; i < parts.length; i++) {
      const attr = parts[i].trim();
      const value = attr.substring(attr.indexOf('=') + 1).trim();
      if (/^domain=/i.test(attr)) {
        const domain = value.toLowerCase().replace(/^\./, '');
        if (domain !== base.substring(8) && domain !== 'hitsz.edu.cn') valid = false;
      }
      if (/^path=/i.test(attr)) item.path = value;
      if (/^expires=/i.test(attr)) {
        persistent = true;
        item.expires = Date.parse(value);
      }
      if (/^max-age=/i.test(attr) && /^-?\d+$/.test(value)) age = Number(value);
    }
    if (!valid || !item.path.startsWith('/') || item.path.length > 256) continue;
    if (age !== undefined) item.expires = age <= 0 ? -1 : Date.now() + age * 1000;
    if (!Number.isFinite(item.expires)) continue;
    if ((persistent || age !== undefined) && item.expires <= Date.now()) item.value = '';
    updates.push(item);
  }
  return updates;
}
