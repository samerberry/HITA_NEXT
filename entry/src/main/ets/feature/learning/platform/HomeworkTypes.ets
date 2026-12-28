/** 平台登录会话只交给安全存储，不进入待办或备份。 */
export class HomeworkAuth {
  platform: string;
  origin: string;
  cookie: string;
  accountId: string;
  expiresAt: number;

  constructor(platform: string, origin: string, cookie: string, accountId: string, expiresAt: number = 0) {
    this.platform = platform;
    this.origin = origin;
    this.cookie = cookie;
    this.accountId = accountId;
    this.expiresAt = expiresAt;
  }
}

export class HomeworkItem {
  id: string;
  title: string;
  course: string;
  dueAt: number;
  courseId: string;
  link: string;
  assessment?: string;
  // 单条状态与整个连接的刷新时间可能不同。旧缓存没有明细核对时间。
  checkedAt?: number;
  checkPending?: boolean;
  hidden?: boolean;
  // 仅由本机用户设置。0 表示截止时提醒，缺省表示关闭。
  reminderMinutes?: number;

  constructor(id: string, title: string, course: string, dueAt: number, courseId: string, link: string = '') {
    this.id = id;
    this.title = title;
    this.course = course;
    this.dueAt = dueAt;
    this.courseId = courseId;
    this.link = link;
  }
}

export class HomeworkSnapshot {
  accountId: string;
  items: HomeworkItem[];
  failedCourses: string[];

  constructor(accountId: string, items: HomeworkItem[], failedCourses: string[] = []) {
    this.accountId = accountId;
    this.items = items;
    this.failedCourses = failedCourses;
  }
}

export class HomeworkResponse {
  status: number = 0;
  body: string = '';
  cookies: string[] = [];
  location: string = '';
}

export interface HomeworkHttp {
  request(url: string, headers: Map<string, string>, body?: string): Promise<HomeworkResponse>;
}

export class HomeworkFailure extends Error {
  reason: string;

  constructor(reason: string) {
    super(reason);
    this.reason = reason;
  }
}
