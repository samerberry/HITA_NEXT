import { CardBalance } from './CampusCard';

export const BENBU_PORTAL_HOME = 'https://i.hit.edu.cn/portal/home/';
export const BENBU_CARD_URL = 'https://i.hit.edu.cn/portal/card/detail';

export function isBenbuCardPage(url: string): boolean {
  return /^https:\/\/i\.hit\.edu\.cn(?::443)?\/portal\/card\/detail\/?(?:[?#].*)?$/.test(url);
}

export function isBenbuHome(url: string): boolean {
  return /^https:\/\/i\.hit\.edu\.cn(?::443)?\/portal(?:\/home)?\/?(?:[?#].*)?$/.test(url);
}

export function normalizeBalanceReply(raw: string): string {
  if (!raw || raw === '""') return '';
  if (raw === '"missing"') return 'missing';
  if (raw === '"failed"') return 'failed';
  return raw;
}

// Only inspect the visible portal card. Do not read cookies, card numbers or transaction rows.
export const BENBU_CARD_SCRIPT: string = `(function () {
  if (location.origin !== 'https://i.hit.edu.cn' ||
      !['/portal/card/detail', '/portal/card/detail/'].includes(location.pathname)) return '';
  for (const label of document.querySelectorAll('[class*="statistic-title"]')) {
    if (label.innerText.trim() !== '卡内余额' || !label.getClientRects().length) continue;
    const amount = label.nextElementSibling;
    const card = label.closest('[class*="card-body"]');
    if (!amount || !card || !amount.getClientRects().length || card.querySelector('[class*="skeleton"]')) continue;
    for (const key of card.querySelectorAll('span')) {
      if (key.innerText.trim() !== '编号' || !key.getClientRects().length) continue;
      const value = key.parentElement.nextElementSibling;
      if (!value || !value.getClientRects().length) continue;
      const id = value.innerText.trim();
      if (id && amount.innerText.trim()) return JSON.stringify([id, amount.innerText.trim()]);
    }
  }
  return '';
})()`;

// The portal displays yuan directly, unlike the Shenzhen API which returns cents.
export function parseBenbuCard(raw: string, studentId: string): CardBalance | undefined {
  if (!raw) return undefined;
  let data: Object;
  try {
    data = JSON.parse(raw) as Object;
    if (typeof data === 'string') data = JSON.parse(data as string) as Object;
  } catch (_) {
    return undefined;
  }
  if (!Array.isArray(data) || data.length !== 2) return undefined;
  const fields = data as string[];
  if (typeof fields[0] !== 'string' || typeof fields[1] !== 'string' || !fields[0].trim()) return undefined;
  if (studentId.trim() && fields[0].trim() !== studentId.trim()) {
    throw new Error('门户账号与当前教务账号不一致，请切换账号');
  }
  const value = fields[1].trim();
  if (!/^[¥￥]?\s*-?(?:\d{1,9}|\d{1,3}(?:,\d{3}){1,2})(?:\.\d{1,2})?\s*元?$/.test(value)) return undefined;
  const yuan = Number(value.replace(/[¥￥,\s元]/g, ''));
  return { amount: yuan.toFixed(2), status: studentId.trim() ? '' : '当前门户账号', processedAt: '' };
}
