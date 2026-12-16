import { DEBUG } from 'BuildProfile';
import { webview } from '@kit.ArkWeb';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HitaButton } from '../common/components/HitaButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasSessionStore, EAS_SESSION_REVISION_KEY } from '../feature/eas/EasSessionStore';
import { CARD_LOGIN, CampusCardClient, CardBalance, portalCallback } from '../feature/portal/CampusCard';

@Entry
@Component
struct CampusCardPage {
  @StorageProp('hita_status_bar_vp') topInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') bottomInset: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('reset') revision: number = 0;
  @State phase: string = 'loading';
  @State card: CardBalance | undefined = undefined;
  @State errorText: string = '';
  @State privateLogin: boolean = false;
  private controller = new webview.WebviewController();
  private client = new CampusCardClient();
  private studentId: string = '';
  private generation: number = 0;

  aboutToAppear(): void {
    this.reset();
  }

  aboutToDisappear(): void {
    this.generation++;
    this.client = new CampusCardClient();
    this.card = undefined;
  }

  private async reset(): Promise<void> {
    const attempt = ++this.generation;
    this.phase = 'loading';
    this.card = undefined;
    this.client = new CampusCardClient();
    if (!DEBUG) {
      this.phase = 'blocked';
      return;
    }
    const session = await EasSessionStore.getInstance().loadPreferred();
    if (attempt !== this.generation) return;
    this.studentId = session && !session.demoMode && !session.loginExpired && session.hasShenzhenWebSession()
      ? session.stuId : '';
    this.controller = new webview.WebviewController();
    this.phase = 'login';
  }

  private handleNavigation(target: string): boolean {
    const ticket = portalCallback(target);
    if (!ticket) return false;
    if (this.phase === 'login') void this.refresh(ticket);
    return true;
  }

  private async refresh(ticket: string = ''): Promise<void> {
    const attempt = ++this.generation;
    const client = this.client;
    this.phase = 'loading';
    try {
      if (ticket) await client.login(ticket);
      if (attempt !== this.generation) return;
      const result = await client.balance(this.studentId);
      if (attempt !== this.generation) return;
      this.card = result;
      this.phase = 'ready';
    } catch (error) {
      if (attempt !== this.generation) return;
      this.errorText = (error as Error).message;
      this.phase = 'failed';
    }
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => this.getUIContext().getRouter().back() })
          Text(this.phase === 'login' ? '深圳综合信息门户' : '校园卡')
            .fontSize(HitaDesign.section).fontWeight(FontWeight.Bold)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          if (this.phase === 'ready') {
            HeaderActionButton({ label: '刷新', onTap: () => { void this.refresh(); } })
          }
        }
        .width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      if (this.phase === 'login') {
        Web({ src: CARD_LOGIN, controller: this.controller, incognitoMode: this.privateLogin })
          .width('100%').layoutWeight(1).javaScriptAccess(true).domStorageAccess(true)
          .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
            return request.isMainFrame() && this.handleNavigation(request.getRequestUrl());
          })
          .onPageBegin((event) => {
            if (event) this.handleNavigation(event.url);
          })
          .onPageEnd((event) => {
            if (event && this.phase === 'login') this.handleNavigation(event.url);
          })
          .onErrorReceive((event) => {
            if (this.phase === 'login' && event?.request.isMainFrame()) {
              this.errorText = '门户页面加载失败，请检查网络后重试';
              this.phase = 'failed';
            }
          })
      } else if (this.phase === 'ready' && this.card) {
        Column({ space: HitaDesign.spaceSm }) {
          Row() {
            Text('校园卡余额（元）').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
            Blank()
            Text(this.card.status).fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
          }.width('100%')
          Text('¥ ' + this.card.amount).fontSize(HitaDesign.display)
            .fontWeight(FontWeight.Bold).fontColor(HitaColors.onSurface)
          if (this.card.processedAt) {
            Text('入账时间  ' + this.card.processedAt).fontSize(HitaDesign.caption)
              .fontColor(HitaColors.onSurfaceVariant)
          }
        }
        .width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
        .alignItems(HorizontalAlign.Start).padding(HitaDesign.spaceLg)
        .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
        .margin({ top: HitaDesign.spaceMd })
      } else {
        Column({ space: HitaDesign.spaceMd }) {
          if (this.phase === 'loading') {
            LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
            Text('正在查询校园卡余额…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          } else if (this.phase === 'failed') {
            Text(this.errorText).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
            HitaButton({ label: '重新登录门户', fitContent: true, onTap: () => {
              this.privateLogin = true;
              void this.reset();
            } })
          } else {
            Text('校园卡仅在调试版开放').fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
          }
        }.layoutWeight(1).justifyContent(FlexAlign.Center)
      }
    }
    .width('100%').height('100%').backgroundColor($r('app.color.hita_page'))
    .padding({ top: this.topInset, bottom: this.bottomInset })
  }
}
