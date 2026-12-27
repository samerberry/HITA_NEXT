/**
 * EasWebLoginConfig.ets — 三校区 CampusConfig 表（ArkTS 侧直接作为配置文件）。
 *
 * 校区 URL、User-Agent 和 Cookie 探针配置参考 HITA Android。
 * 页面与会话判定见 EasWebLoginProbe.ets。
 */
import { EasCampus, EasSession } from '../EasSession';

/** 校园统一认证/门户 URL 常量（对应 CampusUrls 全部静态量）。 */
export class EasCampusUrls {
  // —— 深圳 ——
  static readonly SHENZHEN_PROXY_BASE: string = 'https://jw-hitsz-edu-cn.hitsz.edu.cn';
  static readonly SHENZHEN_DIRECT_BASE: string = 'https://jw.hitsz.edu.cn';
  static readonly SHENZHEN_LOGIN: string = 'https://jw-hitsz-edu-cn.hitsz.edu.cn/';
  static readonly SHENZHEN_JWTS: string = 'https://jw-hitsz-edu-cn.hitsz.edu.cn/authentication/main';

  // —— 本部（VPN）——
  // 网关的 HTTPS 门户别名带 -s，教务与实验应用保留原别名。
  static readonly BENBU_PORTAL_HOST: string = 'i-hit-edu-cn-s.vpn.hit.edu.cn';
  static readonly BENBU_BASE: string = 'https://' + EasCampusUrls.BENBU_PORTAL_HOST + ':1080';
  static readonly JWTS_BASE: string = 'https://jwts-hit-edu-cn.vpn.hit.edu.cn:1080';
  static readonly GRADUATE_BASE: string = 'https://yjsgl-hit-edu-cn.vpn.hit.edu.cn:1080';
  static readonly GRADUATE_COURSE_BASE: string = 'https://gcourse-hit-edu-cn.vpn.hit.edu.cn:1080';
  static readonly EELABINFO_URL: string = 'https://eelabinfo-hit-edu-cn.vpn.hit.edu.cn:1080';
  /** 实验教学管理系统（sjjx）：经 jwts 的 /loginsysj/loginSygl 桥接后使用 */
  static readonly SJJX_BASE: string = 'https://sjjx-hit-edu-cn.vpn.hit.edu.cn:1080';
  static readonly BENBU_LOGIN: string = EasCampusUrls.BENBU_BASE + '/portal/home/';
  static readonly BENBU_JWTS: string = EasCampusUrls.JWTS_BASE + '/loginCAS';
  static readonly BENBU_GRADUATE_JWTS: string = EasCampusUrls.GRADUATE_BASE + '/common/casLogin';

  // —— 威海（webvpn）——
  static readonly WEIHAI_BASE: string = 'https://webvpn.hitwh.edu.cn';
  static readonly WEIHAI_EAS_PREFIX: string =
    'https://webvpn.hitwh.edu.cn/http/77726476706e69737468656265737421fae0558f693861446900c7a99c406d3667';
  static readonly WEIHAI_LOGIN: string = 'https://webvpn.hitwh.edu.cn/';
  static readonly WEIHAI_DIRECT_BASE: string = 'http://jwts.hitwh.edu.cn';
  static readonly WEIHAI_GRADUATE_DIRECT_BASE: string = 'https://yjsgl.hitwh.edu.cn';
  static readonly WEIHAI_GRADUATE_VPN_BASE: string = EasCampusUrls.WEIHAI_BASE +
    '/https/77726476706e69737468656265737421e9fd529b2b7e60596a1f81e29d51367b6311';
  static readonly WEIHAI_JWTS: string =
    'https://webvpn.hitwh.edu.cn/http/77726476706e69737468656265737421fae0558f693861446900c7a99c406d3667/loginCAS';
}

/** 单校区 Web 登录配置（对应 CampusWebConfig + 登录所需扩展）。 */
export class EasCampusConfig {
  readonly campus: EasCampus;
  readonly loginUrl: string;
  readonly jwtsUrl: string;
  readonly cookieProbeUrls: string[];
  /** "1"=本科 / "2"=研究生。 */
  readonly studentType: string;
  /** 供 HTTP 数据访问合并 Cookie 的域集合（ArkTS 侧扩展，抓包阶段校准）。 */
  readonly cookieDomains: string[];
  /** 展示名。 */
  readonly displayName: string;
  readonly dataBaseUrl: string;

  constructor(campus: EasCampus, loginUrl: string, jwtsUrl: string, cookieProbeUrls: string[],
    studentType: string, cookieDomains: string[], displayName: string, dataBaseUrl: string = '') {
    this.campus = campus;
    this.loginUrl = loginUrl;
    this.jwtsUrl = jwtsUrl;
    this.cookieProbeUrls = cookieProbeUrls;
    this.studentType = studentType;
    this.cookieDomains = cookieDomains;
    this.displayName = displayName;
    this.dataBaseUrl = dataBaseUrl;
  }
}

export function weihaiDataBaseUrl(session: EasSession): string {
  if (session.getStudentType() === '2') {
    return session.webBaseUrl === EasCampusUrls.WEIHAI_GRADUATE_DIRECT_BASE ?
      EasCampusUrls.WEIHAI_GRADUATE_DIRECT_BASE : EasCampusUrls.WEIHAI_GRADUATE_VPN_BASE;
  }
  return session.webBaseUrl === EasCampusUrls.WEIHAI_DIRECT_BASE ?
    EasCampusUrls.WEIHAI_DIRECT_BASE : EasCampusUrls.WEIHAI_EAS_PREFIX;
}

export function isWeihaiDirect(base: string): boolean {
  return base === EasCampusUrls.WEIHAI_DIRECT_BASE || base === EasCampusUrls.WEIHAI_GRADUATE_DIRECT_BASE;
}

export function isDirectEasBase(base: string): boolean {
  return isWeihaiDirect(base) || base === EasCampusUrls.SHENZHEN_DIRECT_BASE;
}

export function shenzhenTeachingBase(url: string): string {
  for (const base of [EasCampusUrls.SHENZHEN_DIRECT_BASE, EasCampusUrls.SHENZHEN_PROXY_BASE]) {
    if (url === base || url.startsWith(base + '/')) return base;
  }
  return '';
}

/** 只升级学校返回的已知本部旧应用入口，保留路径和认证参数。仅供主框架 GET 使用。 */
export function secureBenbuGatewayUrl(url: string): string {
  const old = /^http:\/\/([a-z-]+)\.vpn\.hit\.edu\.cn:1080(?=[/?#]|$)/i.exec(url);
  if (!old) return url;
  const origin = 'https://' + old[0].slice('http://'.length).toLowerCase();
  if (origin === 'https://i-hit-edu-cn.vpn.hit.edu.cn:1080' || origin === EasCampusUrls.BENBU_BASE) {
    return EasCampusUrls.BENBU_BASE + url.slice(old[0].length);
  }
  if (origin === EasCampusUrls.JWTS_BASE || origin === EasCampusUrls.GRADUATE_BASE ||
    origin === EasCampusUrls.GRADUATE_COURSE_BASE || origin === EasCampusUrls.SJJX_BASE ||
    origin === EasCampusUrls.EELABINFO_URL) return origin + url.slice(old[0].length);
  return url;
}

export function secureShenzhenDirectUrl(url: string): string {
  return /^http:\/\/jw\.hitsz\.edu\.cn\/(?:authentication\/require|casLogin)(?:[/?#;]|$)/i.test(url) ?
    'https://' + url.substring('http://'.length) : url;
}

/** 按 校区×培养层次 取配置。 */
export function easWebLoginConfigFor(campus: EasCampus, studentType: string,
  direct: boolean = false): EasCampusConfig {
  if (campus === EasCampus.SHENZHEN) {
    const base: string = direct ? EasCampusUrls.SHENZHEN_DIRECT_BASE : EasCampusUrls.SHENZHEN_PROXY_BASE;
    const target: string = base + '/authentication/main';
    const normalizedStudentType: string = studentType !== undefined && studentType !== null &&
      studentType.trim() === '2' ? '2' : '1';
    return new EasCampusConfig(
      EasCampus.SHENZHEN,
      target,
      target,
      [target, base + '/student_index', base + '/user/me', base + '/'],
      normalizedStudentType,
      [base.substring('https://'.length)],
      '深圳',
      base
    );
  }
  if (campus === EasCampus.WEIHAI) {
    const graduate: boolean = studentType.trim() === '2';
    const base: string = graduate ?
      (direct ? EasCampusUrls.WEIHAI_GRADUATE_DIRECT_BASE : EasCampusUrls.WEIHAI_GRADUATE_VPN_BASE) :
      (direct ? EasCampusUrls.WEIHAI_DIRECT_BASE : EasCampusUrls.WEIHAI_EAS_PREFIX);
    const target: string = graduate ? (direct ? base + '/' : base + '/cas') : base + '/loginCAS';
    const probes: string[] = graduate ? [base + '/user/me', base + '/authentication/main', base + '/student_index'] :
      [base + '/kbcx/queryGrkb', target, base + '/kjscx/queryJxlListBySjid', base + '/cjcx/queryQmcj'];
    probes.push(base + '/');
    if (!direct) probes.push(EasCampusUrls.WEIHAI_LOGIN);
    return new EasCampusConfig(
      EasCampus.WEIHAI,
      direct ? target : EasCampusUrls.WEIHAI_LOGIN,
      target,
      probes,
      graduate ? '2' : '1',
      [direct ? (graduate ? 'yjsgl.hitwh.edu.cn' : 'jwts.hitwh.edu.cn') : 'webvpn.hitwh.edu.cn'],
      graduate ? '威海（研究生）' : '威海',
      base
    );
  }
  // BENBU：按培养层次选 jwts/探针（对应 CampusUrls 本科/研究生两套）。
  const isGrad: boolean = studentType !== null && studentType !== undefined && studentType.trim() === '2';
  if (isGrad) {
    return new EasCampusConfig(
      EasCampus.BENBU,
      EasCampusUrls.BENBU_LOGIN,
      EasCampusUrls.BENBU_GRADUATE_JWTS,
      [
        EasCampusUrls.GRADUATE_BASE + '/yjsgl/common/getXsJbxx?sf_request_type=ajax',
        EasCampusUrls.GRADUATE_BASE + '/xs/index',
        EasCampusUrls.BENBU_GRADUATE_JWTS,
        EasCampusUrls.GRADUATE_BASE + '/',
        EasCampusUrls.BENBU_BASE + '/',
        EasCampusUrls.BENBU_LOGIN
      ],
      '2',
      [
        EasCampusUrls.BENBU_PORTAL_HOST,
        'yjsgl-hit-edu-cn.vpn.hit.edu.cn',
        'gcourse-hit-edu-cn.vpn.hit.edu.cn',
        'jwts-hit-edu-cn.vpn.hit.edu.cn'
      ],
      '本部(研究生)'
    );
  }
  return new EasCampusConfig(
    EasCampus.BENBU,
    EasCampusUrls.BENBU_LOGIN,
    EasCampusUrls.BENBU_JWTS,
    [
      EasCampusUrls.BENBU_JWTS,
      EasCampusUrls.JWTS_BASE + '/kbcx/queryGrkb',
      EasCampusUrls.JWTS_BASE + '/',
      EasCampusUrls.BENBU_BASE + '/',
      EasCampusUrls.BENBU_LOGIN
    ],
    '1',
    [EasCampusUrls.BENBU_PORTAL_HOST, 'jwts-hit-edu-cn.vpn.hit.edu.cn'],
    '本部'
  );
}

/**
 * UA 常量（对应 Activity L229 等）。
 * SHENZHEN_DESKTOP_USER_AGENT：门户强制 Web 模式 / 桌面 UA 修补用。
 * 其余校区沿用 WebView 运行时 UA（原版逻辑：先取系统默认再按需替换/恢复）。
 */
export class EasUserAgent {
  static readonly SHENZHEN_DESKTOP: string =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';
  /** 原版 Android 端记录的出厂 Mobile UA 样例（仅参考；鸿蒙侧以 ArkWeb 实际默认 UA 为恢复值）。 */
  static readonly ANDROID_MOBILE_REF: string =
    'Mozilla/5.0 (Linux; Android 16; sdk_gphone64_arm64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.6998.135 Mobile Safari/537.36';
}

/** 学生类型常量（对应 ShenzhenWebAutoLogin.UNDERGRAD/POSTGRAD）。 */
export class EasStudentTypeValue {
  static readonly UNDERGRAD: string = '1';
  static readonly POSTGRAD: string = '2';
}
