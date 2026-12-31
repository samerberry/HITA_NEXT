import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { HitaListRow, HitaRowAccessory } from '../../common/components/HitaListRow';
import { VenueDraft, VenueOption, VenueSlot, venueMessage } from './VenueData';
import { VenueOutcome, VenueService } from './VenueService';

const PREFERENCES: string[] = ['不需要', '需要', '不限'];

@Component
export struct VenueApplication {
  service?: VenueService;
  slot: VenueSlot = new VenueSlot('', '', '', 1, 2);
  open: boolean = false;
  onFinish: (notice: string) => void = () => {};
  onSending: (active: boolean) => void = () => {};
  @State private draft: VenueDraft = new VenueDraft();
  @State private loading: boolean = false;
  @State private sending: boolean = false;
  @State private error: string = '';
  @State private picker: string = '';
  @State private keyword: string = '';
  @State private options: VenueOption[] = [];
  @State private searching: boolean = false;
  @State private lookupNotice: string = '';
  private version: number = 0;
  private active: boolean = true;

  aboutToAppear(): void {
    this.active = true;
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.version++;
  }

  private async load(): Promise<void> {
    if (!this.service || this.loading) return;
    this.loading = true;
    this.error = '';
    try {
      const draft = await this.service.draft();
      if (this.active) this.draft = draft;
    } catch (error) {
      if (this.active) this.error = venueMessage(error);
    } finally {
      if (this.active) this.loading = false;
    }
  }

  private preference(steps: boolean): void {
    this.getUIContext().showTextPickerDialog({
      range: PREFERENCES, selected: Number(steps ? this.draft.steps : this.draft.movable), canLoop: false,
      onAccept: (result: TextPickerResult) => {
        if (typeof result.index !== 'number' || !this.active || this.sending) return;
        if (steps) this.draft.steps = String(result.index);
        else this.draft.movable = String(result.index);
      }
    });
  }

  private changePicker(kind: string): void {
    this.picker = this.picker === kind ? '' : kind;
    this.resetLookup('');
  }

  private resetLookup(value: string): void {
    this.keyword = value;
    this.options = [];
    this.lookupNotice = '';
    this.version++;
    this.searching = false;
  }

  private async lookup(): Promise<void> {
    if (!this.service || this.searching || !this.keyword.trim()) return;
    const version = ++this.version;
    this.searching = true;
    this.lookupNotice = '';
    this.getUIContext().getFocusController().clearFocus();
    try {
      const results = await this.service.lookup(this.keyword, this.picker === '审核教师');
      if (version !== this.version) return;
      this.options = results;
      if (!results.length) this.lookupNotice = '未找到匹配结果';
    } catch (error) {
      if (version === this.version) this.lookupNotice = venueMessage(error);
    } finally {
      if (version === this.version) this.searching = false;
    }
  }

  private confirm(): void {
    if (!this.service || !this.open || this.sending) return;
    this.error = this.draft.issue(this.slot, this.service.needsReviewer);
    if (this.error) return;
    const draft = this.draft;
    const message = [this.slot.label(), draft.applicant.name + ' · ' + draft.department.name + ' · ' + draft.count + ' 人',
      draft.phone, draft.reviewer.name ? '审核教师 ' + draft.reviewer.name : '', draft.reason.trim(),
      '具体教室由教务分配。'].filter((s: string) => !!s).join('\n');
    this.getUIContext().showAlertDialog({
      title: '确认提交借用申请？', message: message,
      primaryButton: { value: '返回修改', action: () => {} },
      secondaryButton: { value: '确认提交', action: () => {
        if (this.active && !this.sending && this.draft === draft) void this.send();
      } }
    });
  }

  private async send(): Promise<void> {
    if (!this.service || !this.open || this.sending) return;
    this.sending = true;
    this.onSending(true);
    try {
      const result = await this.service.submit(this.draft, this.slot, () => this.active);
      if (!this.active) return;
      if (result === VenueOutcome.CONFLICT) this.error = '该时段有冲突，请返回调整日期或节次';
      else if (result === VenueOutcome.REJECTED) this.error = '申请未通过校方校验，请核对信息或前往校方网页办理';
      else this.onFinish(result === VenueOutcome.SUBMITTED ? '申请已提交，请等待审核' : '未确认提交结果，请先核对记录，避免重复提交');
    } catch (error) {
      if (this.active) this.error = venueMessage(error);
    } finally {
      if (this.active) {
        this.sending = false;
        this.onSending(false);
      }
    }
  }

  @Builder
  private choose(kind: string, value: string, divider: boolean) {
    HitaListRow({ showIcon: false, title: kind, value: value || '请选择', divider: divider,
      accessory: HitaRowAccessory.DISCLOSURE, expanded: this.picker === kind, onTap: () => this.changePicker(kind) })
    if (this.picker === kind) {
      Row({ space: HitaDesign.spaceXs }) {
        Search({ value: this.keyword, placeholder: kind === '审核教师' ? '姓名或工号' : '单位名称' })
          .height(HitaDesign.minTouchTarget).layoutWeight(1).fontColor(HitaColors.onSurface)
          .onChange((text: string) => this.resetLookup(text)).onSubmit(() => { void this.lookup(); })
        HitaButton({ label: '查询', fitContent: true, disabled: this.searching || !this.keyword.trim(),
          buttonHeight: HitaDesign.controlHeight, onTap: () => { void this.lookup(); } })
      }.padding({ left: HitaDesign.gap, right: HitaDesign.gap, bottom: HitaDesign.gap })
      if (this.lookupNotice) {
        Text(this.lookupNotice).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).padding(HitaDesign.gap)
      }
      ForEach(this.options, (option: VenueOption) => {
        HitaListRow({ showIcon: false, title: option.name, subtitle: option.note, divider: true,
          onTap: () => {
            if (kind === '审核教师') this.draft.reviewer = option;
            else this.draft.department = option;
            this.changePicker(kind);
            this.error = '';
          } })
      }, (option: VenueOption) => option.code)
    }
  }

  @Builder
  private form() {
    Column({ space: HitaDesign.gap }) {
      Text(this.slot.label()).width('100%').fontSize(HitaDesign.section).fontColor(HitaColors.onSurface)
      Text('教务统一分配教室。如有意向楼栋或教室，请写入借用原因。')
        .width('100%').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      TextInput({ text: this.draft.count, placeholder: '预计使用人数' }).type(InputType.Number).maxLength(4)
        .fontSize(HitaDesign.body).onChange((v: string) => { this.draft.count = v; this.error = ''; })
      TextArea({ text: this.draft.reason, placeholder: '借用原因' }).minLines(2).maxLines(5).maxLength(300)
        .fontSize(HitaDesign.body).onChange((v: string) => { this.draft.reason = v; this.error = ''; })
    }.width('100%').padding(HitaDesign.inset).borderRadius(HitaDesign.cardRadius).backgroundColor($r('app.color.hita_surface'))
    Column() {
      HitaListRow({ showIcon: false, title: '使用教学设备', accessory: HitaRowAccessory.SWITCH,
        checked: this.draft.equipment, onToggle: (v: boolean) => { this.draft.equipment = v; } })
      HitaListRow({ showIcon: false, title: '阶梯教室', divider: true, value: PREFERENCES[Number(this.draft.steps)],
        onTap: () => this.preference(true) })
      HitaListRow({ showIcon: false, title: '可移动座椅', divider: true, value: PREFERENCES[Number(this.draft.movable)],
        onTap: () => this.preference(false) })
    }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    Column() {
      Column({ space: HitaDesign.spaceXs }) {
        Text('申请与使用人  ' + this.draft.applicant.name).width('100%').fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
        TextInput({ text: this.draft.phone, placeholder: '联系电话' }).type(InputType.PhoneNumber).maxLength(20)
          .fontSize(HitaDesign.body).onChange((v: string) => { this.draft.phone = v; this.error = ''; })
      }.padding(HitaDesign.inset)
      this.choose('使用单位', this.draft.department.name, true)
      if (this.service?.needsReviewer) {
        this.choose('审核教师', this.draft.reviewer.name, true)
      }
    }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  build() {
    Column({ space: HitaDesign.gap }) {
      if (this.loading) {
        LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl)
      } else {
        if (this.draft.applicant.code) {
          this.form()
        }
        if (this.error) {
          Text(this.error).fontSize(HitaDesign.caption).fontColor(HitaColors.error)
        }
        if (this.draft.applicant.code) {
          HitaButton({ label: this.sending ? '正在提交' : '提交申请', disabled: this.sending || !this.open,
            onTap: () => this.confirm() })
        } else {
          HitaButton({ label: '重新加载', variant: HitaButtonVariant.SECONDARY, onTap: () => { void this.load(); } })
        }
      }
    }.width('100%').enabled(!this.sending)
  }
}
