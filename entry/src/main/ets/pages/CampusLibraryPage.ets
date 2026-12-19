import { LibraryBanner, LibraryShortcut } from '../feature/portal/LibraryVisuals';
import { HeaderFadeMask } from '../common/components/HeaderFadeMask';
import { HeaderFade } from '../common/theme/HeaderFade';
import { LibraryCampusSwitch } from '../feature/portal/LibraryCampusSwitch';
import { DEBUG } from 'BuildProfile';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaListRow } from '../common/components/HitaListRow';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { CourseModeSegment } from '../feature/timetable/views/CourseModeSegment';
import { EasCampus } from '../feature/eas/EasSession';
import { CampusPortal, CampusPortalGroup } from '../feature/portal/CampusPortal';
import { hoursFromPage, libraryHtml, LibraryLine, noticesFromPage, searchUrl } from '../feature/portal/LibraryInfo';

@Entry
@Component
struct CampusLibraryPage {
  @StorageProp('hita_status_bar_vp') topInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') bottomInset: number = NAV_BAR_INSET_FALLBACK;
  @State tab: number = 0;
  @State keyword: string = '';
  @State hours: LibraryLine[] = [];
  @State notices: LibraryLine[] = [];
  @State loadingHours: boolean = true;
  @State loadingNews: boolean = true;
  private pageScroller: Scroller = new Scroller();
  @State fadeOpacity: number = 0;
  private weihai: boolean = false;
  private groups: CampusPortalGroup[] = [];
  private library: CampusPortal = CampusPortal.benbuLibrary;
  private newsUrl: string = '';
  private generation: number = 0;

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as Record<string, string>;
    this.weihai = params?.['campus'] === EasCampus.WEIHAI;
    this.groups = this.weihai ? CampusPortal.weihaiLibraryGroups() : CampusPortal.benbuLibraryGroups();
    this.library = this.weihai ? CampusPortal.weihaiLibrary : CampusPortal.benbuLibrary;
    this.newsUrl = this.library.url + (this.weihai ? 'tzxx/list.htm' : '14793/list.htm');
    this.refresh();
  }

  aboutToDisappear(): void {
    this.generation++;
  }

  private refresh(): void {
    if (!DEBUG) return;
    const token = ++this.generation;
    this.loadingHours = true;
    this.loadingNews = true;
    void this.load(true, token);
    void this.load(false, token);
  }

  private async load(schedule: boolean, token: number): Promise<void> {
    let rows: LibraryLine[] = [];
    try {
      const html = await libraryHtml(schedule ? this.groups[1].portals[1].url : this.newsUrl);
      rows = schedule ? hoursFromPage(html, this.weihai) : noticesFromPage(html, this.library.url, this.weihai);
    } catch (_) {
      // The official page stays available if the site changes its markup.
    }
    if (token !== this.generation) return;
    if (schedule) {
      this.hours = rows;
      this.loadingHours = false;
    } else {
      this.notices = rows;
      this.loadingNews = false;
    }
  }

  private open(title: string, url: string): void {
    this.getUIContext().getRouter().pushUrl({ url: 'pages/WebBrowserPage', params: { title: title, url: url } });
  }

  private search(): void {
    if (this.keyword.trim()) {
      this.open('馆藏检索', searchUrl(this.groups[0].portals[0].url, this.weihai, this.keyword));
    }
  }

  @Builder
  summary() {
    Column({ space: HitaDesign.spaceXs }) {
      Row() {
        Text(this.weihai ? '开馆时间' : '自习区开放时间 · 春秋学期').fontSize(HitaDesign.section)
          .fontWeight(FontWeight.Bold).fontColor(HitaColors.onSurface)
        Blank()
        if (this.tab !== 1) {
          HeaderActionButton({ label: '详情', onTap: () => { this.tab = 1; this.pageScroller.scrollEdge(Edge.Top); } })
        }
      }.width('100%')
      if (this.loadingHours || !this.hours.length) {
        Text(this.loadingHours ? '正在读取开放时间…' : '暂未获取开放时间，请查看官网')
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      } else {
        ForEach(this.hours.slice(0, this.weihai ? 1 : 2), (row: LibraryLine) => {
          if (!this.weihai) {
            Text(row.title).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          }
          Text(row.detail).fontSize(HitaDesign.section).fontWeight(FontWeight.Medium).fontColor(HitaColors.primary)
        }, (row: LibraryLine) => row.title + row.detail)
      }
      Text('临时调整以馆方通知为准').fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
    }.width('100%').alignItems(HorizontalAlign.Start).padding(HitaDesign.inset)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
  }

  @Builder
  links(items: CampusPortal[]) {
    Column() {
      ForEach(items, (item: CampusPortal, index: number) => {
        HitaListRow({ title: item.title, symbol: item.icon, divider: index > 0,
          onTap: () => this.open(item.title, item.url) })
      }, (item: CampusPortal) => item.url)
    }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  shortcut(label: string, icon: Resource, item: CampusPortal) {
    GridCol({ span: 1 }) {
      LibraryShortcut({ label: label, icon: icon, onTap: () => this.open(item.title, item.url) })
    }
  }

  @Builder
  services() {
    LibraryBanner({ photo: this.weihai ? $r('app.media.library_weihai') : $r('app.media.library_benbu'),
      title: this.library.title, subtitle: this.weihai ? 'HIT WEIHAI LIBRARY' : 'HIT LIBRARY · HARBIN',
      detail: '访问图书馆官网', showLink: true, onTap: () => this.open(this.library.title, this.library.url) })
    Row({ space: HitaDesign.spaceXs }) {
      TextInput({ text: this.keyword, placeholder: '书名、作者或 ISBN' }).layoutWeight(1)
        .backgroundColor($r('app.color.hita_surface')).fontColor(HitaColors.onSurface)
        .enterKeyType(EnterKeyType.Search).maxLength(100).onChange(value => { this.keyword = value; })
        .onSubmit(() => this.search())
      HitaButton({ label: '检索', fitContent: true, disabled: !this.keyword.trim(), onTap: () => this.search() })
    }.width('100%')
    GridRow({ columns: 3, gutter: HitaDesign.spaceXs }) {
      this.shortcut('我的借阅', $r('sys.symbol.book'), this.groups[0].portals[1])
      this.shortcut(this.weihai ? '座位预约' : '座位与空间', $r('sys.symbol.calendar'), this.groups[0].portals[2])
      if (this.weihai) {
        this.shortcut('研讨间', $r('sys.symbol.square_grid_2x2'), this.groups[0].portals[3])
      } else {
        this.shortcut('数据库', $r('sys.symbol.square_grid_2x2'), this.groups[1].portals[5])
      }
    }.width('100%')
    Text(this.weihai ? '检索、借阅和预约建议连接威海校园网' : '座位与空间预约需连接校内网络')
      .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
    Text('入馆指南').fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
    this.links(this.groups[1].portals.slice(2, this.weihai ? 6 : 5))
  }

  @Builder
  details(schedule: boolean) {
    if (schedule ? this.loadingHours : this.loadingNews) {
      LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
    } else if (!(schedule ? this.hours.length : this.notices.length)) {
      Text('内容加载失败，可刷新或查看官网').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
    } else if (schedule) {
      ForEach(this.hours, (row: LibraryLine) => {
        Column({ space: HitaDesign.spaceXs }) {
          Text(row.title).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
          Text(row.detail).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }.alignItems(HorizontalAlign.Start).width('100%').padding(HitaDesign.inset)
        .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
      }, (row: LibraryLine) => row.title + row.detail)
      Text(this.weihai ? '临时调整以馆方通知为准' : '适用于春秋学期，寒暑假开放安排另行通知')
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
    } else {
      Column() {
        ForEach(this.notices, (row: LibraryLine, index: number) => {
          HitaListRow({ symbol: $r('sys.symbol.doc_plaintext'), title: row.title, subtitle: row.detail,
            divider: index > 0, onTap: () => this.open(row.title, row.url) })
        }, (row: LibraryLine) => row.url + row.title)
      }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }
    HitaButton({ label: schedule ? '查看官网开放时间' : '查看全部公告', variant: HitaButtonVariant.SECONDARY,
      onTap: () => this.open(schedule ? '开放时间' : '馆内公告', schedule ? this.groups[1].portals[1].url : this.newsUrl) })
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (DEBUG) {
        Scroll(this.pageScroller) {
          Column({ space: HitaDesign.spaceSm }) {
            this.summary()
            CourseModeSegment({ labels: ['服务', '开放时间', '公告'], selectedIndex: this.tab,
              onSelect: (index: number) => { this.tab = index; } })
            if (this.tab === 0) {
              this.services()
            } else {
              LibraryBanner({ photo: this.weihai ? $r('app.media.library_weihai') : $r('app.media.library_benbu'),
                title: this.tab === 1 ? '开放时间' : '馆内公告',
                subtitle: this.tab === 1 ? 'OPENING HOURS' : 'LIBRARY NEWS',
                detail: this.library.title })
              this.details(this.tab === 1)
            }
          }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
          .padding({ top: HitaDesign.headerHeight + HitaDesign.inset, left: HitaDesign.inset,
            right: HitaDesign.inset, bottom: HitaDesign.inset + this.bottomInset })
        }.width('100%').height('100%').align(Alignment.Top)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .onDidScroll(() => {
          this.fadeOpacity = HeaderFade.opacity(this.pageScroller.currentOffset().yOffset);
        })
        HeaderFadeMask({ maskOpacity: this.fadeOpacity, headerHeight: HitaDesign.headerHeight })
      }
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => this.getUIContext().getRouter().back() })
          Text(this.library.title).fontSize(HitaDesign.section).fontWeight(FontWeight.Bold)
            .fontColor(HitaColors.onSurface).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          LibraryCampusSwitch({ campus: this.weihai ? EasCampus.WEIHAI : EasCampus.BENBU })
          HeaderActionButton({ label: '刷新', onTap: () => this.refresh() })
        }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.hita_page'))
    .padding({ top: this.topInset })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }
}
