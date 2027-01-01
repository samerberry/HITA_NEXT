import { HitaDesign } from '../../common/theme/HitaDesign';
/**
 * 关于页与隐私政策的全部文案。改名单、致谢或政策条款时只改这里，页面只负责排版。
 * 隐私政策正文与华为协议托管服务上的版本保持一致（见 PRIVACY_POLICY_URL）。
 */

export class AboutContributor {
  /** 真实姓名，显示在第一行。 */
  name: string;
  /** GitHub 昵称，显示在第二行。 */
  github: string;
  /** 打包在 resources/base/media 中的 GitHub 头像。 */
  avatar: Resource;
  url: string;

  constructor(name: string, github: string, avatar: Resource, url: string) {
    this.name = name;
    this.github = github;
    this.avatar = avatar;
    this.url = url;
  }
}

export class AboutCredit {
  title: string;
  detail: string;
  url: string;

  constructor(title: string, detail: string, url: string) {
    this.title = title;
    this.detail = detail;
    this.url = url;
  }
}

export class PolicySection {
  title: string;
  items: string[];

  constructor(title: string, items: string[]) {
    this.title = title;
    this.items = items;
  }
}

export class AboutContent {
  static readonly APP_NAME: string = 'HITA NEXT';
  static readonly TAGLINE: string = '哈工大一校三区的鸿蒙课表与教务助手';
  static readonly DISCLAIMER: string = '本应用不是哈尔滨工业大学官方应用。';
  static readonly ALL_CONTRIBUTORS: string = '所有贡献者';
  static readonly CONTRIBUTOR_THANKS: string = '感谢为HITA NEXT开发做出贡献';

  static readonly PRIVACY_POLICY_URL: string =
    'https://agreement-drcn.hispace.dbankcloud.cn/index.html?lang=zh&agreementId=2056866492535841728';

  static contributors(): AboutContributor[] {
    return [
      new AboutContributor('蒋国贤', 'samerberry', $r('app.media.avatar_samerberry'),
        'https://github.com/samerberry'),
      new AboutContributor('刘震宇', 'sofa1145', $r('app.media.avatar_shafa1145'),
        'https://github.com/sofa1145'),
      new AboutContributor('肖丁荣', 'xdInternet', $r('app.media.avatar_xdinternet'),
        'https://github.com/xdInternet')
    ];
  }

  static projectCredits(): AboutCredit[] {
    return [
      new AboutCredit('HITA_X', '最初的 Android 项目，MIT License', 'https://github.com/StupidTrees/HITA_X'),
      new AboutCredit('HITA Android', '功能逻辑与数据结构参考', 'https://github.com/HIT-A/HITA_Android'),
      new AboutCredit('HITA Aura', 'iOS 端界面布局与交互参考', 'https://github.com/HIT-A/HITA-Aura')
    ];
  }

  static githubContributors(): AboutCredit[] {
    return ['2389654770', 'GK012', 'aquariuz07', 'nuki019'].map((login: string): AboutCredit =>
      new AboutCredit(login, 'GitHub', 'https://github.com/' + login));
  }

  static readonly POLICY_TITLE: string = '关于HITA NEXT与隐私的声明';
  static readonly POLICY_UPDATED: string = '2026.10.8';
  static readonly POLICY_EFFECTIVE: string = '2026.10.8';
  static readonly CONTACT_EMAIL: string = 'jiangguoxian0313@outlook.com';

  static policyIntro(): string[] {
    return [
      'HITA NEXT 是由 蒋国贤 （以下简称“我们”）为您提供的，用于哈工大一校三区学生课表查看，教务登录，本地学业信息管理的应用。' +
        '本隐私声明由我们为处理您的个人信息而制定。',
      '我们非常重视您的个人信息和隐私保护，将会按照法律要求和业界成熟的安全标准，为您的个人信息提供相应的安全保护措施。'
    ];
  }

  static policy(): PolicySection[] {
    return [
      new PolicySection('1. 我们如何收集和使用您的个人信息', [
        '我们仅在有合法性基础的情形下才会使用您的个人信息。根据适用的法律，我们可能会基于您的同意、为履行/订立您与我们的合同所必需、' +
          '履行法定义务所必需等合法性基础，使用您的个人信息。',
        '1.1 我们提供下列服务时会处理必要的个人信息。',
        '我们为您提供下述课表查看，教务登录，本地学习信息管理课表查看，教务登录，本地学习信息管理功能在您使用相关业务的过程中，' +
          '我们会处理所必需的信息，以便履行我们的合同义务若您不提供相关信息，会影响到您使用本应用的相关功能/服务。',
        '为了实现应用功能，在获取您的同意后我们需要收集您的教务系统登录凭证（仅用于课表与成绩查询，存储在您的设备本地）,' +
          '课表，课程，考试等数据（来自教务系统，存储于本地，打开应用时会自动刷新） 。',
        '连接作业平台时，应用向您选择的 GeniusTA、Grader 或长江雨课堂验证身份，读取课程、作业、截止时间及提交状态。' +
          '应用不保存平台密码。会话保存在系统安全存储中，作业摘要保存在本机。在“学习待办”的“作业平台”中断开连接即可移除。',
        '桌面卡片和系统提醒可能显示作业名称和截止时间。为提示变化，应用在本机按账号缓存最近查询的成绩和考试摘要。培养方案的手动关联仅保存在本机。',
        '使用小艺校园助手时，HITA NEXT 会按您的请求向小艺返回相应的课表、考试、作业、日程、自习空档、成绩、学分或空教室查询结果，' +
          '以及操作预览和确认状态。教务登录凭据不会返回给小艺。添加课程、日程、自习、作业或完成本地作业，需要您在 HITA NEXT 内确认。',
        '通过小艺查询办事窗口时，应用按校区检索本机目录，向小艺返回校区、部门、办事地点和办公电话等公开信息。' +
          '请求打开校园服务页面时，应用仅向小艺返回打开状态或错误提示，不返回页面内容。',
        '自动识别在本机处理您输入的文字或选取的图片，不保存原图。确认保存待办后，识别文字可作为备注保留。您选择加入时间表的预约、自习和识别日程会存为个人日程。',
        '好友课表口令在本机生成，默认包含昵称、日期、节次及忙闲时间，选择完整课表还会包含课程和考试名称、地点。' +
          '分享时会预填教务昵称，未设置昵称时使用教务姓名，可在生成口令前修改。' +
          '您可使用系统分享或在预览时碰一碰分享。持有口令的人可查看和转发。导入的好友课表保存在本机，切换教务账号后仍可查看，可在好友详情中移除。',
        '普通课程和考试提醒在本机安排。课程实况窗默认关闭。仅在服务可用且您单独同意后，才会将设备推送标识、安装标识、' +
          '当前及未来 7 天课程的名称、地点、起止时间和提醒提前量同步至华为云，用于在应用退出后通过华为推送创建、更新和结束实况窗。' +
          '此功能不上传考试、个人日程或教务登录信息。关闭课程实况窗或课程提醒后将停止新增预约，已有预约需联网撤销。' +
          '如使用开发调测入口，只会同步设备推送标识、安装标识和虚构课次。',
        '为了实现应用功能，在获取您的同意后我们需要收集您的日历 。'
      ]),
      new PolicySection('2. 设备权限调用', [
        '本服务在运行过程中需要使用以下权限，我们会在使用之前征求您的意见，任何未明确同意使用的权限，均不会被随意调用。',
        '日历（读取日历信息、添加、移除或更改日历活动）',
        '当您在课表工具中使用“导出至手机日历”功能时，我们会在日历中添加对应的课程活动。',
        '您可以随时访问系统“设置”来管理本服务的权限。'
      ]),
      // 托管页这一节的编号和“前往……”的具体位置为空，这里只保留有内容的句子。
      new PolicySection('3. 管理您的个人信息', [
        '3.1 信息访问',
        '3.2 信息更正：当您需要更新您的个人信息，或发现我们处理您的个人信息有误时，您有权作出更正或更新。',
        '3.3 信息删除',
        '3.4 撤销同意',
        '3.5 注销服务：在注销账户之后，我们将停止为您提供产品或服务，并依据您的要求，删除您的个人信息，法律法规另有规定的除外。',
        '如您对您的数据主体权利有进一步要求或存在任何疑问、意见或建议，可通过本声明中“如何联系我们”章节中所述方式与我们取得联系，' +
          '并行使您的相关权利。'
      ]),
      new PolicySection('4. 信息存储地点及期限', [
        '4.1 我们承诺，除法律法规另有规定外，我们对您的信息的保存期限应当为实现处理目的所必要的最短时间。',
        '4.2 上述信息将会传输并保存至中国境内的服务器。'
      ]),
      new PolicySection('5. 如何联系我们', [
        '您可通过以下方式联系我们，并行使您的相关权利，我们会尽快回复。',
        '邮箱：' + AboutContent.CONTACT_EMAIL,
        '如果您对我们的回复不满意, 特别是当个人信息处理行为损害了您的合法权益时您还可以通过向有管辖权的人民法院提起诉讼、' +
          '向行业自律协会或政府相关管理机构投诉等外部途径进行解决。 您也可以向我们了解可能适用的相关投诉途径的信息。'
      ])
    ];
  }
}
