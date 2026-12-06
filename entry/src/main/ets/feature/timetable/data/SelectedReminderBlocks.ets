import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { EasEventItem } from '../../../common/model/timetable/TimetableModels';
import { ReminderEventSelection } from './ReminderEventSelection';
import { TimetableResolver } from './TimetableResolver';
import { TimetableSelectionStore } from './TimetableSelectionStore';

export async function selectedReminderBlocks(context: common.Context): Promise<EasEventItem[]> {
  const rdb = RdbHelper.getInstance();
  await rdb.init(context);
  const selection = TimetableSelectionStore.getInstance();
  await selection.init(context);
  const selected = await selection.load(true);
  let table = selected.length > 0 ? await rdb.getTimetableById(selected, true) : undefined;
  if (table === undefined) table = await TimetableResolver.getForDisplay(rdb, true);
  return table === undefined ? [] : ReminderEventSelection.blocks(await rdb.getEventsOfTimetable(table.id, true));
}
