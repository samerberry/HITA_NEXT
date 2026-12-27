/** Android-style timetable import route. */
import { ImportTimetablePanel } from '../feature/timetable/views/ImportTimetablePanel';

@Entry
@Component
struct ImportTimetablePage {
  private importPanelBack: (() => boolean) | undefined = undefined;

  onBackPress(): boolean {
    return this.importPanelBack?.() ?? false;
  }

  build() {
    Column() {
      ImportTimetablePanel({ presentedAsSheet: false,
        onBackReady: (handler: () => boolean) => { this.importPanelBack = handler; } })
        .width('100%')
        .height('100%');
    }
    .width('100%')
    .height('100%');
  }
}
