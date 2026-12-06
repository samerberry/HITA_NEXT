import { common, WantAgent } from '@kit.AbilityKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { HitaColors } from '../../../common/theme/HitaColors';

export enum LivePhase { Before, During, After }

// The preview and live reminders use the same copy, capsule and expanded card.
export class TimetableLiveCard {
  capsuleTitle: string;
  capsuleContent: string;
  title: string;
  subtitle: string;
  private phase: LivePhase;
  private during: string;
  private endLabel: string;
  private remainingMs: number;

  constructor(phase: LivePhase, exam: boolean, name: string, place: string, start: string, end: string, remainingMs: number) {
    this.phase = phase;
    this.remainingMs = Math.max(0, remainingMs);
    const before = phase === LivePhase.Before;
    const ended = phase === LivePhase.After;
    this.during = exam ? '考试中' : '上课中';
    this.endLabel = end + (exam ? ' 结束' : ' 下课');
    const stage = before ? (exam ? '即将考试' : '即将上课') : this.during;
    this.title = (ended ? (exam ? '考试结束' : '本节结束') : stage) + ' · ' + name;
    const minutes = Math.ceil(this.remainingMs / 60000);
    const timeLabel = before ? start + (exam ? ' 开考' : ' 上课') : this.endLabel;
    const countdown = before ? minutes + '分钟后' + (exam ? '开考' : '上课') : '剩余' + minutes + '分钟';
    this.subtitle = (ended ? '' : countdown + ' · ') + place + ' · ' + timeLabel;
    const seconds = Math.ceil(this.remainingMs / 1000);
    this.capsuleTitle = ended ? (exam ? '考试结束' : '下课') : (before ?
      Math.floor(seconds / 60).toString().padStart(2, '0') + ':' + (seconds % 60).toString().padStart(2, '0') : this.during);
    this.capsuleContent = before ? place : (ended ? end : this.endLabel);
  }

  liveView(context: common.Context, action: WantAgent, id: number): liveViewManager.LiveView {
    const color = context.resourceManager.getColorSync(HitaColors.liveCapsule.id) >>> 0;
    const background = '#' + color.toString(16).padStart(8, '0');
    const payload: liveViewManager.LiveView = { id, event: 'SCHEDULE', isMute: true, liveViewData: {
      primary: { title: this.title, clickAction: action, keepTime: 0,
        layoutData: { layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_DEFAULT }, content: [{ text: this.subtitle }] }
    } };
    if (this.phase === LivePhase.Before) {
      payload.liveViewData.capsule = { type: liveViewManager.CapsuleType.CAPSULE_TYPE_TIMER, status: 1,
        icon: 'course_live_icon.png', backgroundColor: background, isContentDisplayed: true,
        time: this.remainingMs, isCountdown: true, isPaused: false, content: this.capsuleContent };
      // System UI can switch the capsule even if HITA is frozen at the start of the event.
      payload.timer = { time: this.remainingMs, isCountdown: true, isPaused: false,
        capsuleCountdownPreset: { presetTitle: this.during, presetContent: this.endLabel } };
    } else {
      payload.liveViewData.capsule = { type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
        status: this.phase === LivePhase.After ? -1 : 1, icon: 'course_live_icon.png', backgroundColor: background,
        isContentDisplayed: true, title: this.capsuleTitle, content: this.capsuleContent };
    }
    return payload;
  }
}
