/** Display values only. No response body, session information or executable content is retained. */
export class FinanceField {
  label: string;
  value: string;

  constructor(label: string, value: string) {
    this.label = label;
    this.value = value;
  }
}

export class FinanceRecord {
  id: string = '';
  title: string = '';
  amount: string = '';
  date: string = '';
  status: string = '';
  details: FinanceField[] = [];
}

function detail(record: FinanceRecord, label: string, value: string): void {
  if (value) record.details.push(new FinanceField(label, value));
}

function text(raw: string): string {
  return raw.replace(/<[^>]*>/g, '').replace(/&nbsp;/gi, ' ').replace(/&yen;/gi, '¥')
    .replace(/&quot;/gi, '"').replace(/&apos;/gi, "'").replace(/&lt;/gi, '<').replace(/&gt;/gi, '>')
    .replace(/&#(x[0-9a-f]+|\d+);/gi, (_match: string, code: string): string => {
      const value = code.charAt(0).toLowerCase() === 'x' ? parseInt(code.slice(1), 16) : Number(code);
      return value > 0 && value <= 0x10ffff && (value < 0xd800 || value > 0xdfff) ? String.fromCodePoint(value) : '';
    }).replace(/&amp;/gi, '&').replace(/\s+/g, ' ').trim();
}

function invalid(): Error {
  return new Error('无法识别财务记录，请稍后重试');
}

/** Accept grouped yuan values but never silently convert an absent or malformed amount to zero. */
function yuan(raw: string): string {
  const clean = raw.trim().replace(/^(?:人民币|CNY|RMB)\s*/i, '').replace(/^[￥¥]\s*/, '').replace(/\s*元$/, '');
  if (!/^[+-]?(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d+)?$/.test(clean)) throw invalid();
  const amount = clean.replace(/,/g, '');
  const parts = amount.split('.');
  const fraction = parts[1] ?? '';
  // Keep the decimal digits intact even when the integer component exceeds JS safe integer precision.
  if (fraction.length > 2 && /[1-9]/.test(fraction.slice(2))) throw invalid();
  return '¥' + parts[0].replace(/^\+/, '') + '.' + (fraction + '00').slice(0, 2);
}

export function parseTuition(html: string): FinanceRecord[] {
  if (/logoutByIpChange|\/authserver\/login|ids\.hit\.edu\.cn\/authserver|pwdEncryptSalt|casLoginForm|\/controller\/v1\/public\/verify/i.test(html) ||
    /<title\b[^>]*>[^<]*(?:统一身份认证|登录|atrust)|<input\b[^>]*type\s*=\s*["']?password\b/i.test(html)) {
    throw new Error('请重新登录学宿费系统');
  }
  const clean = html.replace(/<!--[\s\S]*?-->|<(script|style)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, '');
  if (/502 Bad Gateway|404 Not Found|<title\b[^>]*>[^<]*(?:访问受限|错误|异常)/i.test(clean)) throw invalid();
  const blocks = clean.split(/<div\b[^>]*\bclass\s*=\s*["'][^"']*\bweui-form-preview\b[^"']*["'][^>]*>/i);
  if (blocks.length === 1) {
    const page = /<[^>]+(?:id|name)\s*=\s*["']stu_form_pay["']|<[^>]+>[^<]*缴费查询/i.test(clean);
    const empty = /(?:暂无|没有|无|未找到|未查询到)(?:相关|可用|任何|符合条件的)?(?:缴费|支付|收费|欠费)?(?:记录|数据|信息|项目|账单)/;
    if (page && empty.test(text(clean))) return [];
    throw invalid();
  }
  const records: FinanceRecord[] = [];
  for (let i = 1; i < blocks.length; i++) {
    const block = blocks[i];
    const fields = new Map<string, string>();
    const pairs = /<label\b[^>]*\bweui-form-preview__label\b[^>]*>([\s\S]*?)<\/label>\s*<(em|span)\b[^>]*\bweui-form-preview__value\b[^>]*>([\s\S]*?)<\/\2\s*>/gi;
    let match = pairs.exec(block);
    while (match !== null) {
      const label = text(match[1]).replace(/[：:]\s*$/, '').trim();
      if (label && !fields.has(label)) fields.set(label, text(match[3]));
      match = pairs.exec(block);
    }
    const record = new FinanceRecord();
    record.id = /payForm['"]\s*,\s*['"]([a-z0-9_-]+)['"]/i.exec(block)?.[1] || 'record-' + (i - 1).toString();
    record.title = fields.get('项目') || '缴费项目';
    record.amount = fields.get('缴费金额') || fields.get('应缴金额') || fields.get('金额') || '';
    yuan(record.amount);
    record.date = fields.get('缴费日期') || '';
    const footer = /<div\b[^>]*\bweui-form-preview__ft\b[^>]*>([\s\S]*?)<\/div>/i.exec(block);
    record.status = footer ? text(footer[1]) || '未知' : '未知';
    detail(record, '缴费年度', fields.get('缴费年度') || '');
    records.push(record);
  }
  return records;
}

type Cell = string | number | boolean | null | undefined;

interface FinanceGridRow {
  id?: Cell;
  cell: Cell[];
}

interface GridPage {
  rows: FinanceGridRow[];
  error?: Cell;
  errormsg?: Cell;
  success?: Cell;
  records?: Cell;
  total?: Cell;
}

/** Wingsoft returns data literals. Only convert quoted values, object keys and known empty tokens.
 * JSON.parse handles the resulting grammar, so function calls and expressions are never accepted. */
function normalizeGrid(raw: string): string {
  const input = raw.replace(/\uFEFF/g, '').trim();
  if (!input.startsWith('{') || !input.endsWith('}')) throw invalid();
  let output = '';
  let i = 0;
  while (i < input.length) {
    const ch = input[i++];
    if (ch === '"' || ch === "'") {
      let value = '';
      while (i < input.length && input[i] !== ch) {
        const next = input[i++];
        if (next !== '\\') {
          value += next;
          continue;
        }
        const escaped = input[i++];
        const index = "'\"\\/bfnrt".indexOf(escaped);
        if (index >= 0) value += "'\"\\/\b\f\n\r\t".charAt(index);
        else if (escaped === 'u' && /^[0-9a-f]{4}$/i.test(input.slice(i, i + 4))) {
          value += String.fromCharCode(parseInt(input.slice(i, i + 4), 16));
          i += 4;
        } else {
          // Some summaries contain unescaped Windows paths or a literal backslash.
          value += '\\' + escaped;
        }
      }
      if (input[i++] !== ch) throw invalid();
      output += JSON.stringify(value);
    } else if (/[a-z_$]/i.test(ch)) {
      const start = i - 1;
      while (i < input.length && /[a-z0-9_$-]/i.test(input[i])) i++;
      const word = input.slice(start, i);
      let after = i;
      while (after < input.length && /\s/.test(input[after])) after++;
      if (input[after] === ':') output += JSON.stringify(word);
      else if (word === 'undefined' || word === 'NaN' || word === 'Infinity') output += 'null';
      else output += word;
    } else if (ch === ',') {
      let after = i;
      while (after < input.length && /\s/.test(input[after])) after++;
      if (input[after] === ']' || input[after] === '}') {
        let before = i - 2;
        while (before >= 0 && /\s/.test(input[before])) before--;
        if (before < 0 || '[{,:'.includes(input[before])) throw invalid();
      } else output += ch;
    } else {
      output += ch;
    }
  }
  return output;
}

function cell(value: Cell): string {
  if (value === null || value === undefined) return '';
  if (typeof value === 'string') return text(value);
  if (typeof value === 'boolean' || (typeof value === 'number' && Number.isFinite(value))) return String(value);
  throw invalid();
}

function mapRow(row: FinanceGridRow, index: number, kind: string): FinanceRecord {
  if (!row || !Array.isArray(row.cell)) throw invalid();
  const c = row.cell.map((value: Cell): string => cell(value));
  const record = new FinanceRecord();
  record.id = cell(row.id) || kind + '-' + index.toString();
  if (kind === 'active' || kind === 'history') {
    const active = kind === 'active';
    const category = active ? c[1] : c[9];
    const project = active ? c[2] : c[1];
    const summary = active ? c[4] : c[5];
    if (!c[0] && !project && !category && !summary) throw invalid();
    record.title = summary || category || (active ? '网上报销单' : '报销单据');
    record.amount = yuan((active ? c[5] : c[8]) || '');
    record.date = (active ? c[3] : c[2]) || '';
    record.status = active ? c[22] || c[6] || '处理中' : c[4] || '未知';
    detail(record, '报销单号', c[0]);
    if (active && c[22] && c[22] !== c[6]) detail(record, '当前状态', c[6]);
    detail(record, '业务大类', category);
    detail(record, '业务类型', active ? c[14] : c[13]);
    detail(record, '经费项目号', project);
    detail(record, '流水号', active ? c[15] : c[12]);
    if (active) {
      detail(record, '预约日期', c[8]);
      detail(record, '预约时段', c[9]);
      detail(record, '投递窗口', c[10]);
      detail(record, '打印标识', c[11]);
    } else {
      detail(record, '入账日期', c[6]);
      detail(record, '财务凭证号', c[7]);
      detail(record, '会计年度', c[16]);
    }
  } else if (kind === 'failed') {
    if (!c[0] && !c[1] && !c[6]) throw invalid();
    record.title = c[6] || '银行退票待修改';
    record.amount = yuan(c[4] || '');
    record.date = c[1] || '';
    record.status = c[5] || '支付失败';
    detail(record, '预约单号', c[0]);
  } else if (kind === 'loans') {
    if (!c[0] && !c[1] && !c[2] && !c[3]) throw invalid();
    record.title = c[1] || '个人借款';
    record.amount = yuan(c[6] || '');
    record.date = c[0] || '';
    record.status = Number(record.amount.slice(1)) > 0 ? '待核销余额' : '已核销';
    detail(record, '经费项目号', c[2]);
    detail(record, '核销单号', c[3]);
    if (c[4]) detail(record, '初始借款额', yuan(c[4]));
    if (c[5]) detail(record, '已核销金额', yuan(c[5]));
  } else {
    if (!c[0] && !c[1]) throw invalid();
    record.title = c[1] || c[0];
    record.amount = yuan(c[5] || '');
    record.date = c[7] || '';
    record.status = '可用余额';
    detail(record, '项目代码', c[0]);
    detail(record, '所属部门', c[3]);
    if (c[4]) detail(record, '项目总额', yuan(c[4]));
    if (c[6]) detail(record, '在途冻结', yuan(c[6]));
  }
  return record;
}

export function parseFinanceGrid(raw: string, kind: string): FinanceRecord[] {
  if (!['active', 'history', 'failed', 'loans', 'projects'].includes(kind)) throw invalid();
  let page: GridPage;
  try {
    page = JSON.parse(normalizeGrid(raw)) as GridPage;
  } catch (_) {
    throw invalid();
  }
  if (!page || !Array.isArray(page.rows) || page.success === false || page.success === 'false' ||
    (page.errormsg && cell(page.errormsg)) || (page.error && cell(page.error))) throw invalid();
  if (!page.rows.length) {
    if ((page.records !== undefined && !/^0+$/.test(cell(page.records))) ||
      (page.total !== undefined && page.records === undefined && !/^0+$/.test(cell(page.total)))) throw invalid();
  }
  return page.rows.map((row: FinanceGridRow, index: number) => mapRow(row, index, kind));
}
