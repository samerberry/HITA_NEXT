import { HitaDesign } from '../../../common/theme/HitaDesign';
import { HitaColors } from '../../../common/theme/HitaColors';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { HeaderBackButton } from '../../../common/components/HeaderBackButton';
import { HitaButton, HitaButtonVariant } from '../../../common/components/HitaButton';
import { HitaListRow } from '../../../common/components/HitaListRow';
import { EasTimeTools } from '../../../common/util/EasTimeTools';
import { Grader } from './Grader';
import { RainClass } from './RainClass';
import { HOMEWORK_SOURCES, HomeworkBoard, platformName } from './HomeworkBoard';
import { HomeworkService, homeworkMessage } from './HomeworkService';
import { HomeworkAuth } from './HomeworkTypes';
import { HomeworkWebLogin } from './HomeworkWebLogin';

@Component
export struct HomeworkPlatforms {
  @Prop boards: HomeworkBoard[] = [];
  @Prop now: number = Date.now();
  @Prop refreshing: boolean = false;
  onClose: () => void = () => {};
  onRefresh: () => void = () => {};
  @StorageProp('hita_nav_bar_vp') navBarInset: number = 16;
  @State private platform: string = '';
  @State private origin: string = '';
  @State private username: string = '';
  @State private password: string = '';
  @State private busy: boolean = false;
  @State private errorText: string = '';
  private generation: number = 0;
  private alive: boolean = false;

  aboutToAppear(): void {
    this.alive = true;
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.generation++;
    this.password = '';
    this.username = '';
  }

  private board(platform: string): HomeworkBoard | undefined {
    return this.boards.find(item => item.platform === platform);
  }

  private status(platform: string): string {
    const board = this.board(platform);
    if (!board) {
      if (platform === 'grader') return '深圳校区 · 校外网关或校园网';
      if (platform === 'genius') return '深圳校区 · 平台账号登录';
      return '长江雨课堂 · 网页登录';
    }
    return HomeworkBoard.activeItems(board, this.now).length.toString() + ' 项待办 · ' + EasTimeTools.printDate(board.updatedAt) + ' ' +
      EasTimeTools.printTime(board.updatedAt) + ' 更新';
  }

  private select(platform: string): void {
    this.generation++;
    this.busy = false;
    this.username = '';
    this.password = '';
    this.errorText = '';
    this.origin = platform === 'rain' ? RainClass.ORIGIN : '';
    this.platform = platform;
  }

  private async connect(session?: HomeworkAuth): Promise<void> {
    if (this.busy || !this.platform) return;
    const generation = ++this.generation;
    const live = (): boolean => this.alive && generation === this.generation;
    this.busy = true;
    this.errorText = '';
    try {
      if (session && session.platform === this.platform && session.origin === this.origin) {
        await HomeworkService.connectWeb(session, live);
      } else if (this.platform === 'genius') {
        const request = HomeworkService.connectGenius(this.username.trim(), this.password, live);
        this.password = '';
        await request;
      } else {
        return;
      }
      if (live()) this.select('');
    } catch (error) {
      if (live()) this.errorText = homeworkMessage(HomeworkService.reason(error as Error), this.platform, true);
    } finally {
      if (live()) this.busy = false;
    }
  }

  private async disconnect(platform: string): Promise<void> {
    if (this.busy || this.refreshing) return;
    const generation = this.generation;
    try {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: '断开 ' + platformName(platform) + '？',
        message: '移除该平台在本机的登录状态、作业和提醒。手动添加的待办会保留。',
        buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') }, { text: '断开', color: HitaColors.error }]
      });
      if (choice.index !== 1 || generation !== this.generation || !this.alive) return;
    } catch (_) { return; }
    this.busy = true;
    this.errorText = '';
    try {
      await HomeworkService.disconnect(platform);
    } catch (error) {
      if (this.alive) this.errorText = homeworkMessage(HomeworkService.reason(error as Error), platform);
    } finally {
      if (this.alive) this.busy = false;
    }
  }

  @Builder
  private header() {
    ImmersiveHeader({ barHeight: HitaDesign.headerHeight, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
      Row({ space: HitaDesign.spaceSm }) {
        HeaderBackButton({ onBack: () => {
          if (this.platform) this.select('');
          else this.onClose();
        } })
        Text(this.platform ? platformName(this.platform) : '作业平台')
          .fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface).layoutWeight(1)
        if (!this.platform && this.boards.length > 0) {
          HeaderActionButton({ label: this.refreshing ? '刷新中' : '全部刷新', disabled: this.refreshing || this.busy,
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => this.onRefresh() })
        }
      }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    }
  }

  @Builder
  private platformRow(key: string) {
    Column({ space: HitaDesign.spaceSm }) {
      Row({ space: HitaDesign.spaceXs }) {
        Column({ space: HitaDesign.space2xs }) {
          Text(platformName(key)).fontSize(HitaDesign.section).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
          Text(this.status(key)).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          if (this.board(key)?.warning) {
            Text(homeworkMessage(this.board(key)?.warning ?? '', key)).fontSize(HitaDesign.caption).fontColor(HitaColors.error)
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (!this.board(key)) {
          HitaButton({ label: '连接', variant: HitaButtonVariant.SECONDARY, fitContent: true,
            buttonHeight: HitaDesign.compactControlHeight, disabled: this.busy, onTap: () => this.select(key) })
        }
      }.width('100%')
      if (this.board(key)) {
        Row({ space: HitaDesign.gap }) {
          HitaButton({ label: '断开', variant: HitaButtonVariant.NEUTRAL, disabled: this.busy || this.refreshing,
            buttonHeight: HitaDesign.controlHeight, onTap: () => { void this.disconnect(key); } }).layoutWeight(1)
          HitaButton({ label: '重新连接', variant: HitaButtonVariant.SECONDARY, disabled: this.busy || this.refreshing,
            buttonHeight: HitaDesign.controlHeight, onTap: () => this.select(key) }).layoutWeight(1)
        }.width('100%')
      }
    }.width('100%').padding(HitaDesign.inset).borderRadius(HitaDesign.cardRadius)
      .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
  }

  @Builder
  private geniusForm() {
    Column({ space: HitaDesign.gap }) {
      TextInput({ text: this.username, placeholder: 'GeniusTA 账号' })
        .onChange((value: string) => { this.username = value; }).enableAutoFill(false)
        .enabled(!this.busy).height(HitaDesign.buttonHeight).fontSize(HitaDesign.body)
        .fontColor(HitaColors.onSurface).backgroundColor(HitaColors.control).borderRadius(HitaDesign.fieldRadius)
      TextInput({ text: this.password, placeholder: '密码' })
        .type(InputType.Password).showPasswordIcon(false).enableAutoFill(false).copyOption(CopyOptions.None)
        .onChange((value: string) => { this.password = value; })
        .enabled(!this.busy).height(HitaDesign.buttonHeight).fontSize(HitaDesign.body)
        .fontColor(HitaColors.onSurface).backgroundColor(HitaColors.control).borderRadius(HitaDesign.fieldRadius)
      HitaButton({ label: this.busy ? '正在读取作业' : '登录并同步',
        disabled: this.busy || !this.username.trim() || !this.password, onTap: () => { void this.connect(); } })
    }.width('100%').padding(HitaDesign.inset).borderRadius(HitaDesign.cardRadius)
      .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
  }

  build() {
    Column() {
      if (this.origin) {
        HomeworkWebLogin({ platform: this.platform, origin: this.origin, busy: this.busy, errorText: this.errorText,
          onSession: (session: HomeworkAuth) => { void this.connect(session); },
          onBack: () => this.select(this.platform === 'grader' ? 'grader' : '')
        }).width('100%').height('100%')
      } else {
        this.header()
        Scroll() {
          Column({ space: HitaDesign.gap }) {
            if (this.platform === 'genius') {
              this.geniusForm()
            } else if (this.platform === 'grader') {
              Column() {
                HitaListRow({ showIcon: false, title: '校外网关', onTap: () => { this.origin = Grader.GATEWAY; } })
                HitaListRow({ showIcon: false, title: '校园网直连', divider: true, onTap: () => { this.origin = Grader.DIRECT; } })
              }.width('100%').borderRadius(HitaDesign.cardRadius)
                .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
            } else {
              ForEach(HOMEWORK_SOURCES, (key: string) => { this.platformRow(key) }, (key: string) => key)
            }
            if (this.errorText) {
              Text(this.errorText).fontSize(HitaDesign.caption).fontColor(HitaColors.error).width('100%')
            }
          }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
            .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.navBarInset + HitaDesign.spaceLg })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }
    }.width('100%').height('100%')
      .backgroundColor(CompatibleSheetMaterial.bodyColor($r('app.color.hita_page_f6f7fa')))
  }
}
