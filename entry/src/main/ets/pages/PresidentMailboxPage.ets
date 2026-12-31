import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { call } from '@kit.TelephonyKit';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaListRow, HitaRowAccessory } from '../common/components/HitaListRow';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { CourseModeSegment } from '../feature/timetable/views/CourseModeSegment';
import { EasCampus } from '../feature/eas/EasSession';
import { EasSessionStore } from '../feature/eas/EasSessionStore';
import { MailboxContact, MailboxLetter, MailboxOptions, SZ_FORM, HIT_MAILBOX, WH_MAILBOX, WH_OFFICE, WH_VPN }
  from '../feature/mailbox/MailboxLetter';
import { MailboxClient } from '../feature/mailbox/MailboxClient';
import { MailboxFolder, MailboxStore } from '../feature/mailbox/MailboxStore';

const CAMPUSES: EasCampus[] = [EasCampus.SHENZHEN, EasCampus.BENBU, EasCampus.WEIHAI];

@Entry
@Component
struct PresidentMailboxPage {
  @StorageProp('hita_status_bar_vp') private top: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') private bottom: number = NAV_BAR_INSET_FALLBACK;
  @State private tab: number = 0;
  @State private ready: boolean = false;
  @State private demo: boolean = false;
  @State private working: boolean = false;
  @State private loadingTypes: boolean = false;
  @State private unsaved: boolean = false;
  @State private showFolder: boolean = false;
  @State private record: MailboxLetter | undefined = undefined;
  @State private remember: boolean = false;
  @State private options: MailboxOptions = new MailboxOptions();
  @State private draft: MailboxLetter = new MailboxLetter();
  @State private box: MailboxFolder = new MailboxFolder();
  @State private code: string = '';
  @State private seconds: number = 0;
  private client: MailboxClient = new MailboxClient(true);
  private store: MailboxStore = new MailboxStore();
  private scroll: Scroller = new Scroller();
  private closed: boolean = false;
  private timer: number = -1;
  private delayed: number = -1;

  aboutToAppear(): void {
    void this.start();
  }

  private async start(): Promise<void> {
    const ui = this.getUIContext();
    const params = ui.getRouter().getParams() as Record<string, EasCampus>;
    const context = ui.getHostContext() as common.UIAbilityContext;
    const sessions = EasSessionStore.getInstance();
    await sessions.init(context);
    const session = await sessions.loadPreferred();
    await this.store.init(context, session);
    if (this.closed) return;
    this.demo = session?.demoMode === true;
    this.client = new MailboxClient(this.demo);
    this.tab = Math.max(0, CAMPUSES.indexOf(session?.campus ?? params?.['campus'] ?? EasCampus.SHENZHEN));
    if (this.tab !== 2) {
      this.unsaved = !this.store.load(this.tab);
      this.box = this.store.folder(this.tab);
      this.draft = this.box.current();
    }
    if (this.tab === 0 && !this.demo) {
      this.loadingTypes = true;
      void this.loadTypes();
    }
    this.ready = true;
  }

  onPageHide(): void {
    this.savePending();
  }

  aboutToDisappear(): void {
    this.closed = true;
    this.savePending();
    this.client.close();
    clearInterval(this.timer);
  }

  onBackPress(): boolean {
    if (this.working) return true;
    if (!this.showFolder) return false;
    if (this.record) this.record = undefined;
    else this.showFolder = false;
    this.scroll.scrollEdge(Edge.Top);
    return true;
  }

  private async loadTypes(): Promise<void> {
    const types = await this.client.loadOptions();
    if (this.closed) return;
    this.options = types;
    this.loadingTypes = false;
  }

  private toast(message: string): void {
    if (this.closed) return;
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (_) {
      // The window may have disappeared while a request was pending.
    }
  }

  private edited(): void {
    clearTimeout(this.delayed);
    this.delayed = setTimeout(() => this.savePending(), 450);
  }

  private savePending(): void {
    if (this.delayed < 0) return;
    clearTimeout(this.delayed);
    this.delayed = -1;
    this.box.save(this.draft);
    this.flush();
  }

  private flush(): void {
    this.unsaved = !this.store.flush(this.tab);
  }

  private openFolder(): void {
    this.getUIContext().getFocusController().clearFocus();
    this.savePending();
    this.showFolder = true;
    this.scroll.scrollEdge(Edge.Top);
  }

  private compose(letter: MailboxLetter = new MailboxLetter(), rewrite: boolean = false): void {
    this.draft = MailboxLetter.copy(letter);
    if (rewrite) this.draft.id = '';
    this.box.save(this.draft);
    this.flush();
    this.code = '';
    this.remember = false;
    this.record = undefined;
    this.showFolder = false;
    this.scroll.scrollEdge(Edge.Top);
  }

  private async confirm(title: string, message: string, action: string, remove: boolean = false): Promise<boolean> {
    try {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: title, message: message,
        buttons: [
          { text: '取消', color: $r('app.color.hita_text_secondary') },
          { text: action, color: remove ? HitaColors.error : HitaColors.primary }
        ]
      });
      return choice.index === 1 && !this.closed;
    } catch (_) {
      return false;
    }
  }

  private async remove(letter: MailboxLetter, sent: boolean): Promise<void> {
    if (!await this.confirm(sent ? '删除本机发信记录' : '删除草稿', letter.title || '无主题', '删除', true)) return;
    if (sent) this.box.sent = this.box.sent.filter(row => row.id !== letter.id);
    else {
      this.box.drafts = this.box.drafts.filter(row => row.id !== letter.id);
      if (letter.id === this.draft.id) {
        this.box.active = '';
        this.draft = new MailboxLetter();
        this.code = '';
      }
    }
    this.flush();
  }

  private async removeContact(index: number): Promise<void> {
    if (!await this.confirm('删除常用联系方式', this.box.contacts[index].name, '删除', true)) return;
    this.box.contacts = this.box.contacts.filter((_item, position) => position !== index);
    this.flush();
  }

  private async getCode(): Promise<void> {
    if (this.working || this.demo || this.loadingTypes || this.seconds) return;
    this.working = true;
    const error = await this.client.sendCode(this.draft.phone);
    if (this.closed) return;
    this.working = false;
    if (!error) this.code = '';
    this.toast(error || '验证码已发送');
    this.seconds = this.client.remaining();
    if (this.seconds > 0) {
      clearInterval(this.timer);
      this.timer = setInterval(() => {
        this.seconds = this.client.remaining();
        if (!this.seconds) clearInterval(this.timer);
      }, 1000);
    }
  }

  private async submit(): Promise<void> {
    if (this.working || this.demo || this.loadingTypes || this.tab !== 0) return;
    this.getUIContext().getFocusController().clearFocus();
    this.savePending();
    this.working = true;
    const letter = MailboxLetter.copy(this.draft);
    const message = '将以' + letter.name.trim() + '的名义向深圳校区领导信箱（书记）提交“' + letter.title.trim() + '”。';
    const error = await this.client.submit(letter, this.code, () => this.confirm('确认发送信件', message, '确认发送'));
    if (this.closed) return;
    this.working = false;
    if (error) {
      if (error !== '已取消') this.toast(error);
      return;
    }
    this.box.delivered(letter);
    if (this.remember) this.box.remember(letter);
    this.flush();
    this.draft = new MailboxLetter();
    this.remember = false;
    this.code = '';
    this.scroll.scrollEdge(Edge.Top);
    this.toast(this.unsaved ? '学校已接收，未能保存本机记录' : '学校已接收信件');
  }

  private async copy(value: string, message: string = '已复制'): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value));
      this.toast(message);
    } catch (_) {
      this.toast('复制失败，请重试');
    }
  }

  private async openMail(): Promise<void> {
    if (this.working || this.demo || this.tab !== 1) return;
    this.savePending();
    const letter = MailboxLetter.copy(this.draft);
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await context.startAbility({ action: 'ohos.want.action.viewData', uri: letter.mailto() });
    } catch (_) {
      await this.copy(letter.address(), '无法打开邮件应用，已复制收件地址');
    }
  }

  private async openSite(url: string, title: string): Promise<void> {
    this.savePending();
    try {
      await this.getUIContext().getRouter().pushUrl({ url: 'pages/WebBrowserPage', params: { title: title, url: url } });
    } catch (_) {
      this.toast('无法打开网页');
    }
  }

  private async dial(): Promise<void> {
    try {
      if (canIUse('SystemCapability.Applications.Contacts')) {
        await call.makeCall(WH_OFFICE.replace('-', ''));
      } else {
        await this.copy(WH_OFFICE, '已复制办公室电话');
      }
    } catch (_) {
      await this.copy(WH_OFFICE, '无法打开拨号盘，已复制办公室电话');
    }
  }

  @Builder
  private label(text: string) {
    Text(text).fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium)
      .fontColor(HitaColors.onSurfaceVariant).width('100%')
  }

  @Builder
  private writing() {
    Column({ space: HitaDesign.spaceSm }) {
      if (this.tab === 0) {
        Row({ space: HitaDesign.spaceXs }) {
          Text('深圳校区领导信箱（书记）').fontSize(HitaDesign.body)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          Select(this.options.topics.map((item: string): SelectOption => ({ value: item })))
            .selected(this.options.topics.indexOf(this.draft.topic))
            .value(this.options.topics.includes(this.draft.topic) ? this.draft.topic : '信件类别')
            .accessibilityText('信件类别').font({ size: HitaDesign.caption })
            .onSelect((index: number) => { this.draft.topic = this.options.topics[index]; this.edited(); })
        }.width('100%')
      } else {
        CourseModeSegment({ labels: ['校长信箱', '书记信箱'], selectedIndex: this.draft.secretary ? 1 : 0,
          onSelect: (index: number) => { this.draft.secretary = index === 1; this.edited(); } })
        Row({ space: HitaDesign.spaceXs }) {
          Text(this.draft.address()).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).layoutWeight(1)
          HitaButton({ label: '复制', variant: HitaButtonVariant.SECONDARY, fitContent: true,
            buttonHeight: HitaDesign.controlHeight, onTap: () => { void this.copy(this.draft.address()); } })
        }.width('100%')
      }
      TextInput({ text: this.draft.title, placeholder: '主题' })
        .fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).backgroundColor(HitaColors.control)
        .borderRadius(HitaDesign.fieldRadius).maxLength(255)
        .onChange((value: string) => { this.draft.title = value; this.edited(); })
      TextArea({ text: this.draft.content, placeholder: '写下你的意见或建议' })
        .fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).backgroundColor(HitaColors.control)
        .borderRadius(HitaDesign.fieldRadius).maxLength(65535)
        .constraintSize({ minHeight: HitaDesign.spaceXl * 5, maxHeight: HitaDesign.spaceXl * 12 })
        .onChange((value: string) => { this.draft.content = value; this.edited(); })
    }.width('100%').padding(HitaDesign.inset).backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private shenzhen() {
    this.label('来信人')
    Column() {
      Column({ space: HitaDesign.spaceSm }) {
        Row({ space: HitaDesign.spaceXs }) {
          TextInput({ text: this.draft.name, placeholder: '真实姓名' })
            .fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).backgroundColor(HitaColors.control)
            .borderRadius(HitaDesign.fieldRadius).maxLength(50).layoutWeight(1)
            .onChange((value: string) => { this.draft.name = value; this.edited(); })
          Select([{ value: '先生' }, { value: '女士' }]).selected(Number(this.draft.gender))
            .value(this.draft.gender === '0' ? '先生' : '女士').accessibilityText('称谓')
            .font({ size: HitaDesign.caption })
            .onSelect((index: number) => { this.draft.gender = index.toString(); this.edited(); })
        }.width('100%')
        Select(this.options.senders.map((item: string): SelectOption => ({ value: item })))
          .selected(this.options.senders.indexOf(this.draft.sender)).width('100%')
          .value(this.options.senders.includes(this.draft.sender) ? this.draft.sender : '来信人身份')
          .font({ size: HitaDesign.caption }).accessibilityText('来信人身份')
          .onSelect((index: number) => { this.draft.sender = this.options.senders[index]; this.edited(); })
        TextInput({ text: this.draft.email, placeholder: '回复邮箱' }).type(InputType.Email)
          .fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).backgroundColor(HitaColors.control)
          .borderRadius(HitaDesign.fieldRadius).maxLength(50)
          .onChange((value: string) => { this.draft.email = value; this.edited(); })
        TextInput({ text: this.draft.phone, placeholder: '手机号码' }).type(InputType.Number)
          .fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).backgroundColor(HitaColors.control)
          .borderRadius(HitaDesign.fieldRadius).maxLength(11)
          .onChange((value: string) => { this.draft.phone = value; this.code = ''; this.edited(); })
        Row({ space: HitaDesign.spaceXs }) {
          TextInput({ text: this.code, placeholder: '短信验证码' }).type(InputType.Number)
            .fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).backgroundColor(HitaColors.control)
            .borderRadius(HitaDesign.fieldRadius).layoutWeight(1)
            .onChange((value: string) => { this.code = value; })
          HitaButton({ label: this.seconds ? this.seconds.toString() + ' 秒' : '获取验证码',
            disabled: this.demo || this.working || this.loadingTypes || this.seconds > 0,
            fitContent: true, variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.minTouchTarget,
            onTap: () => { void this.getCode(); } })
        }.width('100%')
      }.width('100%').padding({ top: HitaDesign.inset, left: HitaDesign.inset, right: HitaDesign.inset })
      HitaListRow({ showIcon: false, title: '发送后记住联系方式', accessory: HitaRowAccessory.SWITCH,
        checked: this.remember, onToggle: (value: boolean) => { this.remember = value; } })
    }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    HitaButton({ label: '提交信件', disabled: this.demo || this.loadingTypes || this.working,
      onTap: () => { void this.submit(); } })
  }

  @Builder
  private editor() {
    this.writing()
    if (this.demo) {
      this.label('演示账号仅支持本机编辑')
    }
    if (this.tab === 0) {
      this.shenzhen()
    } else {
      HitaButton({ label: '在邮件应用中继续', disabled: this.demo, onTap: () => { void this.openMail(); } })
    }
    if (!this.demo) {
      Column() {
        HitaListRow({ title: this.tab === 0 ? '在官网写信' : '查看学校信箱说明', showIcon: false,
          onTap: () => { void this.openSite(this.tab === 0 ? SZ_FORM : HIT_MAILBOX, '领导信箱'); } })
      }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }
  }

  @Builder
  private weihai() {
    this.label('校外请先登录威海 WebVPN，再访问信箱')
    Column() {
      HitaListRow({ showIcon: false, title: '威海校长信箱', subtitle: WH_MAILBOX, disabled: this.demo,
        onTap: () => { void this.openSite(WH_MAILBOX, '威海校长信箱'); } })
      HitaListRow({ showIcon: false, title: '威海 WebVPN', divider: true,
        onTap: () => { void this.openSite(WH_VPN, '威海 WebVPN'); } })
      HitaListRow({ showIcon: false, title: '复制校内信箱网址', divider: true,
        onTap: () => { void this.copy(WH_MAILBOX); } })
    }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    this.label('其他联系方式')
    Column() {
      HitaListRow({ showIcon: false, title: '校区办公室', subtitle: WH_OFFICE,
        onTap: () => { void this.dial(); } })
    }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private letters(rows: MailboxLetter[], sent: boolean) {
    this.label(sent ? '已发送 · 本机记录' : '草稿')
    Column() {
      ForEach(rows, (item: MailboxLetter, index: number) => {
        Row() {
          HitaListRow({ showIcon: false, title: item.title || '无主题', subtitle: new Date(item.updated).toLocaleString(),
            divider: index > 0, onTap: () => {
              if (sent) {
                this.record = item;
                this.scroll.scrollEdge(Edge.Top);
              } else this.compose(item);
            } }).layoutWeight(1)
          HitaButton({ label: '删除', fitContent: true, buttonHeight: HitaDesign.compactControlHeight,
            variant: HitaButtonVariant.DANGER, onTap: () => { void this.remove(item, sent); } })
        }.width('100%').padding({ right: HitaDesign.spaceSm })
      }, (item: MailboxLetter) => item.id)
    }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private localFolder() {
    if (this.box.drafts.length) {
      this.letters(this.box.drafts, false)
    }
    if (this.box.sent.length) {
      this.letters(this.box.sent, true)
    }
    if (this.box.contacts.length) {
      this.label('常用联系方式')
      Column() {
        ForEach(this.box.contacts, (item: MailboxContact, index: number) => {
          Row() {
            HitaListRow({ showIcon: false, title: item.name, subtitle: item.email, divider: index > 0,
              onTap: () => {
                this.draft.fill(item);
                this.code = '';
                this.showFolder = false;
                this.edited();
                this.scroll.scrollEdge(Edge.Top);
              } }).layoutWeight(1)
            HitaButton({ label: '删除', fitContent: true, buttonHeight: HitaDesign.compactControlHeight,
              variant: HitaButtonVariant.DANGER, onTap: () => { void this.removeContact(index); } })
          }.width('100%').padding({ right: HitaDesign.spaceSm })
        }, (_item: MailboxContact, index: number) => index.toString() + ':' + this.box.contacts.length)
      }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }
    if (!this.box.drafts.length && !this.box.sent.length && !this.box.contacts.length) {
      Text('本机信箱为空').fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
        .margin({ top: HitaDesign.spaceXl })
    }
  }

  @Builder
  private sentLetter(item: MailboxLetter) {
    Column({ space: HitaDesign.spaceSm }) {
      Text(item.title).fontSize(HitaDesign.section).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
      this.label(item.name + ' · ' + item.topic + ' · ' + new Date(item.updated).toLocaleString())
      Text(item.content).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).copyOption(CopyOptions.InApp)
    }.alignItems(HorizontalAlign.Start).width('100%').padding(HitaDesign.inset)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    HitaButton({ label: '以此重写', onTap: () => this.compose(item, true) })
    HitaButton({ label: '复制正文', variant: HitaButtonVariant.SECONDARY,
      onTap: () => { void this.copy(item.content); } })
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => {
            if (!this.onBackPress()) this.getUIContext().getRouter().back();
          } })
          Text(this.record ? '已发送' : this.showFolder ? '本机信箱' : '校长信箱')
            .fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface).layoutWeight(1)
          if (this.ready && this.tab !== 2 && !this.record) {
            HeaderActionButton({ label: this.showFolder ? '写新信' : '本机信箱', disabled: this.working,
              onTap: () => {
                if (this.showFolder) this.compose();
                else this.openFolder();
              } })
          }
        }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      if (this.ready) {
        Scroll(this.scroll) {
          Column({ space: HitaDesign.spaceSm }) {
            if (this.unsaved && this.tab !== 2) {
              Text('本机存储不可用，请在离开前复制信件').fontSize(HitaDesign.caption).fontColor(HitaColors.error)
            }
            if (this.record) {
              this.sentLetter(this.record)
            } else if (this.showFolder) {
              this.localFolder()
            } else if (this.tab === 2) {
              this.weihai()
            } else {
              this.editor()
            }
          }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth }).enabled(!this.working)
          .padding({ top: HitaDesign.space2xs, left: HitaDesign.inset, right: HitaDesign.inset,
            bottom: this.bottom + HitaDesign.spaceLg })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
      } else {
        LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl)
      }
    }.width('100%').height('100%').padding({ top: this.top }).backgroundColor($r('app.color.hita_page'))
  }
}
