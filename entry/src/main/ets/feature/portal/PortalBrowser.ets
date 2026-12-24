/** Only module-owned browser visits can request a return to the module's first view. */
export class PortalBrowser {
  static readonly LIBRARY: string = 'pages/CampusLibraryPage';
  static readonly SHENZHEN_LIBRARY: string = 'pages/ShenzhenLibraryPage';
  static readonly CARD: string = 'pages/CampusCardPage';
  private home: string;
  private visit: string = '';

  constructor(home: string) {
    this.home = home;
  }

  static homeLabel(home: string): string {
    if (home === PortalBrowser.CARD) return '回到校园卡主页';
    if (home === PortalBrowser.LIBRARY || home === PortalBrowser.SHENZHEN_LIBRARY) return '回到图书馆主页';
    return '';
  }

  open(context: UIContext, title: string, url: string): void {
    this.visit = String(Date.now());
    context.getRouter().pushUrl({
      url: 'pages/WebBrowserPage',
      params: { title: title, url: url, portalHome: this.home, portalVisit: this.visit }
    });
  }

  takeHomeRequest(context: UIContext): boolean {
    if (!this.visit) return false;
    const params = context.getRouter().getParams() as Record<string, string>;
    const requested = params?.['portalHomeRequest'] === this.visit;
    // Router params can outlive the return transition, including later foreground events.
    this.visit = '';
    return requested;
  }
}
