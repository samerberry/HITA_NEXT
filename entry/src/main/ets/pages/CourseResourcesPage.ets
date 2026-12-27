import { common } from '@kit.AbilityKit';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaColors } from '../common/theme/HitaColors';
import { HitaDesign } from '../common/theme/HitaDesign';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { CourseCatalog, CourseResource } from '../feature/resources/CourseCatalog';
import { CourseCatalogService, PublicCourseIndex } from '../feature/resources/CourseCatalogService';
import { CourseResourceMatch, CourseResourceTarget } from '../feature/resources/CourseResourceMatch';
import { CourseResourceStore } from '../feature/resources/CourseResourceStore';
import { CourseModeSegment } from '../feature/timetable/views/CourseModeSegment';

@Entry
@Component
struct CourseResourcesPage {
  @StorageProp('hita_status_bar_vp') statusBarInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') bottomInset: number = NAV_BAR_INSET_FALLBACK;
  @State private standalone: boolean = false;
  @State private course: CourseResourceTarget = new CourseResourceTarget();
  @State private linked: CourseResource[] = [];
  @State private results: CourseResource[] = [];
  @State private tab: number = 0;
  @State private query: string = '';
  @State private pending: number = 0;
  @State private saving: boolean = false;
  @State private warning: string = '';
  @State private error: string = '';
  @State private limit: number = 24;
  @State private collapsed: number = 0;
  private expanded: boolean = false;
  private catalog: Map<string, CourseResource[]> = new Map<string, CourseResource[]>();
  private stale: string[] = [];
  private version: number = 0;
  private typing: number = -1;
  private disposed: boolean = false;
  private list: Scroller = new Scroller();

  aboutToAppear(): void {
    void this.start(false);
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.version++;
    clearTimeout(this.typing);
  }

  private context(): common.Context {
    return this.getUIContext().getHostContext() as common.Context;
  }

  private async start(refresh: boolean): Promise<void> {
    if (this.pending || this.saving) return;
    const version = ++this.version;
    this.warning = '';
    this.error = '';
    this.stale = [];
    this.pending = CourseResourceMatch.SOURCES.length;
    try {
      const params = this.getUIContext().getRouter().getParams() as Record<string, string>;
      this.standalone = params.mode === 'search';
      const context = this.context();
      if (!this.standalone) {
        const course = await CourseResourceStore.target(context, params.timetableId, params.subjectId, params.name);
        const linked = await CourseResourceStore.read(context, course);
        if (this.version !== version) return;
        this.course = course;
        this.linked = linked;
      }
      this.search();
      for (const source of CourseResourceMatch.SOURCES) {
        void this.loadSource(source, context.cacheDir, refresh, version);
      }
    } catch (_) {
      if (this.version !== version) return;
      this.pending = 0;
      this.error = this.standalone ? '暂时无法读取资料目录，请刷新重试' : '未能读取课程，请重新打开课程详情';
    }
  }

  private async loadSource(source: string, directory: string, refresh: boolean, version: number): Promise<void> {
    try {
      const index: PublicCourseIndex = await CourseCatalogService.load(source, directory, refresh);
      if (this.version !== version) return;
      this.catalog.set(source, index.items);
      if (!index.savedAt) this.stale.push(source);
    } catch (_) {
      if (this.version !== version) return;
      this.stale.push(source);
    }
    this.pending--;
    this.warning = this.stale.length ? this.stale.join('、') + ' 目录暂时无法更新' : '';
    this.search();
  }

  private browseCatalog(source: string): CourseResource[] {
    if (source) return this.catalog.get(source) ?? [];
    // 各来源交替展示，首屏不会被单个目录占满，顺序也不依赖网络返回先后。
    const groups = CourseResourceMatch.SOURCES.map((name: string): CourseResource[] => this.catalog.get(name) ?? []);
    const longest = groups.reduce((count: number, items: CourseResource[]) => Math.max(count, items.length), 0);
    const all: CourseResource[] = [];
    for (let i = 0; i < longest; i++) {
      for (const items of groups) {
        if (i < items.length) all.push(items[i]);
      }
    }
    return all;
  }

  private search(): void {
    const source = CourseResourceMatch.SOURCES[this.tab - 1] ?? '';
    let matches: CourseResource[];
    if (this.standalone && !this.query.trim()) {
      matches = this.browseCatalog(source);
    } else {
      const all: CourseResource[] = [];
      for (const items of this.catalog.values()) {
        items.forEach((item: CourseResource) => all.push(item));
      }
      matches = CourseResourceMatch.search(all, this.course, this.query, source, this.linked);
    }
    const typed = CourseResourceMatch.normalize(this.query);
    const byCode = !!typed && matches.some((item: CourseResource) => CourseResourceMatch.normalize(item.code) === typed);
    this.results = this.expanded || byCode ? matches : CourseResourceMatch.distinct(matches, this.linked);
    this.collapsed = matches.length - this.results.length;
  }

  private filter(): void {
    clearTimeout(this.typing);
    this.limit = 24;
    this.expanded = false;
    this.search();
    this.list.scrollEdge(Edge.Top);
  }

  private toast(message: string): void {
    if (this.disposed) return;
    try { this.getUIContext().getPromptAction().showToast({ message: message }); } catch (_) {}
  }

  private async toggle(item: CourseResource, linked: boolean): Promise<void> {
    if (this.saving || this.disposed) return;
    this.saving = true;
    try {
      const updated = await CourseResourceStore.update(this.context(), this.course, item, !linked);
      if (this.disposed) return;
      this.linked = updated;
      this.search();
      this.toast(linked ? '已解除关联' : '已关联到这门课');
    } catch (_) {
      this.toast('保存失败，请重新打开课程详情后重试');
    } finally {
      if (!this.disposed) this.saving = false;
    }
  }

  private open(item: CourseResource): void {
    if (!CourseCatalog.valid(item)) return;
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/WebBrowserPage', params: { title: item.name, url: item.url }
    }).catch(() => this.toast('暂时无法打开资料'));
  }

  @Builder
  private itemView(item: CourseResource, linked: boolean) {
    Row({ space: HitaDesign.spaceSm }) {
      Column({ space: HitaDesign.space2xs }) {
        Row({ space: HitaDesign.spaceXs }) {
          Text(item.name).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(HitaDesign.iconXs)
            .fontColor([HitaColors.onSurfaceVariant]).flexShrink(0)
        }
        Text(item.source + (item.code ? ' · ' + item.code : ''))
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (item.detail) {
          Text(item.detail).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      .constraintSize({ minHeight: HitaDesign.minTouchTarget }).justifyContent(FlexAlign.Center)
      .accessibilityGroup(true).accessibilityText('打开' + item.source + '的' + item.name)
      .onClick(() => this.open(item))
      if (this.course.key) {
        HitaButton({ label: linked ? '解除关联' : '关联', fitContent: true,
          buttonHeight: HitaDesign.controlHeight, disabled: this.saving,
          variant: linked ? HitaButtonVariant.NEUTRAL : HitaButtonVariant.SECONDARY,
          onTap: () => { void this.toggle(item, linked); } })
      }
    }.width('100%').padding(HitaDesign.inset)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private controls() {
    Column({ space: HitaDesign.spaceSm }) {
      if (this.course.name) {
        Text(this.course.name + (this.course.code ? ' · ' + this.course.code : ''))
          .fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
          .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Search({ value: this.query, placeholder: '搜索课程名称或课号' })
        .width('100%').height(HitaDesign.minTouchTarget)
        .backgroundColor($r('app.color.hita_surface')).fontColor(HitaColors.onSurface)
        .onChange((value: string) => {
          this.query = value;
          clearTimeout(this.typing);
          this.typing = setTimeout(() => this.filter(), 180);
        })
        .onSubmit(() => this.filter())
      CourseModeSegment({ labels: ['全部', 'HOA', 'HITCS', '薪火'], selectedIndex: this.tab,
        onSelect: (index: number) => { this.tab = index; this.filter(); } })
    }.width('100%')
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => this.getUIContext().getRouter().back() })
          Text('课程资料').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          HeaderActionButton({ label: '刷新', disabled: !!this.pending || this.saving,
            onTap: () => { void this.start(true); } })
        }.width('100%').height(HitaDesign.headerHeight)
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Column({ space: HitaDesign.gap }) {
        this.controls()
        List({ space: HitaDesign.spaceXs, scroller: this.list }) {
          if (this.linked.length) {
            ListItem() {
              Text('已关联').fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium)
                .fontColor(HitaColors.primary)
            }
            ForEach(this.linked, (item: CourseResource) => {
              ListItem() { this.itemView(item, true) }
            }, (item: CourseResource) => 'link:' + item.url)
          }
          if (this.results.length) {
            ListItem() {
              Text(this.query.trim() ? '搜索结果' : (this.standalone ? '资料目录' : '相关资料')).fontSize(HitaDesign.caption)
                .fontColor(HitaColors.onSurfaceVariant)
            }
            ForEach(this.results.slice(0, this.limit), (item: CourseResource) => {
              ListItem() { this.itemView(item, false) }
            }, (item: CourseResource) => item.url + item.name + item.detail)
            if (this.limit < this.results.length) {
              ListItem() {
                HitaButton({ label: '显示更多', variant: HitaButtonVariant.NEUTRAL,
                  onTap: () => { this.limit += 24; } })
              }
            }
          } else if (!this.pending && !this.error && this.catalog.size && !this.collapsed &&
            (!this.tab || this.catalog.has(CourseResourceMatch.SOURCES[this.tab - 1])) && (this.query.trim() || !this.linked.length)) {
            ListItem() {
              Text('没有匹配的资料，试试其他课程名或课号').fontSize(HitaDesign.caption)
                .fontColor(HitaColors.onSurfaceVariant).width('100%').textAlign(TextAlign.Center)
                .padding(HitaDesign.spaceLg)
            }
          }
          if (this.collapsed && this.limit >= this.results.length) {
            ListItem() {
              HitaButton({ label: '展开其他 ' + this.collapsed + ' 个课号', variant: HitaButtonVariant.NEUTRAL,
                onTap: () => { this.expanded = true; this.search(); } })
            }
          }
          if (this.pending) {
            ListItem() {
              Row({ space: HitaDesign.spaceXs }) {
                LoadingProgress().width(HitaDesign.iconMd).height(HitaDesign.iconMd).color(HitaColors.primary)
                Text('正在更新资料目录…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              }.width('100%').justifyContent(FlexAlign.Center).padding(HitaDesign.inset)
            }
          }
          if (this.error || this.warning) {
            ListItem() {
              Text(this.error || this.warning).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                .width('100%').textAlign(TextAlign.Center).padding(HitaDesign.inset)
            }
          }
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.bottomInset })
      .layoutWeight(1)
    }.width('100%').height('100%').padding({ top: this.statusBarInset })
    .backgroundColor($r('app.color.hita_surface_soft'))
  }
}
