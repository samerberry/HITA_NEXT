/* Runs only in the selected school's signed-in page. ArkWeb supplies cookies by origin and servlet path.
 * Request fields follow HIT-A/HITA-Aura eeb081a1, CampusTuitionClient and ShenzhenFinanceClient. */
(function readFinance(requestId, kind, page, rows, fiscalYear) {
  'use strict';
  const tuition = kind === 'tuition';
  const supported = tuition ?
    ['https://xuefei.hitsz.edu.cn:8333', 'https://xuefei-hitsz-edu-cn-8333-p-s.hitsz.edu.cn'].includes(location.origin) &&
      /^\/hgdrcm\/a\/casStu(?:\/payList)?\/?$/.test(location.pathname) :
    location.origin === 'https://10-248-19-203.hitsz.edu.cn' && /^\/WFManager\/home2?\.jsp$/.test(location.pathname);
  if (!supported || !Number.isInteger(page) || page < 1 || !Number.isInteger(rows) || rows < 1 || rows > 60) return 'invalid';
  const previous = window.__hitaFinance;
  if (previous && previous.requestId === requestId) {
    if (!previous.result) return 'waiting';
    delete window.__hitaFinance;
    return previous.result;
  }

  const blocked = /(?:casLoginForm|pwdEncryptSalt|<title[^>]*>\s*(?:统一身份认证|aTrust)|logoutByIpChange|\/controller\/v1\/public\/verify)/i;
  async function read(path, options = {}) {
    const url = new URL(path, location.origin);
    if (url.origin !== location.origin) throw Error();
    const response = await fetch(url.href, {
      ...options, credentials: 'same-origin', mode: 'same-origin', cache: 'no-store', signal: abort.signal
    });
    if (response.status === 401) throw Error('expired');
    if (response.status === 403) throw Error('denied');
    if (!response.ok || new URL(response.url).origin !== location.origin) throw Error();
    const raw = await response.text();
    if (blocked.test(raw)) throw Error('expired');
    if (!raw.trim()) throw Error();
    return raw;
  }

  async function payList() {
    const html = document.documentElement.outerHTML;
    if (blocked.test(html)) return 'login';
    if (/\/payList\/?$/.test(location.pathname)) return 'data:' + html;
    const match = html.match(/(?:payList\?stuId=|cas_stu_id=)([a-zA-Z0-9]+)(?![a-zA-Z0-9_-])/);
    if (!match) return 'login';
    const list = await read('/hgdrcm/a/casStu/payList?stuId=' + match[1]);
    return 'data:' + list;
  }

  // Wingsoft's form wire format (UTF-8, two Base64 passes with a five-character suffix).
  function encode(value) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    const salt = Array.from(crypto.getRandomValues(new Uint8Array(5)), byte => alphabet[byte % alphabet.length]).join('');
    const bytes = new TextEncoder().encode(String(value));
    const chars = btoa(btoa(String.fromCharCode(...bytes)) + salt).split('');
    for (let i = 0; i < chars.length / 2; i += 2) {
      const j = chars.length - 1 - i;
      [chars[i], chars[j]] = [chars[j], chars[i]];
    }
    return encodeURIComponent(chars.join('') + 'eEc');
  }

  function userId(html) {
    const m = html.match(/id=["']sys_abc["'][^>]*>\s*([A-Za-z0-9_]+)\s*</) ||
      html.match(/USERINFO\.USERID_@:_@([A-Za-z0-9_]+)_@/) ||
      html.match(/USERINFO\.ID["']\s*,\s*["']([A-Za-z0-9_]+)["']/);
    if (m) return m[1];
    const roles = document.cookie.match(/(?:^|;\s*)wf_roleId_([A-Za-z0-9_]+)\s*=/g) || [];
    return roles.length === 1 ? roles[0].match(/wf_roleId_([A-Za-z0-9_]+)/)[1] : '';
  }

  async function grid() {
    const spec = {
      active: ['110', 'yta.req_no DESC'], history: ['175', 'yta.serial_no DESC'],
      failed: ['3987', 'oe.status ASC, oe.req_no ASC, oe.old_accname DESC'],
      loans: ['6243', ''], projects: ['6009', '']
    }[kind];
    if (!Array.isArray(spec)) return 'invalid';
    const body = document.documentElement.outerHTML;
    if (blocked.test(body)) return 'login';
    let id = userId(body);
    if (!id && location.pathname.endsWith('/home2.jsp')) id = userId(await read('/WFManager/home.jsp'));
    if (!id) return 'login';

    const cwbs = kind === 'loans' || kind === 'projects';
    const project = cwbs ? 'WF_CWBS' : 'WF_YB6';
    const business = cwbs ? 'CWBS' : 'YB';
    const today = new Date(Date.now() + 28800000).toISOString().slice(0, 10);
    const [year, month, day] = today.split('-');
    const common = {
      '0-USERINFO.ID': id, '0-USERINFO.USERID': id, '0-USERINFO.SCHOOLCODE': 'FFFF',
      '0-CURRENTYEAR': year, '0-CURRENTMONTH': month, '0-CURRENTDAY': day, '0-CURRENTYM': year + month,
      '0-CURRENTYMD': year + month + day, '0-TODAY': today,
      '0-BYEAR': year, '0-BMONTH': month, '0-BDATE': year + month + day
    };
    const context = { '0-USERINFO.BUSINESS_ID': business, '0-USERINFO.PROJECT_ID': project,
      ...common, '0-USERINFO.MODBDATE': 'N', '0-USERINFO.MODPWD': 'Y', WINMODEL: 'imbed' };
    const encodedContext = Object.entries(context).map(([k, v]) => '_@' + k + '_@:_@' + v + '_@').join(',');
    const main = '/' + project + '/main2.jsp?sso=y&context=' + encodeURIComponent(encodedContext) + '&pId=' + project;
    const html = await read(main);
    const identity = userId(html);
    if (identity && identity !== id) return 'mismatch';
    const service = html.match(/setData\s*\(\s*["']0-WFServiceToken["']\s*,\s*["']([^"']+)["']/i);
    const random = html.match(/(?:window\.)?randomToken\s*=\s*["']([^"']+)["']/);
    if (!identity && !service && !random) return 'login';
    const data = { ...common, '0-PROJECTID': project, '0-BUSINESSID': business };
    if (service) data['0-WFServiceToken'] = data['0-WFSERVICETOKEN'] = service[1];
    const extra = {};
    if (kind === 'loans') extra['6241-s_type'] = '0';
    if (kind === 'history') {
      if (!Number.isInteger(fiscalYear) || fiscalYear > Number(year) || fiscalYear < 2015) return 'invalid';
      const dateYear = String(fiscalYear);
      data['0-CURRENTYEAR'] = data['0-BYEAR'] = data['0-LS_START_YEAR'] = data['0-LS_END_YEAR'] = dateYear;
      data['0-LS_PROCODE'] = data['0-LS_SERIAL_NO'] = data['0-LS_BU_OP'] = '';
      extra['4351-T.START_DATE'] = dateYear + '-01-01';
      extra['4351-T.END_DATE'] = dateYear + '-12-31';
      extra['4351-T.UNI_PROJ_CODE'] = extra['4351-T.SERIAL_NO'] = extra['4351-T.BU_OP'] = '';
    }
    for (const [k, v] of Object.entries(extra)) {
      data[k] = data[k.toUpperCase()] = data[project + '$' + k.toUpperCase()] = v;
    }
    const fields = {
      _search: 'false', nd: Date.now(), rows, page, sidx: spec[1], sord: '', userData: JSON.stringify(data),
      itemArr: '', sectionArr: '', randomToken: random ? random[1] : Date.now(), funcno: spec[0], projid: project,
      needcount: 'true', a: id
    };
    if (kind === 'loans') fields.condFuncno = '6241';
    if (kind === 'history') fields.condFuncno = '4351';
    const answer = await read('/' + project + '/commonQuery_doQuery.action?sf_request_type=ajax', {
      method: 'POST', referrer: new URL(main, location.origin).href,
      headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'X-Requested-With': 'XMLHttpRequest', Accept: 'application/json, text/javascript, */*; q=0.01' },
      body: Object.entries(fields).map(([k, v]) => encode(k) + '=' + encode(v)).join('&')
    });
    return 'data:' + answer;
  }

  const result = window.__hitaFinance = { requestId, result: '' };
  const abort = new AbortController();
  const timeout = setTimeout(() => abort.abort(), 20000);
  (tuition ? payList() : grid()).then(reply => {
    result.result = reply;
  }).catch(error => {
    result.result = ['expired', 'denied'].includes(error.message) ? error.message : 'unavailable';
  }).finally(() => clearTimeout(timeout));
  return 'waiting';
})
