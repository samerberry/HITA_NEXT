import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { EasEventItem } from '../../../common/model/timetable/TimetableModels';
import { ReminderEventSelection } from './ReminderEventSelection';
import { TimetablePreviewSource } from './TimetablePreviewSource';
import { TimetableResolver } from './TimetableResolver';
import { TimetableSelectionStore } from './TimetableSelectionStore';
import { TimetableTimeline } from './TimetableTimeline';

export async function selectedReminderBlocks(context: common.Context): Promise<EasEventItem[]> {
  const rdb = RdbHelper.getInstance();
  await rdb.init(context);
  const selection = TimetableSelectionStore.getInstance();
  await selection.init(context);
  const selected = await selection.load(true);
  let table = selected.length > 0 ? await rdb.getTimetableById(selected, true) : undefined;
  if (table === undefined) table = await TimetableResolver.getForDisplay(rdb, true);
  if (table && TimetablePreviewSource.isPreview(table.code)) {
    const originalId = TimetablePreviewSource.originalId(table.code);
    table = originalId ? await rdb.getTimetableById(originalId, true) : undefined;
  }
  if (!table || TimetablePreviewSource.isPreview(table.code)) return [];
  const timeline = await TimetableTimeline.load(rdb, table, Date.now());
  return ReminderEventSelection.blocks(timeline ? await timeline.events(rdb, true) :
    await rdb.getEventsOfTimetable(table.id, true));
}
