import { common, WantAgent } from '@kit.AbilityKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { HitaColors } from '../../../common/theme/HitaColors';

export class TimetableLiveCard {
  private before: boolean;
  private title: string;
  private content: liveViewManager.RichText[];
  private place: string;
  private during: string;
  private endLabel: string;
  private remainingMs: number;

  constructor(before: boolean, exam: boolean, name: string, place: string, start: string, end: string, remainingMs: number) {
    this.before = before;
    this.place = place;
    this.remainingMs = Math.max(0, remainingMs);
    this.during = exam ? '考试中' : '上课中';
    this.endLabel = end + (exam ? ' 结束' : ' 下课');
    const stage = before ? (exam ? '即将考试' : '即将上课') : this.during;
    this.title = stage + ' · ' + name;
    const timeLabel = before ? start + (exam ? ' 开考' : ' 上课') : this.endLabel;
    const details = place + ' · ' + timeLabel;
    if (exam) {
      const minutes = Math.ceil(this.remainingMs / 60000);
      const countdown = before ? minutes + '分钟后开考' : '剩余' + minutes + '分钟';
      this.content = [{ text: countdown + ' · ' + details }];
    } else if (before) {
      this.content = [{ text: '距上课 ' }, { text: '${placeholder.timer}' }, { text: ' · ' + details }];
    } else {
      this.content = [{ text: details }];
    }
  }

  liveView(context: common.Context, action: WantAgent, id: number): liveViewManager.LiveView {
    const color = context.resourceManager.getColorSync(HitaColors.liveCapsule.id) >>> 0;
    const background = '#' + color.toString(16).padStart(8, '0');
    const payload: liveViewManager.LiveView = { id, event: 'SCHEDULE', isMute: true, liveViewData: {
      primary: { title: this.title, clickAction: action, keepTime: 0,
        layoutData: { layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_DEFAULT }, content: this.content }
    } };
    if (this.before) {
      payload.liveViewData.capsule = { type: liveViewManager.CapsuleType.CAPSULE_TYPE_TIMER, status: 1,
        icon: 'course_live_icon.png', backgroundColor: background, isContentDisplayed: true,
        time: this.remainingMs, isCountdown: true, isPaused: false, content: this.place };
      // At zero the system can show text until the scheduler publishes the next phase.
      payload.timer = { time: this.remainingMs, isCountdown: true, isPaused: false,
        capsuleCountdownPreset: { presetTitle: this.during, presetContent: this.endLabel } };
    } else {
      payload.liveViewData.capsule = { type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
        status: 1, icon: 'course_live_icon.png', backgroundColor: background,
        isContentDisplayed: true, title: this.during, content: this.endLabel };
    }
    return payload;
  }
}
