import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { call } from '@kit.TelephonyKit';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaListRow } from '../common/components/HitaListRow';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { ContactCard, ContactEntry, ContactOption, DirectorySource, contactNumber, entryHeading, entryNote } from '../feature/contacts/CampusDirectory';

interface ContactParams {
  campus: string;
  id: string;
  fromDepartment: boolean;
}

@Entry
@Component
struct ContactDetailPage {
  @StorageProp('hita_status_bar_vp') private top: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') private bottom: number = NAV_BAR_INSET_FALLBACK;
  @State private card: ContactCard | undefined = undefined;
  @State private failed: boolean = false;
  private campus: string = '';
  private fromDepartment: boolean = false;
  private closed: boolean = false;

  aboutToAppear(): void {
    void this.load();
  }

  aboutToDisappear(): void {
    this.closed = true;
  }

  private async load(): Promise<void> {
    const ui = this.getUIContext();
    try {
      const params = ui.getRouter().getParams() as ContactParams;
      this.campus = params.campus;
      this.fromDepartment = params.fromDepartment;
      const directory = await DirectorySource.read(ui, this.campus);
      if (this.closed) return;
      this.card = ContactCard.resolve(directory, params.id);
      this.failed = !this.card;
    } catch (_) {
      if (!this.closed) this.failed = true;
    }
  }

  private toast(message: string): void {
    if (this.closed) return;
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (_) {
      // The host window can close while the system clipboard is being updated.
    }
  }

  private async copy(value: string): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value));
      this.toast('已复制');
    } catch (_) {
      this.toast('复制失败，请重试');
    }
  }

  private async dial(phone: string): Promise<void> {
    const number = contactNumber(phone);
    if (!number) return;
    try {
      // The system dial pad displays the number. Only the user can initiate the call.
      await call.makeCall(number);
    } catch (_) {
      this.toast('无法打开拨号盘，请复制号码');
    }
  }

  private async openLink(url: string, title: string, external: boolean = false): Promise<void> {
    if (!/^https?:\/\//i.test(url)) return;
    try {
      if (external) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        await context.openLink(url, { appLinkingOnly: false });
      } else {
        await this.getUIContext().getRouter().pushUrl({ url: 'pages/WebBrowserPage', params: { url: url, title: title } });
      }
    } catch (_) {
      this.toast('暂时无法打开链接');
    }
  }

  @Builder
  private field(label: string, value: string, phone: boolean) {
    Row({ space: HitaDesign.spaceXs }) {
      Column({ space: HitaDesign.space2xs }) {
        if (label) {
          Text(label).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }
        Text(value).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).wordBreak(WordBreak.BREAK_ALL)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      HitaButton({ label: '复制', fitContent: true, variant: HitaButtonVariant.SECONDARY,
        buttonHeight: HitaDesign.controlHeight, onTap: () => { void this.copy(value); } })
      if (phone && contactNumber(value) && canIUse('SystemCapability.Applications.Contacts')) {
        HitaButton({ label: '拨号', fitContent: true, buttonHeight: HitaDesign.controlHeight,
          onTap: () => { void this.dial(value); } })
      }
    }.width('100%')
  }

  @Builder
  private details(card: ContactCard) {
    Column({ space: HitaDesign.spaceMd }) {
      Column({ space: HitaDesign.spaceXs }) {
        Text(card.name).fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
        if (card.caption) {
          Text(card.caption).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }
        if (card.description) {
          Text(card.description).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
      ForEach(card.primaryPhones(), (phone: string) => {
        this.field('电话', phone, true)
      }, (phone: string) => phone)
      if (card.email) {
        this.field('邮箱', card.email, false)
      }
      if (card.office) {
        this.field('地点', card.office, false)
      }
    }.width('100%').padding(HitaDesign.inset).backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)

    if (card.options.length) {
      Column() {
        ForEach(card.options, (option: ContactOption, index: number) => {
          if (option.phone) {
            if (index > 0) {
              Divider().strokeWidth(HitaDesign.hairline).color(HitaColors.divider)
                .margin({ left: HitaDesign.inset, right: HitaDesign.inset })
            }
            Column({ space: HitaDesign.space2xs }) {
              Text(option.title).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
              if (option.subtitle) {
                Text(option.subtitle).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              }
              this.field('', option.phone, true)
            }.padding(HitaDesign.inset).width('100%').alignItems(HorizontalAlign.Start)
          } else if (option.externalURL) {
            HitaListRow({ showIcon: false, title: option.title, subtitle: option.subtitle, divider: index > 0,
              onTap: () => { void this.openLink(option.externalURL, option.title, true); } })
          }
        }, (option: ContactOption) => option.id)
      }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }

    if (card.department && !this.fromDepartment) {
      Column() {
        HitaListRow({ showIcon: false, title: card.department.name, subtitle: card.departmentPhone(),
          onTap: () => {
            if (card.department) DirectorySource.open(this.getUIContext(), this.campus, card.department.id);
          } })
      }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }
    if (card.entries.length) {
      Column() {
        ForEach(card.entries, (item: ContactEntry, index: number) => {
          HitaListRow({ showIcon: false, title: entryHeading(item), subtitle: entryNote(item), detail: item.duties,
            divider: index > 0, onTap: () => DirectorySource.open(this.getUIContext(), this.campus, item.id, true) })
        }, (item: ContactEntry) => item.id)
      }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => this.getUIContext().getRouter().back() })
          Text('联系方式').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          if (this.card?.source) {
            HeaderActionButton({ label: '来源', onTap: () => {
              if (this.card) void this.openLink(this.card.source, this.card.name);
            } })
          }
        }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Scroll() {
        Column({ space: HitaDesign.spaceMd }) {
          if (this.card) {
            this.details(this.card)
          } else if (this.failed) {
            Text('未找到该联系方式').fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
          } else {
            LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl)
          }
        }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.bottom + HitaDesign.spaceLg })
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto)
    }
    .width('100%').height('100%').padding({ top: this.top })
    .backgroundColor($r('app.color.hita_page'))
  }
}
