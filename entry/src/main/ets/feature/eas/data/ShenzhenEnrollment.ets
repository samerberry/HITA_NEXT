import { EasDataProvider } from '../EasDataProvider';
import { EasCampus, EasSession } from '../EasSession';
import { EasTermItem } from '../model/EasModels';
import { selectionCourseTitle, ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';
import { selectionTerm, ShenzhenCourseSubmission } from './ShenzhenCourseSubmission';
import { sameTeachingClass, ShenzhenSelectionList } from './ShenzhenSelectionList';
import { ShenzhenSelectionPool } from './ShenzhenCourseCatalog';

export class SelectionUpdate {
  courses: ShenzhenSelectedCourse[] = [];
  pools: ShenzhenSelectionPool[] = [];
  message: string = '';
  updated: boolean = false;
}

/** 只有当前教务学期的个人选课池能产生提交项，草稿、全校课程和已选课程均不参与。 */
export class ShenzhenEnrollment {
  private busy: boolean = false;
  private provider: EasDataProvider;
  private session: EasSession;
  private term: EasTermItem;
  private list: ShenzhenSelectionList;

  constructor(provider: EasDataProvider, session: EasSession, term: EasTermItem, list: ShenzhenSelectionList) {
    this.provider = provider;
    this.session = session;
    this.term = term;
    this.list = list;
  }

  async refresh(active: () => boolean, checkKey: string = ''): Promise<SelectionUpdate> {
    const result = new SelectionUpdate();
    result.courses = await this.provider.getShenzhenSelection(this.session, this.term, result.pools);
    if (!active()) return result;
    await this.list.reconcile(result.courses, checkKey);
    result.updated = true;
    if (checkKey) result.message = result.courses.some(row => row.key === checkKey) ?
      '已在教务已选列表中确认' : '暂未查到该教学班，请核对教务结果后再决定是否重选';
    return result;
  }

  private async resolve(saved: ShenzhenSelectedCourse, active: () => boolean): Promise<ShenzhenSelectedCourse | undefined> {
    // 使用课号缩小范围，找不到原教学班时不猜测替代班级。
    for (let page = 1; page <= 10 && active(); page++) {
      const result = await this.provider.getShenzhenCatalog(this.session, this.term, saved.code || saved.name,
        page, saved.selectionModeID, active);
      const match = result.courses.find(row => row.key === saved.key);
      if (match) {
        if (!sameTeachingClass(saved, match) || ShenzhenCourseSubmission.closed(result.availability) ||
          ShenzhenCourseSubmission.closed(match)) return undefined;
        return match;
      }
      if (!result.more || !result.courses.length) break;
    }
    return undefined;
  }

  async enroll(saved: ShenzhenSelectedCourse, confirm: (row: ShenzhenSelectedCourse) => Promise<boolean>,
    visible: () => boolean): Promise<SelectionUpdate> {
    const result = new SelectionUpdate();
    const account = this.session.stuId;
    const type = this.session.getStudentType();
    const generation = this.session.sessionGeneration;
    const year = this.term.yearCode;
    const term = this.term.termCode;
    const selection = selectionTerm(this.term);
    const active = (): boolean => visible() && this.session.campus === EasCampus.SHENZHEN && !this.session.demoMode &&
      this.session.stuId === account && this.session.getStudentType() === type &&
      this.session.sessionGeneration === generation && this.term.yearCode === year && this.term.termCode === term &&
      selectionTerm(this.term) === selection;
    if (this.busy || !active() || saved.previewOnly || this.list.pending(saved.key) ||
      !this.list.courses.some(item => !item.previewOnly && item.key === saved.key &&
        item.selectionModeID === saved.selectionModeID)) return result;
    this.busy = true;
    try {
      const fresh = await this.resolve(saved, active);
      if (!active()) return result;
      if (!fresh) {
        result.message = '原教学班已变化或未开放，请在可选课程中重新核对';
        return result;
      }
      const request = fresh.selectionRequestID;
      if (!await confirm(fresh) || !active() || fresh.selectionRequestID !== request) return result;
      const attempt = await this.list.start(fresh);
      let status = 'unknown';
      let message = '';
      try {
        if (active()) {
          const reply = await ShenzhenCourseSubmission.submit(this.session, this.term, fresh, active);
          status = reply.status;
          message = reply.message;
        } else {
          status = 'blocked';
        }
      } catch (_) {
        // 发送后异常中断时，不能据此判定失败或自动重发。
      }
      await this.list.finish(attempt, status, message);
      if (!active()) return result;
      if (status === 'blocked' || status === 'rejected') {
        result.message = message || (status === 'blocked' ? '申请未发送' : '教务未通过本次申请');
        return result;
      }
      try {
        const checked = await this.refresh(active);
        checked.message = checked.courses.some(row => row.key === fresh.key) ? '已选上“' + selectionCourseTitle(fresh) + '”' :
          '教务已选列表暂未确认，请稍后点“核对”';
        return checked;
      } catch (_) {
        result.message = '未能刷新已选课程，请稍后点“核对”';
        return result;
      }
    } finally {
      this.busy = false;
    }
  }
}
