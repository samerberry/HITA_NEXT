import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaListRow, HitaRowAccessory } from '../common/components/HitaListRow';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasCampus } from '../feature/eas/EasSession';
import { CampusDirectory, CONTACT_CAMPUSES, CONTACT_CATEGORIES, ContactCategory, ContactDepartment,
  ContactEntry, ContactHotline, DirectorySource, contactCampusIndex, entryHeading, entryNote } from '../feature/contacts/CampusDirectory';
import { ContactResults, searchContacts } from '../feature/contacts/ContactSearch';

const PAGE_SIZE: number = 12;

@Entry
@Component
struct CampusContactsPage {
  @StorageProp('hita_status_bar_vp') private top: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') private bottom: number = NAV_BAR_INSET_FALLBACK;
  private campus: string = '';
  @State private directory: CampusDirectory | undefined = undefined;
  @State private query: string = '';
  @State private matches: ContactResults = new ContactResults();
  @State private failed: boolean = false;
  @State private category: string = '';
  @State private limit: number = PAGE_SIZE;
  @State private wide: boolean = false;
  @State private scenarioColumns: number = 3;
  private generation: number = 0;
  private scroll: Scroller = new Scroller();
  private offices: Map<string, string> = new Map<string, string>();

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as Record<string, EasCampus>;
    this.campus = CONTACT_CAMPUSES[contactCampusIndex(params?.['campus'])];
    void this.loadDirectory();
  }

  aboutToDisappear(): void {
    this.generation++;
  }

  private async loadDirectory(): Promise<void> {
    const generation = ++this.generation;
    this.directory = undefined;
    this.matches = new ContactResults();
    this.category = '';
    this.failed = false;
    try {
      const data = await DirectorySource.read(this.getUIContext(), this.campus);
      if (generation !== this.generation) return;
      this.offices.clear();
      for (const dept of data.departments) {
        for (const item of dept.entries) this.offices.set(item.id, dept.shortName);
      }
      this.directory = data;
      this.filter(this.query);
    } catch (_) {
      if (generation === this.generation) this.failed = true;
    }
  }

  private filter(value: string): void {
    this.query = value;
    this.limit = PAGE_SIZE;
    if (this.directory) this.matches = searchContacts(this.directory, value);
    this.scroll.scrollEdge(Edge.Top);
  }

  private open(id: string = ''): void {
    if (!this.directory) return;
    this.getUIContext().getFocusController().clearFocus();
    DirectorySource.open(this.getUIContext(), this.directory.campus, id);
  }

  @Builder
  private section(title: string) {
    Text(title)
      .fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurfaceVariant)
      .width('100%').padding({ left: HitaDesign.space2xs, bottom: HitaDesign.spaceXs, top: HitaDesign.inset })
  }

  @Builder
  private departmentRows(departments: ContactDepartment[]) {
    Column() {
      ForEach(departments, (dept: ContactDepartment, index: number) => {
        HitaListRow({ showIcon: false, title: dept.shortName, subtitle: dept.summary, divider: index > 0,
          onTap: () => this.open(dept.id) })
      }, (dept: ContactDepartment, index: number) => dept.id + ':' + index)
    }
    .width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private categories() {
    this.section('按部门查找')
    Column() {
      ForEach(CONTACT_CATEGORIES, (group: ContactCategory, index: number) => {
        HitaListRow({ showIcon: false, title: group.title, divider: index > 0,
          accessory: HitaRowAccessory.DISCLOSURE, expanded: this.category === group.key,
          onTap: () => { this.category = this.category === group.key ? '' : group.key; } })
        if (this.category === group.key && this.directory) {
          Column() {
            this.departmentRows(this.directory.departments.filter(item => item.category === group.key))
          }
          .width('100%').padding({ left: HitaDesign.inset, bottom: HitaDesign.spaceXs })
        }
      }, (group: ContactCategory) => group.key)
    }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private hotlines() {
    if (this.matches.hotlines.length) {
      this.section('常用电话')
      Column() {
        ForEach(this.matches.hotlines, (line: ContactHotline, index: number) => {
          HitaListRow({ showIcon: false, title: line.title, subtitle: line.phone, divider: index > 0,
            onTap: () => this.open(line.id) })
        }, (line: ContactHotline, index: number) => line.id + ':' + index)
      }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }
  }

  @Builder
  private browse() {
    GridRow({ columns: this.wide ? 2 : 1, gutter: { x: HitaDesign.spaceMd, y: 0 } }) {
      GridCol({ span: 1 }) {
        Column() {
          this.section('常用事项')
          GridRow({ columns: this.scenarioColumns, gutter: HitaDesign.spaceXs }) {
            ForEach(this.directory?.quickScenarios ?? [], (term: string) => {
              GridCol({ span: 1 }) {
                HitaButton({ label: term, compactInsets: true, variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.minTouchTarget,
                  onTap: () => {
                    this.getUIContext().getFocusController().clearFocus();
                    this.filter(term);
                  } })
              }
            }, (term: string) => term)
          }.width('100%').onAreaChange((_old: Area, area: Area) => {
            // Allow room for six characters, side insets and the two gaps between buttons.
            const ui = this.getUIContext();
            const minWidth = ui.px2vp(ui.fp2px(HitaDesign.caption * 6)) + 2 * HitaDesign.spaceXs;
            this.scenarioColumns = Number(area.width) >= 3 * minWidth + 2 * HitaDesign.spaceXs ? 3 : 2;
          })
          this.hotlines()
        }.width('100%')
      }
      GridCol({ span: 1 }) {
        Column() {
          this.categories()
        }.width('100%')
      }
    }.width('100%').alignItems(ItemAlign.Start)
  }

  @Builder
  private results() {
    this.hotlines()
    if (this.matches.entries.length) {
      this.section('经办人与服务窗口')
      Column() {
        ForEach(this.matches.entries.slice(0, this.limit), (item: ContactEntry, index: number) => {
          HitaListRow({ showIcon: false, title: entryHeading(item), subtitle: entryNote(item, this.offices.get(item.id)),
            detail: item.duties, divider: index > 0, onTap: () => this.open(item.id) })
        }, (item: ContactEntry, index: number) => item.id + ':' + index)
        if (this.limit < this.matches.entries.length) {
          HitaButton({ label: '显示更多', variant: HitaButtonVariant.SECONDARY, fitContent: true,
            buttonHeight: HitaDesign.controlHeight, onTap: () => { this.limit += PAGE_SIZE; } })
            .margin({ top: HitaDesign.spaceXs, bottom: HitaDesign.spaceSm })
        }
      }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }
    if (this.matches.departments.length) {
      this.section('相关部门')
      this.departmentRows(this.matches.departments)
    }
    if (!this.matches.hotlines.length && !this.matches.entries.length && !this.matches.departments.length) {
      Text('该校区暂无匹配结果').fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
        .margin({ top: HitaDesign.spaceXl })
    }
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => this.getUIContext().getRouter().back() })
          Text('办事查').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          HeaderActionButton({ label: '校区总机', disabled: !this.directory, onTap: () => this.open() })
        }.width('100%').height(HitaDesign.headerHeight)
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Column() {
        Search({ value: this.query, placeholder: '搜索事项、部门、姓名或电话' })
          .height(HitaDesign.minTouchTarget).width('100%')
          .backgroundColor($r('app.color.hita_surface')).fontColor(HitaColors.onSurface)
          .onChange((value: string) => this.filter(value))
          .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
      }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      Scroll(this.scroll) {
        Column() {
          if (this.failed) {
            HitaButton({ label: '重新加载通讯录', fitContent: true, onTap: () => { void this.loadDirectory(); } })
              .margin({ top: HitaDesign.spaceLg })
          } else if (!this.directory) {
            LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).margin({ top: HitaDesign.spaceLg })
          } else if (this.query.trim()) {
            this.results()
          } else {
            this.browse()
            Text('资料更新于 ' + this.directory.updatedAt).fontSize(HitaDesign.caption)
              .fontColor(HitaColors.onSurfaceVariant).margin({ top: HitaDesign.spaceMd })
          }
        }.width('100%').constraintSize({ maxWidth: this.wide && !this.query.trim() ?
          HitaDesign.tabletContentMaxWidth : HitaDesign.contentMaxWidth })
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.bottom + HitaDesign.spaceLg })
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto)
    }
    .width('100%').height('100%').padding({ top: this.top })
    .backgroundColor($r('app.color.hita_page'))
    .onAreaChange((_old: Area, area: Area) => { this.wide = Number(area.width) >= HitaDesign.tabletTwoColumnWidth; })
  }
}
