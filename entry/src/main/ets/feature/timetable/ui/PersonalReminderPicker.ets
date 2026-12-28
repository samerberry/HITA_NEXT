import { common } from '@kit.AbilityKit';
import { HitaListRow } from '../../../common/components/HitaListRow';
import { CompatiblePickerMaterial } from '../../../common/theme/CompatiblePickerMaterial';
import { ClassReminderScheduler } from '../data/ClassReminderScheduler';

const LEADS: number[] = [-1, 5, 10, 15, 30, 60, 120, 1440];

export function personalReminderLabel(minutes: number): string {
  if (minutes <= 0) return '不提醒';
  if (minutes === 1440) return '提前 1 天';
  return minutes % 60 === 0 ? '提前 ' + (minutes / 60).toString() + ' 小时' :
    '提前 ' + minutes.toString() + ' 分钟';
}

@Component
export struct PersonalReminderPicker {
  @Prop minutes: number = -1;
  onChange: (minutes: number) => void = () => {};
  private active: boolean = false;

  aboutToAppear(): void { this.active = true; }
  aboutToDisappear(): void { this.active = false; }

  private async select(index: number): Promise<void> {
    const value = LEADS[index];
    if (!this.active || value === undefined || value === this.minutes) return;
    const ui = this.getUIContext();
    if (value > 0 && !await ClassReminderScheduler.requestNotification(ui.getHostContext() as common.UIAbilityContext)) {
      if (this.active) {
        try { ui.getPromptAction().showToast({ message: '请先在系统设置中允许通知' }); }
        catch (_) { /* 通知权限弹窗返回时，日程编辑页可能已经关闭。 */ }
      }
      return;
    }
    if (this.active) this.onChange(value);
  }

  build() {
    HitaListRow({ title: '日程提醒', showIcon: false, value: personalReminderLabel(this.minutes),
      onTap: () => {
        this.getUIContext().showTextPickerDialog(CompatiblePickerMaterial.textOptions({
          range: LEADS.map((value: number): string => personalReminderLabel(value)),
          selected: Math.max(0, LEADS.indexOf(this.minutes)), canLoop: false,
          onAccept: (result: TextPickerResult) => { void this.select(Number(result.index)); }
        }, true));
      } })
  }
}
