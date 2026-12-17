import { DEBUG } from 'BuildProfile';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HeaderFadeMask } from '../common/components/HeaderFadeMask';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaListRow } from '../common/components/HitaListRow';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HeaderFade } from '../common/theme/HeaderFade';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasCampus } from '../feature/eas/EasSession';
import { CourseModeSegment } from '../feature/timetable/views/CourseModeSegment';
import { Booking, BOOKING_SITE, canReserve, Companion, validGroup, libraryDate, LibraryStats, LIBRARY_SITE, Pod,
  ShenzhenLibrary } from '../feature/portal/ShenzhenLibrary';

@Entry
@Component
struct ShenzhenLibraryPage {
  @StorageProp('hita_status_bar_vp') topInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') bottomInset: number = NAV_BAR_INSET_FALLBACK;
  private pageScroller: Scroller = new Scroller();
  @State fadeOpacity: number = 0;
  @State stats: LibraryStats | undefined = undefined;
  @State loading: boolean = false;
  @State stale: boolean = false;
  @State tab: number = 0;
  @State dayOffset: number = 0;
  @State day: string = libraryDate(0);
  @State pods: Pod[] = [];
  @State bookings: Booking[] = [];
  @State busy: boolean = false;
  @State sending: boolean = false;
  @State failed: boolean = false;
  @State selected: number = -1;
  @State start: string = '';
  @State end: string = '';
  @State phone: string = '';
  @State contacts: Companion[] = [];
  @State guests: number[] = [];
  @State loadingContacts: boolean = false;
  @State contactError: boolean = false;
  private revision: number = 0;
  private active: boolean = false;

  onPageShow(): void {
    this.active = true;
    if (!DEBUG) return;
    if (!this.stats || Date.now() - this.stats.updated >= 180000) void this.refreshStats();
    if (this.tab > 0) void this.reload();
  }

  onPageHide(): void {
    this.active = false;
    this.revision++;
    this.contacts = [];
    this.guests = [];
    this.phone = '';
    this.bookings = [];
    this.pods = [];
  }

  private async refreshStats(): Promise<void> {
    if (this.loading) return;
    this.loading = true;
    try {
      this.stats = await ShenzhenLibrary.stats();
      this.stale = false;
    } catch (_) {
      this.stale = true;
    } finally {
      this.loading = false;
    }
  }

  private async reload(): Promise<void> {
    const revision = ++this.revision;
    this.day = libraryDate(this.dayOffset);
    this.selected = -1;
    this.contacts = [];
    this.guests = [];
    this.phone = '';
    this.failed = false;
    this.pods = [];
    this.bookings = [];
    this.busy = this.tab !== 0;
    try {
      if (this.tab === 1) {
        const pods = await ShenzhenLibrary.pods(this.day);
        if (revision === this.revision) this.pods = pods;
      } else if (this.tab === 2) {
        const records = await ShenzhenLibrary.history();
        if (revision === this.revision) this.bookings = records;
      }
    } catch (_) {
      if (revision === this.revision) this.failed = true;
    } finally {
      if (revision === this.revision) this.busy = false;
    }
  }

  private open(title: string, path: string): void {
    this.getUIContext().getRouter().pushUrl({ url: 'pages/WebBrowserPage', params: { title: title, url: path } });
  }

  private async choose(pod: Pod): Promise<void> {
    const revision = ++this.revision;
    this.selected = pod.id;
    this.start = '';
    this.end = '';
    this.phone = '';
    this.contacts = [];
    this.guests = [];
    this.contactError = false;
    if (pod.spaceTypeId === 41) return;
    this.loadingContacts = true;
    try {
      const people = await ShenzhenLibrary.companions();
      if (revision === this.revision) this.contacts = people;
    } catch (_) {
      if (revision === this.revision) this.contactError = true;
    } finally {
      if (revision === this.revision) this.loadingContacts = false;
    }
  }

  private pick(begin: boolean): void {
    this.getUIContext().showTimePickerDialog({
      useMilitaryTime: true,
      onAccept: (time: TimePickerResult) => {
        const text = String(time.hour).padStart(2, '0') + ':' + String(time.minute).padStart(2, '0');
        if (begin) this.start = text;
        else this.end = text;
      }
    });
  }

  private confirm(label: string, message: string, operation: () => Promise<void>): void {
    const revision = this.revision;
    this.getUIContext().showAlertDialog({
      title: label + '？', message: message,
      primaryButton: { value: '返回', action: () => {} },
      secondaryButton: { value: label, action: () => {
        if (revision === this.revision && !this.sending) void this.submit(operation);
      } }
    });
  }

  private async submit(operation: () => Promise<void>): Promise<void> {
    this.sending = true;
    let message = '操作成功';
    try {
      await operation();
    } catch (_) {
      message = '未确认操作结果，请先核对预约记录';
    } finally {
      this.sending = false;
    }
    if (!this.active) return;
    this.getUIContext().getPromptAction().showToast({ message: message });
    this.tab = 2;
    void this.reload();
    void this.refreshStats();
  }

  @Builder
  metric(name: string, value: string) {
    Column({ space: HitaDesign.space2xs }) {
      Text(name).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Text(value).fontSize(HitaDesign.title).fontWeight(FontWeight.Bold).fontColor(HitaColors.onSurface)
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  overview() {
    Column({ space: HitaDesign.spaceSm }) {
      Row() {
        Text('静音仓空闲').fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
        Blank()
        if (this.loading) {
          LoadingProgress().width(HitaDesign.iconMd).height(HitaDesign.iconMd).color(HitaColors.primary)
        } else if (this.stats) {
          Text('更新于 ' + new Date(this.stats.updated).toTimeString().slice(0, 5))
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }
      }.width('100%')
      if (this.stats) {
        Text(this.stats.free + ' / ' + (this.stats.free + this.stats.occupied))
          .fontSize(HitaDesign.display).fontColor(HitaColors.primary).fontWeight(FontWeight.Bold)
        Progress({ value: this.stats.free, total: Math.max(1, this.stats.free + this.stats.occupied),
          type: ProgressType.Linear }).color(HitaColors.primary).width('100%')
        Row() {
          this.metric('当前在馆人数', String(this.stats.current))
          this.metric('今日入馆人次', String(this.stats.visitors))
        }.width('100%')
      }
      if (this.stale) {
        Text(this.stats ? '刷新失败，显示上次数据' : '暂时无法获取馆内数据，请稍后刷新')
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(HitaDesign.inset)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
  }

  @Builder
  services() {
    Column() {
      Row({ space: HitaDesign.spaceXs }) {
        this.discoveryTile('电子期刊', $r('sys.symbol.doc_text'),
          'https://utsz.resourcemap.com.cn/resourceList?datatype=%7B%22id%22%3A1%2C%22paramsKey%22%3A%22datatype%22%2C%22tipName%22%3A%22%22%7D&locale=zh_CN', '电子期刊')
        this.discoveryTile('数据库', $r('sys.symbol.square_grid_2x2'),
          'https://utszdb.resourcemap.com.cn/databaseNavigationAdaption?locale=zh_CN', '数据库导航')
        this.discoveryTile('学术资源', $r('sys.symbol.magnifyingglass'),
          'https://utsz.resourcemap.com.cn/home?locale=zh_CN', '学术资源地图')
      }.width('100%')
      HitaListRow({ title: '空间预约', subtitle: '预约静音仓，查看可用时段', symbol: $r('sys.symbol.calendar'),
        onTap: () => { this.tab = 1; void this.reload(); } })
      HitaListRow({ title: '我的借阅', subtitle: '查看借阅记录与到期信息', symbol: $r('sys.symbol.book'), divider: true,
        onTap: () => this.open('我的借阅', LIBRARY_SITE + 'member/myBorrow/index.html') })
      HitaListRow({ title: '智慧墙', subtitle: '馆内实时动态与空间信息', symbol: $r('sys.symbol.clock'), divider: true,
        onTap: () => this.open('智慧墙', LIBRARY_SITE + 'smart-wall-js#/') })
      HitaListRow({ title: '图书馆官网', subtitle: '指南、活动与更多馆藏资源', symbol: $r('sys.symbol.link'), divider: true,
        onTap: () => this.open('深圳大学城图书馆', LIBRARY_SITE) })
    }.width('100%')
  }

  @Builder
  discoveryTile(label: string, symbol: Resource, url: string, title: string) {
    Column({ space: HitaDesign.spaceXs }) {
      Stack() {
        SymbolGlyph(symbol).fontSize(HitaDesign.iconMd).fontColor([$r('app.color.library_accent')]);
      }
      .width(HitaDesign.listIconSize)
      .height(HitaDesign.listIconSize)
      .borderRadius(HitaDesign.radiusMd)
      .backgroundColor($r('app.color.library_accent_soft'))
      .alignContent(Alignment.Center);
      Text(label).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
    }
    .layoutWeight(1)
    .height(HitaDesign.libraryTileHeight)
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.hita_surface'))
    .borderRadius(HitaDesign.cardRadius)
    .onClick(() => this.open(title, url));
  }

  @Builder
  libraryHero() {
    this.librarySectionHero('深圳大学城图书馆', 'SHENZHEN SCIENCE & TECHNOLOGY LIBRARY', '资源 · 服务 · 交流', true)
  }

  @Builder
  librarySectionHero(title: string, subtitle: string, detail: string, showLink: boolean = false) {
    Stack({ alignContent: Alignment.BottomStart }) {
      Image($r('app.media.library_banner'))
        .width('100%')
        .height(HitaDesign.libraryHeroHeight)
        .objectFit(ImageFit.Cover);
      Column({ space: HitaDesign.space2xs }) {
        Text(title)
          .fontSize(HitaDesign.section).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
        Text(subtitle)
          .fontSize(HitaDesign.label).fontWeight(FontWeight.Medium).fontColor(Color.White)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
        Row({ space: HitaDesign.space2xs }) {
          Text(detail)
            .fontSize(HitaDesign.caption).fontColor(Color.White);
          if (showLink) {
            SymbolGlyph($r('sys.symbol.arrow_up_right'))
              .fontSize(HitaDesign.iconXs).fontColor([Color.White]);
          }
        }
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          if (showLink) this.open('深圳大学城图书馆', LIBRARY_SITE);
        });
      }
      .width('100%')
      .padding(HitaDesign.inset)
      .linearGradient({
        angle: 90,
        colors: [[Color.Transparent, 0.0], [$r('app.color.library_hero_scrim'), 1.0]]
      });
    }
    .width('100%')
    .height(HitaDesign.libraryHeroHeight)
    .borderRadius(HitaDesign.cardRadius)
    .clip(true);
  }

  @Builder
  previewLinks() {
    Column({ space: HitaDesign.spaceXs }) {
      Text('其他校区图书馆 · 调试预览').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Row({ space: HitaDesign.spaceXs }) {
        HitaButton({ label: '本部', variant: HitaButtonVariant.NEUTRAL, onTap: () => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/CampusLibraryPage', params: { campus: EasCampus.BENBU } });
        } }).layoutWeight(1)
        HitaButton({ label: '威海', variant: HitaButtonVariant.NEUTRAL, onTap: () => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/CampusLibraryPage', params: { campus: EasCampus.WEIHAI } });
        } }).layoutWeight(1)
      }.width('100%')
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  editor(pod: Pod) {
    Row({ space: HitaDesign.spaceXs }) {
      HitaButton({ label: this.start || '开始时间', variant: HitaButtonVariant.NEUTRAL,
        onTap: () => this.pick(true) }).layoutWeight(1)
      HitaButton({ label: this.end || '结束时间', variant: HitaButtonVariant.NEUTRAL,
        onTap: () => this.pick(false) }).layoutWeight(1)
    }.width('100%')
    if (pod.spaceTypeId !== 41) {
      Text('同行人（含本人共 ' + (pod.teamCapacity ?? 2) + '–' + (pod.capacity ?? 4) + ' 人）')
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      if (this.loadingContacts) {
        LoadingProgress().width(HitaDesign.iconLg).height(HitaDesign.iconLg)
      } else {
        if (!this.contacts.length) {
          Text(this.contactError ? '同行人加载失败' : '请先在馆方预约系统添加同行人')
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }
        ForEach(this.contacts, (person: Companion) => {
          Row() {
            Text(person.contactUserName).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).layoutWeight(1)
            Checkbox().select(this.guests.includes(person.id))
              .enabled(this.guests.includes(person.id) || this.guests.length < (pod.capacity ?? 4) - 1)
              .accessibilityText(person.contactUserName)
              .onChange((checked: boolean) => {
                const rest = this.guests.filter(id => id !== person.id);
                this.guests = checked ? rest.concat([person.id]) : rest;
              })
          }.width('100%').height(HitaDesign.minTouchTarget)
        }, (person: Companion) => String(person.id))
        HitaButton({ label: '管理同行人', variant: HitaButtonVariant.NEUTRAL,
          onTap: () => this.open('空间预约', BOOKING_SITE + '?locale=zh_CN') })
      }
    }
    TextInput({ text: this.phone, placeholder: '预约联系手机号' }).type(InputType.PhoneNumber)
      .maxLength(11).onChange(value => { this.phone = value; })
    Text('请选择可用时段内的未来时间，时长 ' + (pod.gtDurationMinutes ?? (pod.spaceTypeId === 41 ? 20 : 30)) + '–' +
      (pod.ltDurationMinutes ?? (pod.spaceTypeId === 41 ? 60 : 120)) + ' 分钟').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
    HitaButton({ label: '确认预约', disabled: !validGroup(pod, this.guests) || !canReserve(pod, this.day, this.start, this.end) ||
      !/^1\d{10}$/.test(this.phone), onTap: () => {
      const names = this.contacts.filter(person => this.guests.includes(person.id)).map(person => person.contactUserName);
      this.confirm('提交预约', pod.name + ' · ' + this.day + ' ' + this.start + '–' + this.end +
        (names.length ? '\n同行人：' + names.join('、') : '') + '\n将向图书馆提交联系手机号。',
        () => ShenzhenLibrary.reserve(pod, this.day, this.start, this.end, this.phone, this.guests));
    } })
  }

  @Builder
  podCard(pod: Pod) {
    Column({ space: HitaDesign.spaceXs }) {
      Text(pod.name + ' · ' + (pod.spaceTypeName || (pod.spaceTypeId === 41 ? '单人仓' : '四人仓')))
        .fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
      if (pod.areaFullName) {
        Text(pod.areaFullName).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
      if (!pod.isDisableSelect && pod.isNeedReserve !== false && pod.allowUseDurationList?.length) {
        Text((pod.allowUseDurationList ?? []).join('  ·  ')).fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
        if (this.selected === pod.id) {
          this.editor(pod)
        } else {
          HitaButton({ label: '选择时段', variant: HitaButtonVariant.SECONDARY, onTap: () => {
            void this.choose(pod);
          } })
        }
      } else {
        Text('暂无可预约时段').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(HitaDesign.inset)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  recordCard(item: Booking) {
    Column({ space: HitaDesign.spaceXs }) {
      Text(item.spaceName + ' · ' + (item.statusStr || '预约记录')).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
      Text(item.reservationDate + '  ' + item.startTime + '–' + item.endTime)
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      if (item.isAllowCancel || item.isAllowEarlyEnd) {
        HitaButton({ label: item.isAllowEarlyEnd ? '提前结束' : '取消预约', variant: HitaButtonVariant.DANGER,
          onTap: () => this.confirm(item.isAllowEarlyEnd ? '提前结束' : '取消预约',
            item.spaceName + ' · ' + item.reservationDate + ' ' + item.startTime + '–' + item.endTime,
            () => ShenzhenLibrary.finish(item, item.isAllowEarlyEnd === true)) })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(HitaDesign.inset)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (DEBUG) {
        Scroll(this.pageScroller) {
          Column({ space: HitaDesign.spaceSm }) {
            this.overview()
            CourseModeSegment({ labels: ['服务', '静音仓', '我的预约'], selectedIndex: this.tab,
              onSelect: (index: number) => {
                if (this.tab !== index) { this.tab = index; void this.reload(); }
              } })
            if (this.tab === 0) {
              this.libraryHero()
              this.services()
              this.previewLinks()
            } else {
              if (this.tab === 1) {
                this.librarySectionHero('静音仓预约', 'QUIET STUDY PODS', '选择日期，查看可用空间')
              } else {
                this.librarySectionHero('我的预约', 'MY RESERVATIONS', '查看记录，管理预约安排')
              }
              if (this.tab === 1) {
                CourseModeSegment({ labels: ['今天', '明天', '后天'], selectedIndex: this.dayOffset,
                  onSelect: (index: number) => { this.dayOffset = index; void this.reload(); } })
              }
              if (this.busy || this.sending) {
                LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
              } else if (this.failed) {
                Text('未能读取预约信息，请检查网络或登录馆方系统后返回。')
                  .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              }
              HitaButton({ label: this.failed ? '登录图书馆' : '打开馆方预约系统', variant: HitaButtonVariant.SECONDARY,
                onTap: () => this.open('空间预约', BOOKING_SITE + '?locale=zh_CN') })
              if (!this.failed && !this.busy && !this.sending) {
                if (this.tab === 1) {
                  if (!this.pods.length) {
                    Text('当天暂无静音仓信息').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                  }
                  ForEach(this.pods, (pod: Pod) => {
                    this.podCard(pod)
                  }, (pod: Pod) => this.day + ':' + pod.id)
                } else {
                  if (!this.bookings.length) {
                    Text('暂无预约记录').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                  }
                  ForEach(this.bookings, (item: Booking) => {
                    this.recordCard(item)
                  }, (item: Booking) => String(item.id))
                }
              }
            }
          }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
          .padding({ top: HitaDesign.headerHeight + HitaDesign.inset, left: HitaDesign.inset, right: HitaDesign.inset,
            bottom: HitaDesign.inset + this.bottomInset })
          .enabled(!this.sending)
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
          Text('深圳大学城图书馆').fontSize(HitaDesign.section).fontWeight(FontWeight.Bold)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          HeaderActionButton({ label: '刷新', onTap: () => {
            if (DEBUG && !this.sending && !this.busy) { void this.refreshStats(); void this.reload(); }
          } })
        }.width('100%').height(HitaDesign.headerHeight)
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.hita_page'))
    .padding({ top: this.topInset })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }
}
