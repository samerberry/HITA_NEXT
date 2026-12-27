import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { HeaderBackButton } from '../../../common/components/HeaderBackButton';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { EasEventItem, EasTimetable, WEEK_MILLIS } from '../../../common/model/timetable/TimetableModels';
import { CompatiblePickerMaterial } from '../../../common/theme/CompatiblePickerMaterial';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { NAV_BAR_INSET_FALLBACK } from '../../../common/theme/StatusBarInset';
import { DOW_FULL, EasTimeTools } from '../../../common/util/EasTimeTools';
import { CourseBatchEdit } from '../CourseBatchEdit';
import { CourseDateSelection } from '../CourseDateSelection';
import { TimetableSnapshot } from '../data/TimetableHistory';
import { CourseBlocks } from '../data/CourseBlocks';
import { SelectionWeekGrid, WeekGridPreview } from './SelectionWeekGrid';

/** Reuse the weekly grid without handing an archived lesson to the live course editor. */
@Component
export struct TimetableHistoryPreview {
  snapshot: TimetableSnapshot = new TimetableSnapshot();
  title: string = '';
  onBack: () => void = () => {};
  @StorageProp('hita_nav_bar_vp') navBarInset: number = NAV_BAR_INSET_FALLBACK;
  @State private index: number = 0;
  @State private targetIndex: number = -1;
  private swiper: SwiperController = new SwiperController();
  private weeks: number[] = [];
  private preview: WeekGridPreview = { table: new EasTimetable(), events: [], hasCalendar: true };

  aboutToAppear(): void {
    const table = this.snapshot.timetable;
    const colors = new Map<string, number>();
    for (const subject of this.snapshot.subjects) colors.set(subject.id, subject.color);
    // A migrated calendar may contain courses outside its old end date. Avoid creating
    // thousands of empty pages for a malformed term, but always include occupied weeks.
    const count = CourseDateSelection.weekCount(table);
    const weeks = new Set<number>(count <= 104 ? CourseDateSelection.numbers(count) : []);
    const occupied = new Set<number>();
    const events = this.snapshot.events.map((source: EasEventItem): EasEventItem => {
      const week = Math.floor((source.from - table.startTime) / WEEK_MILLIS) + 1;
      weeks.add(week);
      occupied.add(week);
      const event = CourseBatchEdit.copy(source);
      event.color = colors.get(source.subjectId) ?? source.color;
      return event;
    });
    this.preview = { table: table, events: events, hasCalendar: true };
    this.weeks = Array.from(weeks).sort((a: number, b: number): number => a - b);
    const current = Math.floor((Date.now() - table.startTime) / WEEK_MILLIS) + 1;
    this.index = occupied.has(current) ? this.weeks.indexOf(current) :
      Math.max(0, this.weeks.findIndex((week: number): boolean => occupied.has(week)));
  }

  private chooseWeek(): void {
    this.getUIContext().showTextPickerDialog(CompatiblePickerMaterial.textOptions({
      range: this.weeks.map((week: number): string => '第 ' + week.toString() + ' 周'),
      selected: this.index, canLoop: false,
      onAccept: (value: TextPickerResult) => {
        if (typeof value.index !== 'number' || value.index < 0 || value.index >= this.weeks.length ||
          value.index === this.index) return;
        this.targetIndex = value.index;
        this.swiper.changeIndex(value.index, true);
      }
    }, true));
  }

  private showLesson(ids: string[]): void {
    const blocks = CourseBlocks.display(this.preview.events.filter((event: EasEventItem): boolean =>
      ids.includes(event.id)));
    if (blocks.length === 0) return;
    const details = blocks.map((event: EasEventItem): string => {
      const date = EasTimeTools.printDate(event.from) + ' ' + DOW_FULL[EasTimeTools.getDow(event.from)];
      const time = EasTimeTools.printTime(event.from) + ' – ' + EasTimeTools.printTime(event.to);
      return [date, time, event.place, event.teacher].filter((line: string): boolean => !!line).join('\n');
    });
    this.getUIContext().getPromptAction().showDialog({
      title: blocks[0].name, message: details.join('\n\n'),
      buttons: [{ text: '关闭', color: HitaColors.primary }]
    }).catch(() => {});
  }

  build() {
    Column({ space: HitaDesign.gap }) {
      ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.gap }) {
          HeaderBackButton({ onBack: this.onBack })
          Text(this.title).fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.preview.events.length > 0) {
            HeaderActionButton({ label: '第 ' + this.weeks[this.index].toString() + ' 周',
              materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => this.chooseWeek() })
          }
        }.width('100%').height(HitaDesign.minTouchTarget).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      if (this.preview.events.length === 0) {
        Text('此版本暂无课次').layoutWeight(1).fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
      } else {
        Swiper(this.swiper) {
          ForEach(this.weeks, (week: number, page: number) => {
            Stack() {
              if (Math.abs(this.index - page) <= 1 || this.targetIndex === page) {
                SelectionWeekGrid({ preview: this.preview, week: week, bottomInset: this.navBarInset,
                  onDetail: (_key: string, ids: string[]) => this.showLesson(ids) })
              }
            }.width('100%').height('100%')
          }, (week: number) => week.toString())
        }.width('100%').layoutWeight(1).index(this.index).loop(false).indicator(false)
        .onChange((page: number) => {
          this.index = page;
          this.targetIndex = -1;
        })
      }
    }.width('100%').height('100%')
  }
}
