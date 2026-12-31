import { EasCampus } from '../eas/EasSession';
import { WEIHAI_CARD_LOGIN } from '../portal/WeihaiCard';

export const TUITION_DIRECT: string = 'https://xuefei.hitsz.edu.cn:8333/hgdrcm/a/casStu';
export const TUITION_VPN: string = 'https://xuefei-hitsz-edu-cn-8333-p-s.hitsz.edu.cn/hgdrcm/a/casStu';
export const FINANCE_VPN: string = 'https://10-248-19-203.hitsz.edu.cn/WFManager/home2.jsp';
export const FINANCE_PAGE_SIZE: number = 60;

export class FinanceService {
  title: string;
  url: string;
  kind: string;

  constructor(title: string, url: string, kind: string = '') {
    this.title = title;
    this.url = url;
    this.kind = kind;
  }
}

export class FinanceSection {
  title: string;
  items: FinanceService[];

  constructor(title: string, items: FinanceService[]) {
    this.title = title;
    this.items = items;
  }
}

export function financeSections(campus: EasCampus): FinanceSection[] {
  if (campus === EasCampus.BENBU) {
    return [new FinanceSection('本部财务服务', [
      new FinanceService('缴费与电子票据', 'https://payment.hit.edu.cn/'),
      new FinanceService('计划财务处', 'https://cwc.hit.edu.cn/financeIndex/index.jsp')
    ])];
  }
  if (campus === EasCampus.WEIHAI) {
    return [new FinanceSection('威海财务服务', [
      new FinanceService('智慧校园缴费平台', WEIHAI_CARD_LOGIN),
      new FinanceService('威海校区财务处', 'https://cwc.hitwh.edu.cn/')
    ])];
  }
  return [
    new FinanceSection('学生缴费', [
      new FinanceService('学宿费缴费记录', TUITION_DIRECT, 'tuition')
    ]),
    new FinanceSection('报销与经费', [
      new FinanceService('在途报销', FINANCE_VPN, 'active'),
      new FinanceService('历史报销', FINANCE_VPN, 'history'),
      new FinanceService('银行退票', FINANCE_VPN, 'failed'),
      new FinanceService('个人借款', FINANCE_VPN, 'loans'),
      new FinanceService('项目经费', FINANCE_VPN, 'projects')
    ]),
    new FinanceSection('校方服务', [
      new FinanceService('学宿费平台', 'https://xuefei.hitsz.edu.cn/'),
      new FinanceService('财务网报平台', FINANCE_VPN),
      new FinanceService('深圳校区财务处', 'https://cws.hitsz.edu.cn/')
    ])
  ];
}

// Login pages and other campus sites never receive the reader, even after a redirect.
export function acceptsFinancePage(url: string, kind: string): boolean {
  if (kind === 'tuition') {
    return /^https:\/\/(?:xuefei\.hitsz\.edu\.cn:8333|xuefei-hitsz-edu-cn-8333-p-s\.hitsz\.edu\.cn(?::443)?)\/hgdrcm\/a\/casStu(?:\/payList)?\/?(?:[?#]|$)/.test(url);
  }
  return ['active', 'history', 'failed', 'loans', 'projects'].includes(kind) &&
    /^https:\/\/10-248-19-203\.hitsz\.edu\.cn(?::443)?\/WFManager\/home2?\.jsp(?:[?#]|$)/.test(url);
}

export function financeReply(raw: string): string {
  // ArkWeb versions differ in whether returned strings are already JSON-unquoted.
  if (raw.startsWith('"')) {
    try {
      const value = JSON.parse(raw) as string;
      return typeof value === 'string' ? value : '';
    } catch (_) {
      return '';
    }
  }
  return raw;
}
