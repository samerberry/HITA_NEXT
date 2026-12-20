import { BillRow } from './CampusCard';

export interface BenbuSpending {
  count: number;
  skipped: number;
  total: string;
  today: string;
  week: string;
  month: string;
  daily: number[];
  rows?: BillRow[];
}

// Request only the displayed fields needed for the ledger after the portal account matches.
export function spendingScript(revision: number, details: boolean = false): string {
  return `(function () {
    if (location.origin !== 'https://i.hit.edu.cn' ||
        !['/portal/card/detail','/portal/card/detail/'].includes(location.pathname)) return 'route';
    const key = Symbol.for('hita.benbu.spending');
    const previous = window[key];
    if (previous && previous.id === ${revision}) {
      if (previous.result) delete window[key];
      return previous.result;
    }
    if (previous) previous.controller.abort();
    const controller = new AbortController();
    const job = {id: ${revision}, controller, result: ''};
    window[key] = job;
    const timer = setTimeout(() => controller.abort(), 27000);
    (async () => {
      const now = Date.now() + 28800000;
      const days = Array.from({length:7}, (_,i) =>
        new Date(now - (6-i)*86400000).toISOString().slice(0,10).replace(/-/g,''));
      const daily = Array(7).fill(0);
      const ledger = ${details ? '[]' : 'null'};
      const monday = days[6 - (new Date(now).getUTCDay()+6)%7];
      let month = 0, week = 0;
      let skipped = 0, reason = "", count = 0, total = 0, today = 0, seen = 0, expected = -1;
      const pause = () => new Promise(resolve => setTimeout(resolve, 160));
      const queryCount = () => performance.getEntriesByType('resource').filter(item =>
        item.name.split('?')[0].endsWith('/portal_api/ykt/query_trans')).length;
      const findRange = text => Array.from(document.querySelectorAll('label')).find(el =>
        el.textContent.trim() === text && el.querySelector('input[type=radio]'));
      const alive = () => !controller.signal.aborted && window[key] === job;
      const change = async element => {
        if (!element || !alive()) return false;
        const completed = queryCount();
        element.click();
        while (alive() && queryCount() <= completed) await pause();
        await pause();
        return alive();
      };
      while (alive() && !findRange('近一个月')) await pause();
      if (!alive()) return 'timeout';
      const monthOption = findRange('近一个月');
      if (monthOption.querySelector('input').checked) {
        if (!await change(findRange('近一周'))) return 'timeout';
      }
      if (!await change(monthOption)) return 'timeout';
      for (let current = 1; current <= 25; current++) {
        if (!alive()) return 'timeout';
        const table = Array.from(document.querySelectorAll('table')).find(el =>
          el.querySelector('thead')?.textContent.includes('消费金额'));
        if (!table) return 'rows';
        const headers = Array.from(table.querySelectorAll('thead th')).map(el => el.textContent.trim());
        const indexes = ['交易名称','交易时间','消费金额'].map(name => headers.indexOf(name));
        if (indexes.includes(-1)) return 'rows';
        const shop = headers.findIndex(h => /^(商户名称|商户名|消费地点|交易地点|商户|交易商户)$/.test(h));
        const cells = Array.from(table.querySelectorAll('tbody tr')).filter(tr =>
          tr.cells.length >= headers.length && !tr.className.includes('measure'));
        const rows = cells.map(tr => ({
          merchant: shop < 0 ? '' : tr.cells[shop].textContent.trim().slice(0,80),
          tranname: tr.cells[indexes[0]].textContent,
          occtime: tr.cells[indexes[1]].textContent,
          tranamt: tr.cells[indexes[2]].textContent
        }));
        const pagination = document.querySelector('[class*="pagination-total-text"]');
        const match = pagination?.textContent.match(/[0-9]+/);
        if (!match && !rows.length && !table.querySelector('[class*="empty"]')) return 'rows';
        if (!match && rows.length >= 20) return 'records';
        const records = match ? Number(match[0]) : rows.length;
        if (current === 1) expected = records;
        if (records > 500) return 'limit';
        if (records !== expected) return 'changed';
        if (!Array.isArray(rows) || seen + rows.length > expected) return 'rows';
        for (const row of rows) {
          const name = String(row?.tranname || '').trim();
          if (/充值|补贴|退款|退费|撤销|冲正|冲销|转账|圈存|存款|返还/.test(name)) continue;
          const value = String(row?.tranamt ?? '').replace(/[￥¥元 ]/g,'').replace(/^−/,'-');
          if (!/^[+-]?(?:[0-9]{1,8}|[0-9]{1,3}(?:,[0-9]{3}){1,2})([.][0-9]{1,2})?$/.test(value)) {
            skipped++; reason = 'amount'; continue;
          }
          const amount = Number(value.replace(/,/g,''));
          if (!/消费|扣款|支付|餐费|扣费|购餐|购物/.test(name) && amount > 0) {
            skipped++; reason = 'type'; continue;
          }
          if (amount === 0) continue;
          const time = String(row.occtime || '').trim();
          const parts = /^(20[0-9]{2})[-/.年]([0-9]{1,2})[-/.月]([0-9]{1,2})/.exec(time);
          let day = parts ? parts[1]+parts[2].padStart(2,'0')+parts[3].padStart(2,'0') : time.slice(0,8);
          if (/^[0-9]{10}$|^[0-9]{13}$/.test(time)) {
            day = new Date(Number(time)*(time.length===10?1000:1)+28800000).toISOString().slice(0,10).replace(/-/g,'');
          }
          if (!/^20[0-9]{2}(0[1-9]|1[012])(0[1-9]|[12][0-9]|3[01])$/.test(day)) {
            skipped++; reason = 'date'; continue;
          }
          const cents = Math.round(Math.abs(amount) * 100);
          if (!cents) continue;
          if (day > days[6]) continue;
          if (ledger) {
            const clock = time.match(/(?:[ T]|^\\d{8})([0-9]{2}):?([0-9]{2})(?::?([0-9]{2}))?/);
            const stamp = /^[0-9]{10}$|^[0-9]{13}$/.test(time) ? time :
              day + (clock ? clock[1]+clock[2]+(clock[3]||'00') : '');
            ledger.push({effectdate:stamp,tranamt:-cents,tranname:name.slice(0,64),mercname:row.merchant});
          }
          if (day.slice(0,6) === days[6].slice(0,6)) month += cents;
          if (day >= monday) week += cents;
          const index = days.indexOf(day);
          if (index < 0) continue;
          daily[index] += cents;
          count++;
          total += cents;
          if (index === 6) today += cents;
        }
        seen += rows.length;
        if (seen === expected) {
          if (!count && !month && skipped) return reason;
          const summary = [count,total,today,skipped,week,month,...daily];
          if (ledger) summary.push(ledger);
          return JSON.stringify(summary);
        }
        if (!rows.length) return 'incomplete';
        const next = document.querySelector('li[class*="pagination-next"] button');
        if (!next || next.disabled || !await change(next)) return 'incomplete';
      }
      return 'incomplete';
    })().then(result => { job.result = result; }).catch(() => { job.result = controller.signal.aborted ? 'timeout' : 'network'; })
      .finally(() => clearTimeout(timer));
    return '';
  })()`;
}

export function parseSpending(raw: string): BenbuSpending | undefined {
  try {
    let data: Object = JSON.parse(raw) as Object;
    if (typeof data === 'string') data = JSON.parse(data as string) as Object;
    if (!Array.isArray(data) || (data.length !== 13 && data.length !== 14)) return undefined;
    const rows = data.length === 14 ? data[13] as BillRow[] : undefined;
    if (data.length === 14 && (!Array.isArray(rows) || rows.length > 500 ||
      !rows.every((row: BillRow) => typeof row?.tranamt === 'number' && Number.isSafeInteger(row.tranamt) &&
        row.tranamt < 0 && typeof row.effectdate === 'string' && typeof row.mercname === 'string' &&
        typeof row.tranname === 'string'))) return undefined;
    const fields = data.slice(0, 13) as number[];
    if (!fields.every((n: number) => Number.isSafeInteger(n) && n >= 0) ||
      fields[2] > fields[1] || fields[0] + fields[3] > 500 || (fields[0] === 0) !== (fields[1] === 0)) return undefined;
    const daily = fields.slice(6);
    if (daily[6] !== fields[2] || daily.reduce((a: number, b: number) => a + b, 0) !== fields[1] ||
      fields[4] > fields[1]) return undefined;
    const result: BenbuSpending = { daily: daily, week: (fields[4] / 100).toFixed(2), month: (fields[5] / 100).toFixed(2),
      count: fields[0], skipped: fields[3], total: (fields[1] / 100).toFixed(2), today: (fields[2] / 100).toFixed(2) };
    if (rows) result.rows = rows;
    return result;
  } catch (_) {
    return undefined;
  }
}

export function spendingError(raw: string): string {
  const code = raw.replace(/^"|"$/g, '');
  if (/^http-[0-9]{3}$/.test(code)) return '流水请求失败（HTTP ' + code.slice(5) + '）';
  switch (code) {
    case 'route': return '门户页面已切换，请刷新校园卡';
    case 'response': return '门户未返回流水数据，请刷新校园卡';
    case 'portal': return '门户返回流水查询错误';
    case 'records': return '未获取到流水总笔数';
    case 'rows': return '流水列表格式异常';
    case 'limit': return '近一个月流水超过 500 笔';
    case 'changed': return '查询期间流水有变动，请重试';
    case 'incomplete': return '流水分页不完整，请重试';
    case 'amount': return '无法识别流水金额';
    case 'type': return '无法识别流水交易类型';
    case 'date': return '无法识别流水日期';
    case 'timeout': return '流水请求超时';
    case 'network': return '流水请求未完成，请检查网络或刷新校园卡';
    default: return '未取得有效统计结果';
  }
}
