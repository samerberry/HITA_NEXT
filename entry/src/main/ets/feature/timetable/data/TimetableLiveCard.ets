import { common, WantAgent } from '@kit.AbilityKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { HitaColors } from '../../../common/theme/HitaColors';

// Keep the room number visible on the narrow capsule and beside the book illustration.
function courseRoom(place: string): string {
  const room = place.replace(/\s+/g, '')
    .replace(/^(?:哈尔滨工业大学)?(?:[（(]?(?:哈尔滨|威海|深圳|本部|一|二)校区[）)]?|[（(](?:深圳|威海|本部)[）)])[·,，-]*/, '');
  return Array.from(room || '地点待定').slice(-8).join('');
}

export class TimetableLiveCard {
  private before: boolean;
  private exam: boolean;
  private title: string;
  private content: liveViewManager.RichText[];
  private place: string;
  private during: string;
  private duringDetail: string;
  private remainingMs: number;

  constructor(before: boolean, exam: boolean, name: string, place: string, start: string, end: string, remainingMs: number) {
    this.before = before;
    this.exam = exam;
    this.place = exam ? place : courseRoom(place);
    this.remainingMs = Math.max(0, remainingMs);
    this.during = exam ? '考试中' : '上课中';
    this.duringDetail = exam ? end + ' 结束' : this.place;
    const stage = before ? (exam ? '即将考试' : '即将上课') : this.during;
    this.title = stage + ' · ' + name;
    if (exam) {
      const details = place + ' · ' + (before ? start + ' 开考' : this.duringDetail);
      const minutes = Math.ceil(this.remainingMs / 60000);
      const countdown = before ? minutes + '分钟后开考' : '剩余' + minutes + '分钟';
      this.content = [{ text: countdown + ' · ' + details }];
    } else {
      this.content = [{ text: before ? this.place + ' · ' + start + ' 上课' : this.place }];
    }
  }

  liveView(context: common.Context, action: WantAgent, id: number): liveViewManager.LiveView {
    const color = context.resourceManager.getColorSync(HitaColors.liveCapsule.id) >>> 0;
    const background = '#' + color.toString(16).padStart(8, '0');
    const payload: liveViewManager.LiveView = { id, event: 'SCHEDULE', isMute: true, liveViewData: {
      primary: { title: this.title, clickAction: action, keepTime: 0,
        layoutData: { layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_DEFAULT }, content: this.content }
    } };
    if (!this.exam) {
      payload.liveViewData.primary.extensionData = {
        type: liveViewManager.ExtensionType.EXTENSION_TYPE_PIC, pic: 'course_live_picture.png'
      };
    }
    if (this.before) {
      payload.liveViewData.capsule = { type: liveViewManager.CapsuleType.CAPSULE_TYPE_TIMER, status: 1,
        icon: 'course_live_icon.png', backgroundColor: background, isContentDisplayed: true,
        time: this.remainingMs, isCountdown: true, isPaused: false, content: this.place };
      // At zero the system can show text until the scheduler publishes the next phase.
      payload.timer = { time: this.remainingMs, isCountdown: true, isPaused: false,
        capsuleCountdownPreset: { presetTitle: this.during, presetContent: this.duringDetail } };
    } else {
      payload.liveViewData.capsule = { type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
        status: 1, icon: 'course_live_icon.png', backgroundColor: background,
        isContentDisplayed: true, title: this.during, content: this.duringDetail };
    }
    return payload;
  }
}
