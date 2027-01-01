import { PhotoCropDialog } from '../common/components/PhotoCropDialog';
import { PhotoCrop, CropBox } from '../common/util/PhotoCrop';
import { HitaDesign } from '../common/theme/HitaDesign';
import { CampusPortal } from '../feature/portal/CampusPortal';
import { CampusCardClient } from '../feature/portal/CampusCard';
import { CalendarSyncStore } from '../feature/timetable/data/CalendarSyncStore';
import { ScheduleSyncService } from '../feature/timetable/data/ScheduleSyncService';
import { CourseDetailContent } from '../feature/timetable/views/CourseDetailContent';
/**
 * HITA NEXT main shell.
 *
 * The Android client uses a compact toolbar and a floating pill navigation bar.
 * This page keeps the same information hierarchy while reusing the HarmonyOS
 * timetable/session data layer already used by the app.
 */
import { common } from '@kit.AbilityKit';
import { formInfo, formProvider } from '@kit.FormKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { AnimatorResult, curves, FrameCallback, FrameNode, KeyboardAvoidMode, SymbolGlyphModifier } from '@kit.ArkUI';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { ImmersiveEventCard } from '../common/components/ImmersiveEventCard';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaListRow, HitaRowAccessory } from '../common/components/HitaListRow';
import { SplitDock } from '../common/components/SplitDock';
import { HitaTag, HitaTagTone } from '../common/components/HitaTag';
import { HeaderFadeMask } from '../common/components/HeaderFadeMask';
import { HeaderFade } from '../common/theme/HeaderFade';
import { TimetableTheme } from '../common/theme/TimetableTheme';
import { TimetableBackdropColors, TimetableBackdropPixels } from '../common/theme/TimetableBackdrop';
import { AppearanceMode, AppearanceStore } from '../common/theme/AppearanceStore';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { CompatibleMaterialModifier } from '../common/theme/CompatibleMaterialModifier';
import { CompatibleSheetMaterial } from '../common/theme/CompatibleSheetMaterial';
import { CompatibleLightModifier } from '../common/theme/CompatibleLightModifier';
import { DockLightOverlay } from '../common/components/DockLightOverlay';
import { DockLightController } from '../common/util/DockLightEffect';
import { DOCK_HOLD_DELAY_MS, DockNavigationGuard } from '../common/util/DockNavigationGuard';
import { display as screenDisplay, window } from '@kit.ArkUI';
import { DOCK_ITEM_COUNT, DOCK_HANDEDNESS_DURATION, DOCK_RAIL_INSET, DOCK_RAIL_THICKNESS, DOCK_SIDE_MARGIN, DOCK_WIDTH,
  DOCK_NAV_WIDTH, DOCK_NATIVE_PADDING, DOCK_ACTION_START, DOCK_ACTION_SIZE,
  DOCK_GUTTER_ACTION_EDGE, DOCK_RAIL_EXIT, DOCK_RAIL_MASK_WIDTH, DOCK_RAIL_MIN_TABLET_WIDTH, FoldRailPanel, dockRailMode, dockRailOnRight, dockWideFoldScreen, dockSideOffset,
  DOCK_ACTION_EXIT, dockPhoneNavShift } from '../common/util/DockHandedness';
import { AssistantDockButton } from '../feature/assistant/AssistantDockButton';
import { DockRail } from '../common/components/DockRail';
import { FLOATING_ACTION_EXIT_DURATION, FLOATING_ACTION_GAP, floatingActionExitProgress } from '../feature/timetable/views/FloatingActionsMotion';
import { HoldingHandObserver } from '../feature/timetable/data/HoldingHandObserver';
import { DeleteEffectController } from '../common/util/DeleteEffectController';
import { CourseModeSegment } from '../feature/timetable/views/CourseModeSegment';
import { TimetableFloatingActions } from '../feature/timetable/views/TimetableFloatingActions';
import { TimetableCardMaterials } from '../feature/timetable/views/TimetableCardMaterials';
import { TimetableCardPainter } from '../feature/timetable/views/TimetableCardPainter';
import { RdbHelper } from '../common/db/RdbHelper';
import { EasEventItem, EasEventType, EasTermSubject, EasTimetable, newId } from '../common/model/timetable/TimetableModels';
import { CurrentClassSelection } from '../common/model/timetable/CurrentClassSelection';
import { LearningTask, LearningTaskKind, LearningTaskRules } from '../common/model/learning/LearningTask';
import { DOW_FULL, EasTimeTools } from '../common/util/EasTimeTools';
import { ScheduleChangeSignal } from '../common/util/ScheduleChangeSignal';
import { EasCampus, EasSession, EasStudentType } from '../feature/eas/EasSession';
import { EasAvatarStore } from '../feature/eas/EasAvatarStore';
import { EasNicknameProfile, EasNicknameStore } from '../feature/eas/EasNicknameStore';
import { EasNicknameDialog } from '../feature/eas/EasNicknameDialog';
import { EasCredentialEditor } from '../feature/eas/auth/EasCredentialEditor';
import { EasCredentials, EasCredentialStore } from '../feature/eas/auth/EasCredentialStore';
import { EasSessionStore, EAS_SESSION_REVISION_KEY } from '../feature/eas/EasSessionStore';
import { EasLocalDataConfirmation } from '../feature/eas/demo/EasLocalDataConfirmation';
import { DemoTimetableData } from '../feature/eas/demo/DemoTimetableData';
import { attachEasSilentRenewal } from '../feature/eas/webLogin/EasSilentLoginWeb';
import { EasWebLoginState } from '../feature/eas/webLogin/EasWebLoginState';
import { SheetContent } from '../common/components/SheetContent';
import { EasApiClient } from '../feature/eas/EasApiClient';
import { EasDataProvider } from '../feature/eas/EasDataProvider';
import { EasSessionWatch } from '../feature/eas/EasSessionWatch';
import { EasSessionStatus } from '../feature/eas/EasSessionStatus';
import { EasImportResult, EasTimetableImporter, EasTimetableUpdate } from '../feature/eas/EasTimetableImporter';
import { TimetableUpdateDialog } from '../feature/timetable/views/TimetableUpdateDialog';
import { TimetableUpdateMode, TimetableUpdateStore } from '../feature/timetable/data/TimetableUpdateStore';
import { EasUserMessages } from '../feature/eas/EasUserMessages';
import { EasLoginPage } from '../feature/eas/webLogin/EasLoginPage';
import { TimetableResolver } from '../feature/timetable/data/TimetableResolver';
import { CourseBlocks } from '../feature/timetable/data/CourseBlocks';
import { TimetableTimeline } from '../feature/timetable/data/TimetableTimeline';
import { TimetableSelectionStore } from '../feature/timetable/data/TimetableSelectionStore';
import { hasEveningCourse, eveningHintVisible } from '../feature/timetable/data/EveningCourseHint';
import { TimetableVideoBackground } from '../feature/timetable/views/TimetableVideoBackground';
import { TimetableBackgroundStore } from '../feature/timetable/data/TimetableBackgroundStore';
import { WidgetBackgroundStore } from '../feature/widget/WidgetBackgroundStore';
import { NextClassWidgetService } from '../feature/widget/NextClassWidgetService';
import { WidgetBackgroundPage } from '../feature/widget/WidgetBackgroundPage';
import { ImportTimetablePanel } from '../feature/timetable/views/ImportTimetablePanel';
import { ExamPage } from './ExamPage';
import { EventEditorForm } from './AddEventPage';
import { BackupPanel } from '../feature/backup/BackupPanel';
import { LearningTasksPanel } from '../feature/learning/LearningTasksPanel';
import { platformName } from '../feature/learning/platform/HomeworkBoard';
import { taskFlipOpacity, taskFlipProjection, taskFlipRelease, taskFlipTarget } from '../feature/learning/TodayTaskFlip';
import { StudyPlannerPanel } from '../feature/learning/StudyPlannerPanel';
import { ScorePage } from './ScorePage';
import { CreditPage } from './CreditPage';
import { EmptyClassroomPage } from './EmptyClassroomPage';
import { FriendTimetablePanel } from '../feature/friends/FriendTimetablePanel';
import { TimetableWallpaperSampler } from '../feature/timetable/data/TimetableWallpaperSampler';
import { TimetableDisplayOptions } from '../feature/timetable/data/TimetableDisplayOptions';
import { TimetableDisplayStore } from '../feature/timetable/data/TimetableDisplayStore';
import { TimetableDisplaySettings } from '../feature/timetable/views/TimetableDisplaySettings';
import { usesPhoneTimetable, observeTimetableFoldMode } from '../feature/timetable/views/TimetableScreenLayout';
import { TimetableHinge, timetableHinge, timetableInnerScreen, timetablePaneWidth } from '../feature/timetable/views/TimetablePaneLayout';
import { paneCourseForWeek } from '../feature/timetable/views/TimetablePaneSelection';
import { TimetableCoursePane } from '../feature/timetable/views/TimetableCoursePane';
import { ClassReminderStore } from '../feature/timetable/data/ClassReminderStore';
import { personalReminderLabel } from '../feature/timetable/ui/PersonalReminderPicker';
import { liveViewManager } from '@kit.LiveViewKit';
import { CloudLiveReminders } from '../feature/timetable/data/CloudLiveReminders';
import { ClassReminderScheduler, ClassReminderSyncResult } from '../feature/timetable/data/ClassReminderScheduler';
import { CalendarExportResult } from '../feature/timetable/data/TimetableCalendarExporter';
import {
  TIMETABLE_GRID_TOP_PADDING,
  TIMETABLE_GUTTER_WIDTH,
  TIMETABLE_HEADER_HEIGHT,
  TimetableAxis,
  TimetableCardLayer,
  TimetableCardSurface,
  TimetablePlaceLabel,
  TimetableSlot,
  DOW_NAMES,
  drawTimetableWeek,
  eventsOfWeek,
  timetableBlockColor,
  timetableEventSpan,
  timetableSlotAt
} from '../feature/timetable/views/TimetableWeekDraw';

const DAY_MS: number = 24 * 60 * 60 * 1000;
/** 打开应用或回到前台时，距上次检查同一张课表至少间隔这么久；重启应用后仍然有效。 */
const TIMETABLE_UPDATE_INTERVAL_MS: number = 60 * 60 * 1000;
const UPDATE_CHECK_HEIGHT: number = HitaDesign.compactControlHeight - HitaDesign.space2xs;
const COLOR_PRIMARY: Resource = $r('app.color.hita_primary');
const COLOR_SURFACE: ResourceColor = $r('app.color.hita_page');
const COLOR_CARD: ResourceColor = $r('app.color.hita_surface');
const COLOR_TEXT_PRIMARY: ResourceColor = $r('app.color.hita_text');
const COLOR_TEXT_SECONDARY: ResourceColor = $r('app.color.hita_text_secondary');
const COLOR_TEXT_HINT: ResourceColor = $r('app.color.hita_text_secondary_5a6880');
const COLOR_NAV_ACTIVE: ResourceColor = $r('app.color.hita_selected');
const COLOR_CLASS: ResourceColor = $r('app.color.hita_primary');
const COLOR_EXAM: ResourceColor = $r('app.color.hita_error_8a2e42');
const COLOR_OTHER: ResourceColor = $r('app.color.hita_link');
const COLOR_TAG: ResourceColor = $r('app.color.hita_success_0f6e56');
const TAB_TODAY: number = 0;
const TAB_TIMETABLE: number = 1;
const TODAY_TASK_DECK_PAN: string = 'today-task-deck';
const NAV_TAB_COUNT: number = 3;
const MORE_HEADER_HEIGHT: number = 56;
const EVENT_RAIL_WIDTH: number = 4;
const EVENT_RAIL_HEIGHT: number = 40;
/** The timetable grid keeps its compact type, the documented exception to the page type scale. */
const TIMETABLE_HEADER_FONT: number = 10;
const TIMETABLE_HEADER_EMPHASIS_FONT: number = 11;
const USER_AVATAR_SIZE: number = 48;
const SESSION_CAMPUS_CHOICES: EasCampus[] = [EasCampus.SHENZHEN, EasCampus.BENBU, EasCampus.WEIHAI];
const TIMETABLE_CHROME_FALLBACK: number = 200;
const COLOR_SURFACE_RGB: string = '245,246,248';
// 周切换：位移超过页宽的该比例即翻周；位移较短时抬手速度够快（vp/s）同样翻周。
const TIMETABLE_SWIPE_RATIO: number = 0.08;
const TIMETABLE_FLING_VELOCITY: number = 400;
const TIMETABLE_FLING_MIN_OFFSET: number = 12;
const TAB_SWIPE_MS: number = 300;
const TIMETABLE_SLIDE_MS: number = 220;

interface TimetableEntryDraft {
  type: EasEventType;
  timetableId: string;
  week: number;
  slot?: TimetableSlot;
}

interface TodayTimeRailOptions {
  color: ResourceColor;
  primary: string;
  secondary: string;
}

interface TodaySectionLabels {
  title: string;
  countText: string;
}

interface MoreShortcutOptions {
  symbol: Resource;
  title: string;
  subtitle: string;
  action: () => void;
}

@Extend(Column)
function tabPage(bottomInset: number, background: ResourceColor, leftInset: number = 0, rightInset: number = 0) {
  .width('100%')
  .height('100%')
  .padding({ bottom: bottomInset, left: leftInset, right: rightInset })
  .backgroundColor(background)
  .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.KEYBOARD], [SafeAreaEdge.BOTTOM])
}

const DOCK_GROUP_ID: string = 'home-dock-group';

class TimetableMarqueeCallback extends FrameCallback {
  private callback: (timeMs: number) => void;

  constructor(callback: (timeMs: number) => void) {
    super();
    this.callback = callback;
  }

  onFrame(frameTimeInNano: number): void {
    this.callback(frameTimeInNano / 1000000);
  }
}

@Component
struct AccountAvatar {
  @Prop uri: string = '';
  @Prop inactive: boolean = true;
  avatarId: string = '';

  build() {
    Stack() {
      if (this.uri.length > 0) {
        Image(this.uri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .borderRadius(USER_AVATAR_SIZE / 2)
          .border({ width: this.inactive ? HitaDesign.space2xs : 0, color: $r('app.color.hita_error_fill') })
          .draggable(false)
          .accessibilityLevel('no');
      } else {
        Image(this.inactive ? $r('app.media.eas_berry_red') : $r('app.media.eas_berry_blue'))
          .width('80%')
          .height('80%')
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.None)
          .draggable(false)
          .accessibilityLevel('no');
      }
    }
    .width(USER_AVATAR_SIZE)
    .height(USER_AVATAR_SIZE)
    .borderRadius(USER_AVATAR_SIZE / 2)
    .id(this.avatarId)
    .backgroundColor(this.inactive ? $r('app.color.hita_error_fill') : $r('app.color.hita_primary_fill'))
    .alignContent(Alignment.Center);
  }
}

@Component
struct MoreSettingChoice {
  group: string = '';
  value: string = '';
  label: string = '';
  accessibilityLabel: string = '';
  @Prop selected: boolean = false;
  @Prop available: boolean = true;
  onSelect: () => void = () => {};

  build() {
    Row({ space: HitaDesign.space2xs }) {
      Radio({ value: this.value, group: this.group })
        .checked(this.selected)
        .width(18)
        .height(18)
        .margin(0)
        .radioStyle({ checkedBackgroundColor: COLOR_PRIMARY })
        .enabled(this.available)
        .accessibilityText(this.accessibilityLabel)
        .onChange((checked: boolean) => {
          if (checked) {
            this.onSelect();
          }
        });
      Text(this.label)
        .fontSize(HitaDesign.caption)
        .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_TEXT_PRIMARY) :
          COLOR_TEXT_PRIMARY)
        .maxLines(1);
    }
    .width(0)
    .layoutWeight(1)
    .height(44)
    .padding({ left: HitaDesign.spaceXs, right: HitaDesign.spaceXs })
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.selected ? COLOR_NAV_ACTIVE : $r('app.color.hita_control'))
    .borderRadius(HitaDesign.radiusMd)
    .attributeModifier(new CompatibleMaterialModifier(this.selected ? COLOR_NAV_ACTIVE :
      $r('app.color.hita_control'), false, CompatibleSheetMaterial.isEnabled()))
    .enabled(this.available)
    .onClick(() => this.onSelect());
  }
}

@Entry
@Component
struct Home {
  @StorageProp('hita_appearance_mode') appearanceMode: AppearanceMode = AppearanceMode.SYSTEM;
  @StorageProp('hita_appearance_dark') @Watch('onAppearanceChanged') darkMode: boolean = false;
  @State appearanceBusy: boolean = false;
  @State appearanceExpanded: boolean = false;
  @State assistantDockExpanded: boolean = false;
  @State widgetMenuExpanded: boolean = false;
  @State widgetBackgroundSet: boolean = false;
  @State widgetBackgroundSheetOpen: boolean = false;
  @State importTimetableSheetOpen: boolean = false;
  @State importPanelBusy: boolean = false;
  private importPanelBack: (() => boolean) | undefined = undefined;
  @State backupSheetOpen: boolean = false;
  @State backupBusy: boolean = false;
  @State academicPanelOpen: boolean = false;
  @State academicPanelKind: number = 0;
  private friendPanelBack: (() => boolean) | undefined = undefined;
  private studyPanelBack?: () => boolean;
  @State learningBusy: boolean = false;
  @State private linkedTaskSheetVisible: boolean = false;
  private linkedTaskSheetExiting: boolean = false;
  @State widgetBackgroundDirty: boolean = false;
  @State widgetBackgroundBusy: boolean = false;
  private widgetBackgroundConfirmDismiss: ((dismiss: () => void, springBack: () => void) => void) | undefined =
    undefined;
  private widgetBackgroundSpringBack: (() => void) | undefined = undefined;
  @State todayItems: EasEventItem[] = [];
  @State todayLearningTaskCount: number = 0;
  private nextPlatformExpiry: number = 0;
  @State todayTaskDeck: LearningTask[] = [];
  @State private nextDeadlineToday: LearningTask | undefined = undefined;
  @State private remainingToday: number = 0;
  @State todayTaskIndex: number = 0;
  @State private todayDeckDrag: number = 0;
  @State private todayDeckMoving: boolean = false;
  @State private todayDeckHeight: number = HitaDesign.rowMinHeight;
  @State private todayDeckWidth: number = 0;
  private todayDeckDragOrigin: number = 0;
  private todayDeckAnimator: AnimatorResult | undefined = undefined;
  private todayDeckMotionId: number = 0;
  private todayLearningGeneration: number = 0;
  private todayLearningSignalKey: string = 'today-learning-' + newId();
  @State timelineText: string = '暂无今日日程';
  @State @Watch('updateTimetableSystemBars') currentTab: number = 0;
  @State hasTimetable: boolean = false;
  @State timetableCount: number = 0;
  @State calendarExporting: boolean = false;
  @State calendarExportSheetOpen: boolean = false;
  @State calendarExportTimetable: EasTimetable | undefined = undefined;
  @State @Watch('onUpdateTableChanged') currentTimetable: EasTimetable | undefined = undefined;
  @State private timeline: TimetableTimeline | undefined = undefined;
  @State recentTimetable: EasTimetable | undefined = undefined;
  @State importing: boolean = false;
  @State importMessage: string = '';
  @State importError: string = '';
  @State activeTodayEvent: EasEventItem | undefined = undefined;
  @State nextTodayEvent: EasEventItem | undefined = undefined;
  @State nowTick: number = Date.now();
  @State private avatarPaths: string[] = [];
  @State private nicknameProfiles: EasNicknameProfile[] = [];
  private nicknameDialog: CustomDialogController | undefined = undefined;
  private avatarBusy: boolean = false;
  @State sessionInfo: EasSession | undefined = undefined;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('onSessionRevisionChanged') sessionRevision: number = 0;
  @State @Watch('updateTimetableSystemBars') activeSheetVisible: boolean = false;
  @State sessionSheetOpen: boolean = false;
  @State editingCredentials: boolean = false;
  @State sessionSheetCampus: string = 'WEIHAI';
  @State sessionSheetStudentType: string = '1';
  private sessionStudentTypeManuallySelected: boolean = false;
  @State sessionSheetInfo: EasSession | undefined = undefined;
  @State sessionSheetStatus: EasSessionStatus = EasSessionStatus.UNKNOWN;
  private sheetRequestGeneration: number = 0;
  @State sessionSheetLoading: boolean = false;
  private campusWebsiteNoticeOpen: boolean = false;
  private localDataLoginTaps: number = 0;
  @State sessionDemoVisible: boolean = false;
  @State sessionWebVisible: boolean = false;
  @State courseSheetOpen: boolean = false;
  @State private timetableEntry: TimetableEntryDraft | undefined = undefined;
  @State courseColorEditing: boolean = false;
  @State courseColorPreview: number = 0;
  @State selectedCourse: EasEventItem | undefined = undefined;
  @State skippingCourse: boolean = false;
  private courseSkipAnimating: boolean = false;
  private courseDeleteEffects: DeleteEffectController = new DeleteEffectController();
  private courseSheetDismissed: (() => void) | undefined = undefined;
  private courseSheetDismissTimer: number = -1;
  private summaryRequestGeneration: number = 0;
  @State examReminderEnabled: boolean = false;
  @State examReminderLeadMinutes: number = 60;
  @State calendarSyncEnabled: boolean = false;
  @State calendarExportSyncEnabled: boolean = false;
  @StorageProp('hita_calendar_sync_status') calendarSyncStatus: string = '';
  @StorageProp('hita_reminder_open_event') @Watch('onPendingReminderChanged') pendingReminderEvent: string = '';
  @StorageProp('hita_learning_open_task') @Watch('onPendingLearningTaskChanged') pendingLearningTask: string = '';
  @StorageProp('hita_share_event_revision') @Watch('onSharedEventChanged') sharedEventRevision: number = 0;
  private remindersReady: boolean = false;
  private reminderOpening: boolean = false;
  @State classReminderEnabled: boolean = false;
  @State courseLiveEnabled: boolean = false;
  @State courseLiveStatus: string = '';
  @State assistantDockVisible: boolean = true;
  @State assistantDockSaving: boolean = false;
  @State reminderBusy: boolean = false;
  @State reminderExpanded: boolean = false;
  @State reminderMaterialHeight: number = 231;
  @State widgetMaterialHeight: number = 122;
  @State reminderLeadMinutes: number = 15;
  @State timetableEvents: EasEventItem[] = [];
  @State timetableWeek: number = 1;
  // Week paging follows the Android timetable: drag the page with the finger,
  // then slide it out/in around the week data swap.
  @State timetableDragOffset: number = 0;
  @State timetableAnimationDuration: number = 0;
  @State timetableAnimating: boolean = false;
  private importRequested: boolean = false;
  private openingRecentTimetable: boolean = false;
  @State private timetableUpdateChecking: boolean = false;
  @State private updateSettingsExpanded: boolean = false;
  @State private updateMode: TimetableUpdateMode = TimetableUpdateMode.CONFIRM;
  @State private updateModeSaving: boolean = false;
  private updateTableId: string = '';
  private timetableUpdatePrompting: boolean = false;
  private pendingTimetableUpdate: EasTimetableUpdate | undefined = undefined;
  private photoCropDialog: CustomDialogController | undefined = undefined;
  private timetableUpdateDialog: CustomDialogController | undefined = undefined;
  private clockTimer: number = -1;
  @State @Watch('updateTimetableSystemBars') private pageVisible: boolean = false;
  @State private tabTransitionRunning: boolean = false;
  private timetablePlaceLabels: TimetablePlaceLabel[] = [];
  private timetableMarqueeCallback: TimetableMarqueeCallback | undefined = undefined;
  private timetableMarqueeGeneration: number = 0;
  private timetableMarqueeElapsedMs: number = 0;
  private timetableMarqueeLastFrameMs: number = -1;
  private timetableAnimationTimer: number = -1;
  @State private dayKey: string = EasTimeTools.printDate(Date.now());
  private timetableCanvas: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private previousGrid = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private nextGrid = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private previousPainter = new TimetableCardPainter();
  private nextPainter = new TimetableCardPainter();
  @State private previousCards: TimetableCardSurface[] = [];
  @State private nextCards: TimetableCardSurface[] = [];
  @State private previousHeight: number = 0;
  @State private nextHeight: number = 0;
  @State private distantWeekTransition: boolean = false;
  private timetableCardPainter: TimetableCardPainter = new TimetableCardPainter();
  @State private timetableCardSurfaces: TimetableCardSurface[] = [];
  @State private timetableInner: boolean = false;
  @State private hinge: TimetableHinge | undefined = undefined;
  private foldRotationActive: boolean = false;
  private panePickedId: string = '';
  @State private paneHidden: boolean = false;
  @State private paneCourse: EasEventItem | undefined = undefined;
  @State private paneRevision: number = 0;
  @State private paneTaskEvent: EasEventItem | undefined = undefined;
  @State private paneTaskSubject: string = '';
  @State private paneTaskId: string = '';
  // @State: the fixed today column and header fade are laid out from these.
  @State private timetableAreaW: number = 0;
  @State private timetableAreaH: number = 0;
  @State private timetableCanvasHeight: number = 0;
  @State private timetableAxis: TimetableAxis = new TimetableAxis();
  @State private showEveningCourseHint: boolean = false;
  @State timetableFadeOpacity: number = 0;
  @State private timetableScrollY: number = 0;
  @State moreHeaderMaskOpacity: number = 0;
  @State selectedNav: number = TAB_TODAY;
  @State timetableBgUri: string = '';
  @State timetableVideoUri: string = '';
  @State timetableVideoFailed: boolean = false;
  @StorageProp('hita_app_foreground') @Watch('onAppForegroundChanged') appForeground: boolean = false;
  private sessionWatchReady: boolean = false;
  private timetableBackgroundBusy: boolean = false;
  @State timetableTextColor: string = TimetableTheme.AUTO_TEXT;
  @State @Watch('updateTimetableSystemBars') private timetableBackdrop: TimetableBackdropColors = new TimetableBackdropColors(false);
  private timetableWallpaperPixels: TimetableBackdropPixels | undefined = undefined;
  private timetableWallpaperGeneration: number = 0;
  private timetableBackdropKey: string = '';
  private timetableViewportW: number = 360;
  private timetableViewportH: number = 800;
  @State timetableDisplayOpen: boolean = false;
  @State timetableDisplay: TimetableDisplayOptions = new TimetableDisplayOptions();
  @State timetableMaskDepth: number = 0;
  @State timetableChromeH: number = TIMETABLE_CHROME_FALLBACK;
  @StorageProp('hita_status_bar_vp') statusBarInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') navBarInset: number = NAV_BAR_INSET_FALLBACK;
  private tabsController: TabsController = new TabsController();
  private timetableDateBottom: number = TIMETABLE_CHROME_FALLBACK;
  private weekGestureActive: boolean = false;
  private dockNavigation: DockNavigationGuard = new DockNavigationGuard(DOCK_ITEM_COUNT, NAV_TAB_COUNT);
  @State private dockHolding: boolean = false;
  private dockHoldTimer: number = -1;
  private dockPressSource: number = TAB_TODAY;
  private dockLightPosition: number = 106;
  private dockLight: DockLightController = new DockLightController();
  /** 智感握姿：-1 左手、0 居中、1 右手。 */
  @State dockSide: number = 0;
  @State dockHandednessActive: boolean = false;
  /** Only compact wide-fold rails can switch edges. */
  @State railRight: boolean = false;
  @State railShift: number = 0;
  private railGeneration: number = 0;
  private railWasFollowing: boolean = false;
  /** Phone dock: edge the assistant sits on, its slide while it changes edge, and the navigation's narrow-screen shift. */
  @State phoneActionLeft: boolean = false;
  @State phoneActionShift: number = 0;
  @State phoneNavShift: number = 0;
  private phoneActionGeneration: number = 0;
  private phoneDockWasActive: boolean = false;
  @State homeWidth: number = 0;
  @State homeHeight: number = 0;
  @State private foldRailPanel: FoldRailPanel = FoldRailPanel.None;
  private dockHandObserver: HoldingHandObserver = new HoldingHandObserver();
  private moreScroller: Scroller = new Scroller();
  private timetableScroller: Scroller = new Scroller();
  private stopObservingTimetableFold?: () => void;

  async aboutToAppear(): Promise<void> {
    this.pageVisible = true;
    this.stopObservingTimetableFold = observeTimetableFoldMode(() => {
      this.syncDockLayout();
      this.drawTimetableNow();
    });
    ScheduleChangeSignal.subscribe(this.todayLearningSignalKey, () => {
      if (this.pageVisible) void this.refreshTodayLearningTasks();
    });
    this.assistantDockVisible = AppearanceStore.getInstance().showsAssistantDock();
    this.updateHomeKeyboardAvoidMode();
    const ctx: common.Context = this.getUIContext().getHostContext() as common.Context;
    try { this.avatarPaths = EasAvatarStore.list(ctx); } catch (_) { this.avatarPaths = []; }
    this.nicknameProfiles = EasNicknameStore.list(ctx);
    await EasSessionStore.getInstance().init(ctx);
    EasSessionStore.getInstance().bindCredentialRemoval(
      (campus: EasCampus) => EasCredentialStore.clear(campus),
      async (campus: EasCampus, studentId: string): Promise<(() => Promise<void>) | undefined> => {
        const saved: EasCredentials | undefined = await EasCredentialStore.load(campus, studentId);
        return saved !== undefined ? () => EasCredentialStore.save(campus, saved) : undefined;
      }
    );
    attachEasSilentRenewal(this.getUIContext());
    this.sessionWatchReady = true;
    EasSessionWatch.enterForeground();
    await TimetableSelectionStore.getInstance().init(ctx);
    await ClassReminderStore.getInstance().init(ctx);
    this.classReminderEnabled = await ClassReminderStore.getInstance().loadEnabled();
    this.courseLiveEnabled = await ClassReminderStore.getInstance().cloudAllowed().catch((): boolean => false);
    this.reminderLeadMinutes = await ClassReminderStore.getInstance().loadLeadMinutes();
    this.examReminderEnabled = await ClassReminderStore.getInstance().loadExamEnabled();
    this.examReminderLeadMinutes = await ClassReminderStore.getInstance().loadExamLeadMinutes();
    await CalendarSyncStore.getInstance().init(ctx);
    const background = TimetableBackgroundStore.load(ctx);
    const bgPath: string = background.imagePath;
    this.timetableVideoUri = background.videoPath ? 'file://' + background.videoPath : '';
    this.timetableBgUri = bgPath.length > 0 ? TimetableBackgroundStore.toDisplayUri(bgPath) : '';
    this.timetableTextColor = await TimetableSelectionStore.getInstance()
      .loadTextColor(TimetableTheme.AUTO_TEXT);
    try {
      await TimetableDisplayStore.getInstance().init(ctx);
      this.timetableDisplay = await TimetableDisplayStore.getInstance().load();
      this.timetableMaskDepth = this.timetableDisplay.wallpaperMask;
    } catch (_) {
      // Keep the existing appearance if preferences are temporarily unavailable.
    }
    this.drawTimetableNow();
    this.loadTimetableWallpaperColors(bgPath);
    const params: Object | undefined = this.getUIContext().getRouter().getParams();
    if (params !== undefined && params !== null) {
      const record: Record<string, string> = params as Record<string, string>;
      // ScorePage 等页面的“去登录”直达会话弹层（原开发入口页已移除）。
      if (record['openSession'] === '1') {
        this.openSessionSheet();
      }
    }
    await this.refreshSummaries();
    this.remindersReady = true;
    await this.openPendingReminder();
    this.openPendingLearningTask();
    this.startClock();
    this.checkTimetableUpdate();
  }

  private backupRevision: number = 0;

  async onPageShow(): Promise<void> {
    this.pageVisible = true;
    this.syncDockLayout();
    this.courseDeleteEffects.resume();
    this.updateHomeKeyboardAvoidMode();
    this.startClock();
    this.widgetBackgroundSet = WidgetBackgroundStore.hasBackground(
      this.getUIContext().getHostContext() as common.Context);
    await this.reloadBackupState();
    this.paneRevision++;
    const preserveWeek: boolean = this.returningFromCourseEditor ||
      (this.currentTab === TAB_TIMETABLE && this.paneCourse !== undefined && this.paneWidth() > 0);
    this.returningFromCourseEditor = false;
    await this.refreshSummaries(preserveWeek);
    await this.openPendingReminder();
    this.openPendingLearningTask();
    this.checkTimetableUpdate();
  }

  private async reloadBackupState(): Promise<void> {
    const backupRevision = AppStorage.get<number>('hita_backup_revision') ?? 0;
    if (backupRevision !== this.backupRevision) {
      this.backupRevision = backupRevision;
      const ctx = this.getUIContext().getHostContext() as common.Context;
      const background = TimetableBackgroundStore.load(ctx);
      this.timetableBgUri = background.imagePath ? TimetableBackgroundStore.toDisplayUri(background.imagePath) : '';
      this.timetableVideoUri = background.videoPath ? 'file://' + background.videoPath : '';
      this.loadTimetableWallpaperColors(background.imagePath);
      this.timetableTextColor = await TimetableSelectionStore.getInstance().loadTextColor(TimetableTheme.AUTO_TEXT);
      this.timetableDisplay = await TimetableDisplayStore.getInstance().load();
      this.timetableMaskDepth = this.timetableDisplay.wallpaperMask;
      this.classReminderEnabled = await ClassReminderStore.getInstance().loadEnabled();
      this.courseLiveEnabled = await ClassReminderStore.getInstance().cloudAllowed().catch((): boolean => false);
      this.reminderLeadMinutes = await ClassReminderStore.getInstance().loadLeadMinutes();
      this.examReminderEnabled = await ClassReminderStore.getInstance().loadExamEnabled();
      this.examReminderLeadMinutes = await ClassReminderStore.getInstance().loadExamLeadMinutes();
      this.drawTimetableNow();
    }
  }

  private async onBackupRestored(): Promise<void> {
    await this.reloadBackupState();
    this.widgetBackgroundSet = WidgetBackgroundStore.hasBackground(this.getUIContext().getHostContext() as common.Context);
    await this.refreshSummaries();
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.dockHandObserver.stop();
    this.resetTodayDeckMotion();
    this.stopClock();
    this.resetDockInteraction();
    // Going to the background hides the page too; keep the sheet so a login can go on after reading an SMS code.
    if (this.hiddenByRoute()) {
      this.closeActiveSheet();
    }
    this.courseDeleteEffects.pause();
    this.finishCourseSheetDismissal();
    this.tabTransitionRunning = false;
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET);
    this.stopTimetableMarquee();
  }

  /** True when another page now covers Home, false when the whole app went to the background. */
  private hiddenByRoute(): boolean {
    try {
      return this.getUIContext().getRouter().getState().name !== 'Home';
    } catch (_) {
      return true;
    }
  }

  private updateHomeKeyboardAvoidMode(): void {
    if (!this.pageVisible) return;
    const friendInput = this.activeSheetVisible && this.academicPanelKind === 7;
    const loginInput = this.sessionSheetOpen && (this.sessionWebVisible || this.editingCredentials);
    this.getUIContext().setKeyboardAvoidMode(friendInput || loginInput ? KeyboardAvoidMode.OFFSET : KeyboardAvoidMode.NONE);
  }

  private async onSessionRevisionChanged(): Promise<void> {
    const revision = this.sessionRevision;
    const store = EasSessionStore.getInstance();
    const session = await store.loadPreferred();
    if (revision !== this.sessionRevision) return;
    this.sessionInfo = session;
    if (this.sessionSheetOpen) {
      const campus = this.sessionSheetCampus;
      const selected = await store.load(Home.campusFromCode(campus));
      if (revision !== this.sessionRevision || !this.sessionSheetOpen || campus !== this.sessionSheetCampus) return;
      this.sessionSheetInfo = selected;
      this.sessionSheetStatus = selected?.loginExpired ? EasSessionStatus.EXPIRED : EasSessionStatus.SAVED;
    }
  }

  private onAppForegroundChanged(): void {
    if (!this.sessionWatchReady) return;
    if (this.appForeground) {
      EasSessionWatch.enterForeground();
    } else {
      EasSessionWatch.leaveForeground();
    }
  }

  private onAppearanceChanged(): void {
    this.drawTimetableNow();
  }

  private timetableInk(region: string = 'title'): string {
    const adaptive = region === 'time' ? this.timetableBackdrop.timeText :
      (region === 'date' ? this.timetableBackdrop.dateText : this.timetableBackdrop.titleText);
    return TimetableTheme.resolveText(this.timetableTextColor, this.darkMode,
      this.hasTimetableBackground(), adaptive);
  }

  private refreshTimetableBackdrop(): void {
    const today = EasTimetable.dowOfMs(this.nowTick);
    const key = [this.timetableBgUri, this.darkMode, this.timetableMaskDepth, this.timetableViewportW,
      this.timetableViewportH, this.timetableChromeH, today, this.statusBarInset, this.navBarInset].join('|');
    if (key === this.timetableBackdropKey) return;
    this.timetableBackdropKey = key;
    this.timetableBackdrop = this.hasTimetableBackground() && this.timetableWallpaperPixels !== undefined ?
      this.timetableWallpaperPixels.colors(this.darkMode, this.timetableMaskDepth, this.timetableViewportW,
        this.timetableViewportH, this.timetableChromeH, TIMETABLE_HEADER_HEIGHT, today,
        this.statusBarInset, this.navBarInset) :
      new TimetableBackdropColors(this.darkMode);
  }

  private updateTimetableSystemBars(): void {
    if (this.timetableInner || this.hinge || this.foldRotationActive) this.syncFoldRotation();
    const visible = this.pageVisible && this.currentTab === TAB_TIMETABLE && this.hasTimetableBackground();
    AppearanceStore.getInstance().setPageBarColors(visible ? this.timetableBackdrop.statusText : '',
      visible && !this.activeSheetVisible ? this.timetableBackdrop.navigationText : '');
  }

  private async loadTimetableWallpaperColors(path: string): Promise<void> {
    const generation = ++this.timetableWallpaperGeneration;
    this.timetableWallpaperPixels = undefined;
    this.timetableBackdropKey = '';
    this.drawTimetableNow();
    const pixels = await TimetableWallpaperSampler.read(path);
    if (generation !== this.timetableWallpaperGeneration) return;
    this.timetableWallpaperPixels = pixels;
    this.timetableBackdropKey = '';
    this.drawTimetableNow();
  }

  private applyAssistantDockVisibility(visible: boolean): void {
    this.resetDockInteraction();
    this.getUIContext().animateTo({
      duration: FLOATING_ACTION_EXIT_DURATION,
      curve: visible ? curves.interpolatingSpring(0, 1, 170, 17) : curves.customCurve(floatingActionExitProgress)
    }, () => {
      this.assistantDockVisible = visible;
    });
  }

  private async setAssistantDockVisible(visible: boolean): Promise<void> {
    if (this.assistantDockSaving || this.assistantDockVisible === visible) return;
    this.assistantDockSaving = true;
    this.applyAssistantDockVisibility(visible);
    try {
      await AppearanceStore.getInstance().setAssistantDockVisible(visible);
    } catch (_) {
      this.applyAssistantDockVisibility(!visible);
      if (this.pageVisible) {
        this.getUIContext().getPromptAction().showToast({ message: '助手入口设置未保存，请重试' });
      }
    } finally {
      this.assistantDockSaving = false;
    }
  }

  private async selectAppearance(mode: AppearanceMode): Promise<void> {
    if (this.appearanceBusy || this.appearanceMode === mode) {
      return;
    }
    this.appearanceBusy = true;
    try {
      await AppearanceStore.getInstance().select(mode);
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '外观设置未保存，请重试' });
    } finally {
      this.appearanceBusy = false;
    }
  }

  aboutToDisappear(): void {
    this.pageVisible = false;
    this.photoCropDialog?.close();
    this.nicknameDialog?.close();
    this.stopObservingTimetableFold?.();
    this.stopObservingTimetableFold = undefined;
    this.todayLearningGeneration++;
    ScheduleChangeSignal.unsubscribe(this.todayLearningSignalKey);
    this.dockHandObserver.stop();
    this.timetableWallpaperGeneration++;
    this.resetDockInteraction();
    this.closeActiveSheet();
    this.courseDeleteEffects.pause();
    this.finishCourseSheetDismissal();
    this.stopTimetableMarquee();
    this.stopClock();
    if (this.timetableAnimationTimer >= 0) {
      clearTimeout(this.timetableAnimationTimer);
      this.resetTimetableAnimationState();
    }
  }

  private startClock(): void {
    if (this.clockTimer < 0) {
      this.clockTimer = setInterval(() => {
        const now: number = Date.now();
        if (!this.panePickedId && this.paneCourse && this.nowTick < this.paneCourse.to &&
          now >= this.paneCourse.to && this.paneWidth() > 0) this.selectPaneCourse(now);
        this.nowTick = now;
        if (this.reminderExpanded && this.courseLiveStatus !== CloudLiveReminders.lastStatus()) {
          this.courseLiveStatus = CloudLiveReminders.lastStatus();
        }
        this.updateTodayHighlights();
        if (this.nextDeadlineToday && LearningTaskRules.deadline(this.nextDeadlineToday) <= now) {
          this.updateTodayDeadlines();
        }
        if (this.nextPlatformExpiry > 0 && now >= this.nextPlatformExpiry) {
          this.nextPlatformExpiry = 0;
          void this.refreshTodayLearningTasks();
        }
        const nextDayKey: string = EasTimeTools.printDate(this.nowTick);
        if (nextDayKey !== this.dayKey) {
          this.dayKey = nextDayKey;
          this.refreshSummaries();
        }
      }, 1000);
    }
  }

  private stopClock(): void {
    if (this.clockTimer >= 0) {
      clearInterval(this.clockTimer);
      this.clockTimer = -1;
    }
  }

  private stopTimetableMarquee(): void {
    // Queued frame callbacks cannot be cancelled; invalidate their generation.
    this.timetableMarqueeGeneration++;
    this.timetableMarqueeCallback = undefined;
    this.timetableMarqueeLastFrameMs = -1;
  }

  private startTimetableMarquee(): void {
    if (this.timetableMarqueeCallback !== undefined || !this.pageVisible || this.tabTransitionRunning ||
      this.currentTab !== 1 || this.timetablePlaceLabels.length === 0) {
      return;
    }
    const generation: number = this.timetableMarqueeGeneration;
    const callback: TimetableMarqueeCallback = new TimetableMarqueeCallback((timeMs: number) => {
      if (generation !== this.timetableMarqueeGeneration || !this.pageVisible ||
        this.tabTransitionRunning || this.currentTab !== 1) {
        return;
      }
      if (this.timetableMarqueeLastFrameMs >= 0) {
        this.timetableMarqueeElapsedMs += Math.max(0, timeMs - this.timetableMarqueeLastFrameMs);
      }
      this.timetableMarqueeLastFrameMs = timeMs;
      const nextDelay: number = this.drawTimetablePlaceFrame();
      if (nextDelay < 0) {
        this.stopTimetableMarquee();
      } else if (nextDelay > 0) {
        this.getUIContext().postDelayedFrameCallback(callback, Math.ceil(nextDelay));
      } else {
        this.getUIContext().postFrameCallback(callback);
      }
    });
    this.timetableMarqueeCallback = callback;
    this.getUIContext().postFrameCallback(callback);
  }

  private drawTimetablePlaceFrame(): number {
    return this.timetableCardPainter.drawPlaces(this.timetablePlaceLabels, this.timetableMarqueeElapsedMs);
  }

  async refreshSummaries(preserveWeek: boolean = false, showImportedTerm: boolean = false): Promise<void> {
    if (this.skippingCourse) {
      return;
    }
    const generation: number = ++this.summaryRequestGeneration;
    const ctx: common.Context = this.getUIContext().getHostContext() as common.Context;
    const rdb: RdbHelper = RdbHelper.getInstance();
    await rdb.init(ctx);

    const found: EasSession | undefined = await EasSessionStore.getInstance().loadPreferred();

    const allTimetables: EasTimetable[] = await rdb.getTimetables();
    const recent: EasTimetable | undefined = await TimetableResolver.getRecent(rdb, this.nowTick,
      found?.demoMode ? DemoTimetableData.CODE : '');
    const selectedId: string = await TimetableSelectionStore.getInstance().load();
    let selected: EasTimetable | undefined = undefined;
    if (selectedId.length > 0) {
      selected = await rdb.getTimetableById(selectedId);
      if (selected === undefined) {
        await TimetableSelectionStore.getInstance().clearIf(selectedId);
      }
    }
    const real: EasTimetable | undefined = await TimetableResolver.getReal(rdb);
    if (generation !== this.summaryRequestGeneration || this.skippingCourse) {
      return;
    }
    const needsTimetable: boolean = found?.demoMode ? recent === undefined : real === undefined && selected === undefined;
    if (found !== undefined && !found.loginExpired && needsTimetable &&
      !this.importing && !this.importRequested) {
      await this.importTimetable(false);
      return;
    }

    const display: EasTimetable | undefined = selected !== undefined ? selected :
      (real !== undefined ? real : await TimetableResolver.getForDisplay(rdb));
    const timeline = display && display.endTime > display.startTime ?
      TimetableTimeline.build(display, allTimetables, this.nowTick) : undefined;
    const now0: number = new Date(new Date().setHours(0, 0, 0, 0)).getTime();
    let allEvents: EasEventItem[] = [];
    if (display !== undefined) {
      allEvents = timeline ? await timeline.events(rdb) : await rdb.getEventsOfTimetable(display.id);
      const subjects: EasTermSubject[] = timeline ? await rdb.getTimelineSubjects(timeline.ids()) :
        await rdb.getSubjectsOfTimetable(display.id);
      const colorById: Map<string, number> = new Map<string, number>();
      for (let i: number = 0; i < subjects.length; i++) {
        colorById.set(subjects[i].id, subjects[i].color);
      }
      for (let i: number = 0; i < allEvents.length; i++) {
        const color: number | undefined = colorById.get(allEvents[i].subjectId);
        if (allEvents[i].type === EasEventType.EXAM) {
          allEvents[i].color = allEvents[i].color === 0 ?
            Home.defaultCanvasColor(allEvents[i].type) : allEvents[i].color;
        } else {
          allEvents[i].color = color === undefined ? Home.defaultCanvasColor(allEvents[i].type) : color;
        }
      }
    }
    if (generation !== this.summaryRequestGeneration || this.skippingCourse) {
      return;
    }
    const latestSession = await EasSessionStore.getInstance().loadPreferred();
    if (generation !== this.summaryRequestGeneration || this.skippingCourse) return;
    const previous = this.timeline?.anchor ?? this.currentTimetable;
    const keepWeek = preserveWeek && this.currentTimetable !== undefined &&
      (previous?.id === display?.id || timeline?.ids().includes(this.currentTimetable.id) === true);
    const previousMonday = keepWeek && timeline ? this.pageMonday(0) : 0;
    this.sessionInfo = latestSession;
    this.timetableCount = allTimetables.length;
    this.recentTimetable = recent;
    this.hasTimetable = display !== undefined;
    this.timeline = timeline;
    void this.refreshTodayLearningTasks();
    allEvents = CourseBlocks.display(allEvents);
    this.timetableEvents = allEvents;
    if (timeline) {
      const today = EasTimetable.mondayMsOf(this.nowTick);
      const switched = selected && (showImportedTerm || (previous && previous.id !== selected.id)) &&
        timeline.termAt(today)?.id !== selected.id;
      const wanted = keepWeek ? previousMonday : switched ? timeline.anchor.startTime : today;
      this.setTimelineMonday(timeline, Math.max(timeline.first, Math.min(timeline.last, wanted)));
    } else {
      this.currentTimetable = display;
      if (!keepWeek) {
        const currentWeek: number = display?.getWeekNumber(this.nowTick) ?? 1;
        this.timetableWeek = currentWeek > 0 ? currentWeek : 1;
      }
    }
    const tomorrow = new Date(now0);
    tomorrow.setDate(tomorrow.getDate() + 1);
    const today: EasEventItem[] = allEvents.filter((event: EasEventItem): boolean =>
      event.type !== EasEventType.TAG && event.to > now0 && event.from < tomorrow.getTime() && event.to > event.from);
    today.sort((a: EasEventItem, b: EasEventItem): number => a.from - b.from);
    this.todayItems = today;
    this.nowTick = Date.now();
    this.updateTodayHighlights();
    this.timelineText = today.length === 0 ? (display === undefined ? '暂无课表' : '今日暂无安排') :
      '今日 ' + today.length.toString() + ' 项安排';
    this.drawTimetableNow();
    NextClassWidgetService.scheduleRefresh();
    const shown = this.currentTimetable;
    const enabled = shown !== undefined && await CalendarSyncStore.getInstance().enabled(shown.id);
    if (generation === this.summaryRequestGeneration && shown?.id === this.currentTimetable?.id) this.calendarSyncEnabled = enabled;
  }

  private classReminderSubtitle(): string {
    if (!this.classReminderEnabled) return this.examReminderEnabled ? '课程已关闭' : '已关闭';
    return '上课前 ' + this.reminderLeadMinutes.toString() + ' 分钟提醒';
  }

  private onPendingReminderChanged(): void { void this.openPendingReminder(); }

  private async openPendingReminder(): Promise<void> {
    if (!this.remindersReady || !this.pageVisible || this.reminderOpening || this.pendingReminderEvent.length === 0) return;
    this.reminderOpening = true;
    const id: string = this.pendingReminderEvent;
    try {
      const event: EasEventItem | undefined = await RdbHelper.getInstance().getEventById(id);
      if (event === undefined) {
        this.getUIContext().getPromptAction().showToast({ message: '这条安排已被删除' }); return;
      }
      if (event.type === EasEventType.OTHER && id.startsWith('library-booking-notify-')) {
        const choice = await this.getUIContext().getPromptAction().showDialog({
          title: event.name || '图书馆预约',
          message: EasTimeTools.printDate(event.from) + ' ' + EasTimeTools.printTime(event.from) + ' – ' +
            EasTimeTools.printTime(event.to) + (event.place ? '\n' + event.place : ''),
          buttons: [{ text: '关闭', color: $r('app.color.hita_text_secondary') },
            { text: '打开图书馆', color: $r('app.color.hita_primary') }]
        });
        if (choice.index === 1 && this.pageVisible) await this.getUIContext().getRouter().pushUrl({ url: 'pages/ShenzhenLibraryPage' });
        return;
      }
      if (this.activeSheetVisible) {
        this.closeActiveSheet();
        await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 650); });
      }
      if (!this.pageVisible) return;
      if (event.type === EasEventType.OTHER) {
        await this.showPersonalEvent(event);
        return;
      }
      await TimetableSelectionStore.getInstance().save(event.timetableId);
      await this.refreshSummaries(true);
      if (this.currentTab !== TAB_TIMETABLE || this.selectedNav !== TAB_TIMETABLE) {
        this.resetDockInteraction();
        this.tabsController.changeIndex(TAB_TIMETABLE);
        await new Promise<void>((resolve: () => void) => { setTimeout(resolve, TAB_SWIPE_MS + 80); });
      }
      if (!this.pageVisible) return;
      this.selectTab(TAB_TIMETABLE);
      if (this.timeline) this.setTimelineMonday(this.timeline, EasTimetable.mondayMsOf(event.from));
      else this.timetableWeek = this.currentTimetable?.getWeekNumber(event.from) ?? 1;
      this.drawTimetableNow();
      this.selectedCourse = this.timetableEvents.find((item: EasEventItem): boolean =>
        item.id === id || !!item.displayParts?.some((part: EasEventItem): boolean => part.id === id)) ?? event;
      this.courseColorEditing = false;
      this.courseSheetOpen = true;
      this.activeSheetVisible = true;
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '打开提醒详情失败，请重试' });
    } finally {
      if (this.pendingReminderEvent === id) AppStorage.setOrCreate('hita_reminder_open_event', '');
      this.reminderOpening = false;
    }
  }

  private showExamReminderTimePicker(): void {
    if (this.reminderBusy) return;
    const range: string[] = [];
    for (let minutes: number = 1; minutes <= 120; minutes++) range.push('考试前 ' + minutes.toString() + ' 分钟');
    this.getUIContext().showTextPickerDialog({ range: range, selected: this.examReminderLeadMinutes - 1, canLoop: false,
      onAccept: (result: TextPickerResult) => { void this.saveExamReminderTime(Number(result.index) + 1); }
    });
  }

  private async saveExamReminderTime(minutes: number): Promise<void> {
    if (this.reminderBusy || !ClassReminderStore.validLeadMinutes(minutes)) return;
    this.reminderBusy = true;
    try {
      await ClassReminderStore.getInstance().saveExamLeadMinutes(minutes);
      this.examReminderLeadMinutes = minutes;
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const result = await ClassReminderScheduler.sync(ctx);
      this.getUIContext().getPromptAction().showToast({ message: result.error || '已更新考试提醒时间' });
    } catch (_) { this.getUIContext().getPromptAction().showToast({ message: '提醒时间保存失败，请重试' }); }
    finally { this.reminderBusy = false; }
  }

  private async setExamReminderEnabled(enabled: boolean): Promise<void> {
    if (this.reminderBusy) return;
    this.reminderBusy = true;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (enabled && !(await ClassReminderScheduler.requestNotification(ctx))) {
        this.getUIContext().getPromptAction().showToast({ message: '未授予通知权限，无法开启考试提醒' }); return;
      }
      await ClassReminderStore.getInstance().saveExamEnabled(enabled);
      this.examReminderEnabled = enabled;
      const result = await ClassReminderScheduler.sync(ctx);
      if (result.error) this.getUIContext().getPromptAction().showToast({ message: result.error });
    } catch (_) { this.getUIContext().getPromptAction().showToast({ message: '考试提醒设置失败，请重试' }); }
    finally { this.reminderBusy = false; }
  }

  private showReminderTimePicker(): void {
    if (this.reminderBusy) return;
    const options: string[] = [];
    for (let minutes: number = 1; minutes <= 120; minutes++) {
      options.push('上课前 ' + minutes.toString() + ' 分钟');
    }
    this.getUIContext().showTextPickerDialog({
      range: options,
      selected: this.reminderLeadMinutes - 1,
      canLoop: false,
      onAccept: (result: TextPickerResult) => {
        const index: number = Number(result.index);
        void this.saveReminderTime(index + 1);
      }
    });
  }

  private async saveReminderTime(minutes: number): Promise<void> {
    if (this.reminderBusy || !ClassReminderStore.validLeadMinutes(minutes)) return;
    this.reminderBusy = true;
    try {
      await ClassReminderStore.getInstance().saveLeadMinutes(minutes);
      this.reminderLeadMinutes = minutes;
      if (this.classReminderEnabled) {
        const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
        // Preserve notification history when changing the lead time: don't alert twice for one class.
        const result = await ClassReminderScheduler.sync(ctx);
        if (result.error) {
          this.getUIContext().getPromptAction().showToast({ message: result.error });
          return;
        }
      }
      this.getUIContext().getPromptAction().showToast({ message: '已设置为上课前 ' + minutes.toString() + ' 分钟提醒' });
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '提醒时间保存失败，请重试' });
    } finally {
      this.reminderBusy = false;
    }
  }

  private async changeCourseLive(enable: boolean): Promise<void> {
    if (this.reminderBusy) return;
    const demo = CloudLiveReminders.demoAvailable();
    if (!demo && (!CloudLiveReminders.productionAvailable() || (enable && !this.classReminderEnabled))) return;
    this.reminderBusy = true;
    const ui = this.getUIContext().getPromptAction();
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      if (enable) {
        const choice = await ui.showDialog({
          title: demo ? '测试课程实况窗' : '开启课程实况窗',
          message: demo ? '将设备推送标识和一节虚构课程发送到华为云，测试课前提醒、开课更新和自动撤下。不会上传真实课表。' :
            '为在应用退出后提醒上课，将设备推送标识、未来 7 天的课程名称、地点、起止时间和提醒提前量同步至华为云。' +
            '实况窗在开课后最多保留 5 分钟。关闭后停止新增预约，已有预约需联网撤销。',
          buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') },
            { text: demo ? '开始测试' : '同意并开启', color: $r('app.color.hita_primary') }]
        });
        if (choice.index !== 1 || !this.pageVisible) return;
        if (!await ClassReminderScheduler.requestNotification(ctx) || !await liveViewManager.isLiveViewEnabled()) {
          ui.showToast({ message: '请在系统设置中允许 HITA NEXT 的通知和实况窗' });
          return;
        }
      }
      if (demo) {
        this.courseLiveStatus = enable ? await CloudLiveReminders.startDemo(ctx) : await CloudLiveReminders.cancelDemo(ctx);
        return;
      }
      if (enable && !this.classReminderEnabled) return;
      await ClassReminderStore.getInstance().saveCloudAllowed(enable);
      this.courseLiveEnabled = enable;
      const result = await ClassReminderScheduler.sync(ctx);
      if (result.error) ui.showToast({ message: result.error });
    } catch (_) {
      ui.showToast({ message: '实况窗设置未完成，请重试' });
    } finally { this.reminderBusy = false; }
  }

  private async setClassReminderEnabled(on: boolean): Promise<void> {
    if (this.reminderBusy) {
      return;
    }
    this.reminderBusy = true;
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      if (!on) {
        if (this.courseLiveEnabled) {
          await ClassReminderStore.getInstance().saveCloudAllowed(false);
          this.courseLiveEnabled = false;
        }
        await ClassReminderStore.getInstance().saveEnabled(false);
        this.classReminderEnabled = false;
        const result = await ClassReminderScheduler.sync(ctx);
        this.getUIContext().getPromptAction().showToast({ message: result.error || '已关闭课程提醒' });
        return;
      }
      const allowed: boolean = await ClassReminderScheduler.requestNotification(ctx);
      if (!allowed) {
        this.classReminderEnabled = false;
        await ClassReminderStore.getInstance().saveEnabled(false);
        this.getUIContext().getPromptAction().showToast({ message: '未授予通知权限，无法开启课程提醒' });
        return;
      }
      await ClassReminderStore.getInstance().saveEnabled(true);
      this.classReminderEnabled = true;
      const result: ClassReminderSyncResult = await ClassReminderScheduler.sync(ctx);
      const whenText: string = result.nextFire.length > 0 ?
        '，下一次约 ' + result.nextFire : '';
      this.getUIContext().getPromptAction().showToast({ message: result.error || '已开启课程提醒' + whenText });
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '课程提醒设置未完成，请重试' });
    } finally {
      this.reminderBusy = false;
    }
  }

  private updateTodayHighlights(): void {
    const now: number = this.nowTick;
    const courses: EasEventItem[] = this.todayItems.filter((event: EasEventItem): boolean =>
      event.type === EasEventType.CLASS);
    const selection = CurrentClassSelection.find(courses, now);
    const exams = CurrentClassSelection.find(this.todayItems.filter(event => event.type === EasEventType.EXAM), now);
    const personal = CurrentClassSelection.find(this.todayItems.filter(event => event.type === EasEventType.OTHER), now);
    // 同时进行或同一时间开始时，优先提示考试，再是上课、私人日程。
    this.activeTodayEvent = exams.current ?? selection.current ?? personal.current;
    let next = exams.next;
    if (selection.next && (!next || selection.next.from < next.from)) next = selection.next;
    if (personal.next && (!next || personal.next.from < next.from)) next = personal.next;
    this.nextTodayEvent = next;
  }

  private pageWeek(side: number): number {
    return this.timetableWeek + side;
  }

  private pageMonday(side: number): number {
    return (this.currentTimetable?.startTime ?? 0) + (this.pageWeek(side) - 1) * 7 * DAY_MS;
  }

  private setTimelineMonday(timeline: TimetableTimeline, monday: number): void {
    const table = timeline.gridAt(monday);
    this.currentTimetable = table;
    this.timetableWeek = TimetableTimeline.offset(table, monday);
  }

  private holidayWeek(): boolean {
    return this.timeline !== undefined && this.timeline.termAt(this.pageMonday(0)) === undefined;
  }

  private weekInRange(side: number): boolean {
    if (this.timeline) {
      const monday = this.pageMonday(side);
      return monday >= this.timeline.first && monday <= this.timeline.last;
    }
    const week = this.pageWeek(side);
    return week >= 1 && week <= this.maxTimetableWeek();
  }

  // Prepare the two neighbours on layout/data changes, never in the pan-update path.
  private drawWeekNeighbour(side: number): void {
    const monday = this.pageMonday(side);
    const table = this.timeline?.gridAt(monday) ?? this.currentTimetable;
    if (!table || this.timetableAreaW <= 0 || this.timetableAreaH <= 0 || !this.weekInRange(side)) return;
    const week = this.timeline ? TimetableTimeline.offset(table, monday) : this.pageWeek(side);
    const events = eventsOfWeek(table, this.timetableEvents, week);
    const axis = TimetableAxis.forEvents(table, events, this.adaptiveGridWidth());
    const height = axis.canvasHeight(this.timetableAreaH - this.timetableChromeH - this.timetableScrollEndInset(),
      usesPhoneTimetable());
    const layer = new TimetableCardLayer();
    const grid = side < 0 ? this.previousGrid : this.nextGrid;
    drawTimetableWeek(grid, this.timetableAreaW, height, table, events, week, EasTimetable.mondayMsOf(this.nowTick) === monday,
      axis.hourHeight(height), 0, false, false, this.timetableInk('time'), this.darkMode, layer, this.timetableDisplay,
      this.timetableBackdrop, this.hasTimetableBackground(), false, axis);
    const cards = side < 0 ? this.previousCards : this.nextCards;
    if (side < 0) this.previousHeight = height;
    else this.nextHeight = height;
    if (cards.length !== layer.surfaces.length || layer.surfaces.some((card: TimetableCardSurface, index: number) =>
      card.renderKey() !== cards[index].renderKey())) {
      if (side < 0) this.previousCards = layer.surfaces;
      else this.nextCards = layer.surfaces;
    }
  }

  private selectPaneCourse(now: number, events?: EasEventItem[]): void {
    if (!this.currentTimetable) return;
    const week = events ?? eventsOfWeek(this.currentTimetable, this.timetableEvents, this.timetableWeek);
    const visible = new Set<string>();
    for (const card of this.timetableCardSurfaces) {
      for (const id of card.eventIds) visible.add(id);
    }
    if (!visible.has(this.panePickedId)) this.panePickedId = '';
    this.paneCourse = paneCourseForWeek(week, visible, this.panePickedId, now);
  }

  private drawTimetableNow(): void {
    this.refreshTimetableBackdrop();
    if (this.courseSkipAnimating) {
      return;
    }
    if (this.timetableAreaW <= 0 || this.timetableAreaH <= 0 || this.currentTimetable === undefined) {
      this.stopTimetableMarquee();
      return;
    }
    const weekEvents: EasEventItem[] = eventsOfWeek(this.currentTimetable,
      this.timetableEvents, this.timetableWeek);
    const current = EasTimetable.mondayMsOf(this.nowTick) === this.pageMonday(0);
    const axis: TimetableAxis = TimetableAxis.forEvents(this.currentTimetable, weekEvents, this.adaptiveGridWidth());
    if (!axis.same(this.timetableAxis)) {
      this.timetableAxis = axis;
    }
    const viewportHeight: number = this.timetableAreaH - this.timetableChromeH - this.timetableScrollEndInset();
    const canvasHeight: number = axis.canvasHeight(viewportHeight, usesPhoneTimetable());
    const hourHeight: number = axis.hourHeight(canvasHeight);
    if (this.timetableCanvasHeight !== canvasHeight) {
      this.timetableCanvasHeight = canvasHeight;
    }
    this.updateEveningCourseHint();
    const cardLayer: TimetableCardLayer = new TimetableCardLayer();
    // The grid shares the page's resource-backed background with the heading.
    const labels: TimetablePlaceLabel[] = drawTimetableWeek(this.timetableCanvas,
      this.timetableAreaW, canvasHeight,
      this.currentTimetable, weekEvents, this.timetableWeek, current,
      hourHeight, 0, false, false, this.timetableInk('time'), this.darkMode, cardLayer, this.timetableDisplay,
      this.timetableBackdrop, this.hasTimetableBackground(), false, axis);
    const cards: TimetableCardSurface[] = cardLayer.surfaces;
    if (cards.length !== this.timetableCardSurfaces.length ||
      cards.some((card: TimetableCardSurface, index: number): boolean =>
        card.renderKey() !== this.timetableCardSurfaces[index].renderKey())) {
      this.timetableCardSurfaces = cards;
    }
    if (this.paneWidth() > 0) this.selectPaneCourse(this.nowTick, weekEvents);
    if (labels.length !== this.timetablePlaceLabels.length ||
      labels.some((label: TimetablePlaceLabel, index: number): boolean =>
        !label.matches(this.timetablePlaceLabels[index]))) {
      this.stopTimetableMarquee();
      this.timetableMarqueeElapsedMs = 0;
    }
    this.drawWeekNeighbour(-1);
    this.drawWeekNeighbour(1);
    this.timetablePlaceLabels = labels;
    this.drawTimetablePlaceFrame();
    this.startTimetableMarquee();
  }

  private maxTimetableWeek(): number {
    if (this.currentTimetable === undefined) {
      return 1;
    }
    const max: number = this.currentTimetable.getWeekNumber(this.currentTimetable.endTime - 1);
    return max > 0 ? max : 1;
  }

  private showReturnToCurrentWeek(): boolean {
    if (this.timeline) return EasTimetable.mondayMsOf(this.nowTick) !== this.pageMonday(0);
    const week: number = this.currentTimetable?.getWeekNumber(this.nowTick) ?? -1;
    return week > 0 && week <= this.maxTimetableWeek() && week !== this.timetableWeek;
  }

  private returnToCurrentWeek(): void {
    if (!this.canOpenSheet() || this.timetableAnimating) return;
    const now: number = Date.now();
    if (this.timeline) {
      const delta = Math.round((EasTimetable.mondayMsOf(now) - this.pageMonday(0)) / (7 * DAY_MS));
      if (delta !== 0 && this.weekInRange(delta)) this.animateTimetableWeek(delta);
      return;
    }
    const week: number = this.currentTimetable?.getWeekNumber(now) ?? -1;
    if (week < 1 || week > this.maxTimetableWeek() || week === this.timetableWeek) return;
    this.nowTick = now;
    this.animateTimetableWeek(week - this.timetableWeek);
  }

  private shiftTimetableWeek(delta: number): void {
    if (!this.weekInRange(delta)) return;
    if (this.timeline) {
      const before = this.currentTimetable?.id;
      this.setTimelineMonday(this.timeline, this.pageMonday(delta));
      const id = this.currentTimetable?.id;
      if (id && id !== before) {
        this.calendarSyncEnabled = false;
        void CalendarSyncStore.getInstance().enabled(id).then((enabled: boolean) => {
          if (this.currentTimetable?.id === id) this.calendarSyncEnabled = enabled;
        });
      }
    } else {
      this.timetableWeek += delta;
    }
    this.stopTimetableMarquee();
    this.timetableMarqueeElapsedMs = 0;
    this.drawTimetableNow();
  }

  private timetableDragLimit(): number {
    return Math.max(1, this.timetableAreaW);
  }

  private openCourseAt(x: number, y: number): void {
    if (!this.canOpenSheet() || this.currentTimetable === undefined ||
      x <= 0 || y < TIMETABLE_GRID_TOP_PADDING) {
      return;
    }
    const card = this.courseCardAt(x, y);
    if (card) this.openCourseCard(card.key);
  }

  private courseCardAt(x: number, y: number): TimetableCardSurface | undefined {
    for (let i: number = this.timetableCardSurfaces.length - 1; i >= 0; i--) {
      const card: TimetableCardSurface = this.timetableCardSurfaces[i];
      if (x < card.left || x > card.left + card.width || y < card.top || y > card.top + card.height) {
        continue;
      }
      return card;
    }
    return undefined;
  }

  private addCourseAt(x: number, y: number): void {
    // 长按坐标相对于整块画布，滚动距离只用于排除被固定日期栏遮住的部分。
    if (!this.canOpenSheet() || !this.currentTimetable || this.currentTab !== TAB_TIMETABLE ||
      this.timetableAnimating || this.timetableDragOffset !== 0 || y < this.timetableScrollY ||
      this.courseCardAt(x, y)) return;
    const slot = timetableSlotAt(this.currentTimetable, this.timetableEvents, this.timetableWeek,
      this.timetableAxis, this.timetableAreaW, this.timetableCanvasHeight, x, y);
    if (slot) this.openTimetableEntry(EasEventType.CLASS, slot);
  }

  private openCourseCard(key: string): void {
    if (!this.canOpenSheet() || this.currentTimetable === undefined || this.timetableAnimating) {
      return;
    }
    const card: TimetableCardSurface | undefined = this.timetableCardSurfaces.find(
      (item: TimetableCardSurface): boolean => item.key === key);
    if (card === undefined) {
      return;
    }
    this.openEventDetail(card.eventIds[0], this.paneWidth() > 0);
  }

  private openPaneTasks(event: EasEventItem, subjectId: string, taskId: string): void {
    if (!this.canOpenSheet() || event.id !== this.paneCourse?.id || this.timetableAnimating) return;
    this.paneTaskEvent = event;
    this.paneTaskSubject = subjectId;
    this.paneTaskId = taskId;
    this.openAcademicPanel(5);
  }

  private openEventDetail(id: string | undefined, inPane: boolean = false): void {
    if (!id || !this.canOpenSheet() || this.currentTimetable === undefined) return;
    const event = this.timetableEvents.find((item: EasEventItem): boolean => item.id === id &&
      (item.timetableId === this.currentTimetable?.id ||
        (this.timeline !== undefined && (this.currentTab === TAB_TODAY || item.type === EasEventType.EXAM ||
          item.type === EasEventType.OTHER))));
    if (event && event.type === EasEventType.OTHER) {
      void this.showPersonalEvent(event);
      return;
    }
    if (event !== undefined && (event.type === EasEventType.CLASS || event.type === EasEventType.EXAM)) {
      if (inPane) {
        this.panePickedId = event.id;
        this.paneCourse = event;
        return;
      }
      this.courseColorEditing = false;
      this.selectedCourse = event;
      this.courseSheetOpen = true;
      this.activeSheetVisible = true;
    }
  }

  private personalEventOpen: boolean = false;

  private async showPersonalEvent(event: EasEventItem): Promise<void> {
    if (this.personalEventOpen || !this.pageVisible || event.type !== EasEventType.OTHER) return;
    this.personalEventOpen = true;
    const ui = this.getUIContext().getPromptAction();
    const booking = event.id.startsWith('library-booking-');
    const details = EasTimeTools.printDate(event.from) + ' ' + EasTimeTools.printTime(event.from) + ' – ' +
      EasTimeTools.printTime(event.to) + (event.place ? '\n' + event.place : '') +
      (!booking && (event.personalReminderMinutes ?? -1) > 0 ?
        '\n' + personalReminderLabel(event.personalReminderMinutes ?? -1) + '提醒' : '');
    try {
      const answer = await ui.showDialog({
        title: event.name, message: details,
        buttons: [{ text: '关闭', color: $r('app.color.hita_text_secondary') },
          { text: booking ? '打开图书馆' : '编辑日程', color: $r('app.color.hita_primary') },
          { text: '移除日程', color: $r('app.color.hita_error') }]
      });
      if (!this.pageVisible || !this.canOpenSheet()) return;
      if (answer.index === 1) {
        this.returningFromCourseEditor = true;
        try {
          if (booking) await this.getUIContext().getRouter().pushUrl({ url: 'pages/ShenzhenLibraryPage' });
          else await this.getUIContext().getRouter().pushUrl({ url: 'pages/AddEventPage',
            params: { id: event.id, type: 'OTHER', timetableId: event.timetableId } });
        } catch (_) {
          this.returningFromCourseEditor = false;
          ui.showToast({ message: '无法打开，请重试' });
        }
      } else if (answer.index === 2) {
        const confirm = await ui.showDialog({
          title: '移除“' + event.name + '”？', message: booking ? '仅移除本机日程，馆方预约保留。' : details,
          buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') },
            { text: '移除', color: $r('app.color.hita_error') }]
        });
        if (confirm.index !== 1 || !this.pageVisible) return;
        try {
          await RdbHelper.getInstance().deleteEvent(event.id, event);
        } catch (_) {
          ui.showToast({ message: '日程已变化或无法移除，请刷新核对' });
        }
        if (this.pageVisible) await this.refreshSummaries(true);
      }
    } catch (_) { /* 对话框通过返回手势关闭。 */ }
    finally { this.personalEventOpen = false; }
  }

  private async confirmSkipCourse(event: EasEventItem): Promise<void> {
    const tab: number = this.currentTab;
    if (this.skippingCourse || !this.pageVisible || (tab !== TAB_TIMETABLE && tab !== TAB_TODAY) ||
      !this.activeSheetVisible || !this.courseSheetOpen || this.selectedCourse?.id !== event.id ||
      event.type !== EasEventType.CLASS || (tab === TAB_TIMETABLE && this.currentTimetable?.id !== event.timetableId)) {
      return;
    }
    const card: TimetableCardSurface | undefined = tab === TAB_TIMETABLE ? this.timetableCardSurfaces.find(
      (item: TimetableCardSurface): boolean => item.eventIds.indexOf(event.id) >= 0) : undefined;
    if (tab === TAB_TIMETABLE && card === undefined) {
      return;
    }
    this.skippingCourse = true;
    this.summaryRequestGeneration++;
    const sheetGeneration: number = this.sheetRequestGeneration;
    const week: number = this.timetableWeek;
    const ids: string[] = card === undefined ?
      (event.displayParts?.map((part: EasEventItem): string => part.id) ?? [event.id]) : card.eventIds.slice();
    let confirmed: boolean = false;
    let deleted: boolean = false;
    try {
      const result = await this.getUIContext().getPromptAction().showDialog({
        title: event.displayParts ? '确定要翘掉整段连堂课吗？' : '确定要翘掉这节课吗？',
        buttons: [
          { text: '我去上课', color: $r('app.color.hita_text_secondary') },
          { text: '我意已决', color: $r('app.color.hita_error') }
        ]
      });
      if (result.index !== 1 || sheetGeneration !== this.sheetRequestGeneration ||
        !this.pageVisible || this.currentTab !== tab || !this.activeSheetVisible ||
        (tab === TAB_TIMETABLE && (this.currentTimetable?.id !== event.timetableId || this.timetableWeek !== week))) {
        return;
      }
      confirmed = true;
      await RdbHelper.getInstance().deleteClassOccurrences(ids, event.timetableId);
      deleted = true;
      this.courseSkipAnimating = true;
      // Keep the rendered card alive until its snapshot has finished dissolving.
      this.timetableEvents = this.timetableEvents.filter((item: EasEventItem): boolean => ids.indexOf(item.id) < 0);
      this.todayItems = this.todayItems.filter((item: EasEventItem): boolean => ids.indexOf(item.id) < 0);
      this.updateTodayHighlights();
      this.timelineText = this.todayItems.length === 0 ? '今日暂无安排' :
        '今日 ' + this.todayItems.length.toString() + ' 项安排';
      await this.closeCourseSheetBeforeSkip();
      if (card !== undefined && this.pageVisible && this.currentTab === TAB_TIMETABLE && this.timetableWeek === week &&
        this.currentTimetable?.id === event.timetableId) {
        await this.courseDeleteEffects.play([card.key]);
      }
      this.courseSkipAnimating = false;
      this.drawTimetableNow();
      if (this.pageVisible) {
        const name: string = event.name.trim().length === 0 || event.name === 'NULL' ? '未命名课程' : event.name;
        this.getUIContext().getPromptAction().showToast({
          message: '这节' + name + '如奶油般化开了。', duration: 3500
        });
      }
    } catch (_) {
      // Dismissing the dialog is cancellation; only a confirmed write can fail.
      if (confirmed && this.pageVisible && !deleted && this.activeSheetVisible &&
        sheetGeneration === this.sheetRequestGeneration) {
        this.getUIContext().getPromptAction().showToast({ message: '未能翘掉这节课，请重试' });
      }
    } finally {
      this.courseSkipAnimating = false;
      this.skippingCourse = false;
      if (deleted) {
        this.drawTimetableNow();
        NextClassWidgetService.scheduleRefresh();
        if (this.classReminderEnabled) {
          try {
            const host: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
            await ClassReminderScheduler.sync(host);
          } catch (_) {
            console.warn('Failed to update class reminders after skipping a lesson');
          }
        }
      }
      if (this.pageVisible) {
        await this.refreshSummaries(true).catch(() => {});
      }
    }
  }

  private closeCourseSheetBeforeSkip(): Promise<void> {
    if (!this.courseSheetOpen || !this.pageVisible) {
      return Promise.resolve();
    }
    return new Promise<void>((resolve: () => void) => {
      this.courseSheetDismissed = resolve;
      this.courseSheetDismissTimer = setTimeout(() => this.finishCourseSheetDismissal(), 650);
      this.closeActiveSheet();
    });
  }

  private finishCourseSheetDismissal(): void {
    clearTimeout(this.courseSheetDismissTimer);
    this.courseSheetDismissTimer = -1;
    const finish: (() => void) | undefined = this.courseSheetDismissed;
    this.courseSheetDismissed = undefined;
    if (finish !== undefined) {
      finish();
    }
  }

  private async saveCourseColor(event: EasEventItem, color: number): Promise<void> {
    const isExam: boolean = event.type === EasEventType.EXAM;
    if (isExam) {
      await RdbHelper.getInstance().saveExamColor(event.id, event.timetableId, color);
    } else {
      await RdbHelper.getInstance().saveCourseColor(event.subjectId, event.timetableId, color);
    }
    // Update every week without resetting the currently viewed week.
    for (const item of this.timetableEvents) {
      if (item.timetableId === event.timetableId && (isExam ? item.id === event.id :
        item.type !== EasEventType.EXAM && item.subjectId === event.subjectId)) {
        item.color = color;
      }
    }
    this.timetableEvents = this.timetableEvents.slice();
    this.drawTimetableNow();
    if (this.selectedCourse?.id === event.id && this.activeSheetVisible) {
      this.selectedCourse = this.timetableEvents.find((item: EasEventItem) => item.id === event.id);
      this.courseColorEditing = false;
    }
  }

  private eventDetailEndTime(event: EasEventItem): number {
    if (event.to > event.from) {
      return event.to;
    }
    if (this.currentTimetable !== undefined) {
      const span = timetableEventSpan(this.currentTimetable, event, this.currentTimetable.getWeekNumber(event.from));
      if (span !== undefined && span.to > span.from) {
        return span.to;
      }
    }
    return event.from + 60 * 60 * 1000;
  }

  private courseProgressText(event: EasEventItem): string {
    const instances: EasEventItem[] = this.timetableEvents.filter((item: EasEventItem): boolean =>
      item.type === EasEventType.CLASS && item.subjectId === event.subjectId);
    instances.sort((a: EasEventItem, b: EasEventItem): number => a.from - b.from);
    let index: number = 0;
    for (let i: number = 0; i < instances.length; i++) {
      if (instances[i].id === event.id) {
        index = i + 1;
        break;
      }
    }
    return index > 0 ? '第 ' + index.toString() + ' / ' + instances.length.toString() + ' 次课' :
      '共 ' + instances.length.toString() + ' 次课';
  }

  private static courseDateText(timestamp: number): string {
    const date: Date = new Date(timestamp);
    return date.getFullYear().toString() + '年' + (date.getMonth() + 1).toString() + '月' +
      date.getDate().toString() + '日 · ' + DOW_FULL[EasTimeTools.getDow(timestamp)];
  }

  private static coursePeriodText(event: EasEventItem): string {
    if (event.fromNumber <= 0 || event.lastNumber <= 0) {
      return '未记录节次';
    }
    return event.fromNumber === event.lastNumber ? '第 ' + event.fromNumber.toString() + ' 节' :
      '第 ' + event.fromNumber.toString() + ' - ' + event.lastNumber.toString() + ' 节';
  }

  private resetTimetableAnimationState(): void {
    this.distantWeekTransition = false;
    this.timetableAnimationDuration = 0;
    this.timetableDragOffset = 0;
    this.timetableAnimating = false;
    this.timetableAnimationTimer = -1;
  }

  private weekContentOpacity(): number {
    if (!this.distantWeekTransition) return 1;
    return 1 - Math.min(1, Math.abs(this.timetableDragOffset) / this.timetableDragLimit());
  }

  private animateTimetableSnapBack(): void {
    // A tap can cancel the pan recognizer without ever moving the week.
    if (this.timetableAnimating || this.timetableDragOffset === 0) {
      return;
    }
    this.timetableAnimating = true;
    this.timetableAnimationDuration = TIMETABLE_SLIDE_MS;
    this.timetableDragOffset = 0;
    this.timetableAnimationTimer = setTimeout(() => {
      this.resetTimetableAnimationState();
    }, TIMETABLE_SLIDE_MS + 20);
  }

  private animateTimetableWeek(delta: number): void {
    if (this.timetableAnimating) {
      return;
    }
    this.timetableAnimating = true;
    const width = this.timetableDragLimit();
    const exitOffset = delta > 0 ? -width : width;
    this.distantWeekTransition = Math.abs(delta) > 1;
    this.timetableAnimationDuration = TIMETABLE_SLIDE_MS;
    this.timetableDragOffset = exitOffset;
    if (this.distantWeekTransition) {
      // Reposition invisibly between the outgoing and incoming slides.
      this.timetableAnimationTimer = setTimeout(() => {
        this.timetableAnimationDuration = 0;
        this.shiftTimetableWeek(delta);
        this.timetableDragOffset = -exitOffset;
        this.timetableAnimationTimer = setTimeout(() => {
          this.timetableAnimationDuration = TIMETABLE_SLIDE_MS;
          this.timetableDragOffset = 0;
          this.timetableAnimationTimer = setTimeout(() => {
            this.resetTimetableAnimationState();
          }, TIMETABLE_SLIDE_MS + 20);
        }, 20);
      }, TIMETABLE_SLIDE_MS + 10);
      return;
    }
    // The destination already fills the viewport. Recenter all three slots without an entry animation.
    this.timetableAnimationTimer = setTimeout(() => {
      this.resetTimetableAnimationState();
      this.shiftTimetableWeek(delta);
    }, TIMETABLE_SLIDE_MS + 10);
  }

  private handleTimetablePanUpdate(event: GestureEvent): void {
    if (this.timetableAnimating || this.skippingCourse) {
      return;
    }
    const width: number = this.timetableDragLimit();
    this.timetableAnimationDuration = 0;
    const min = this.weekInRange(1) ? -width : 0;
    const max = this.weekInRange(-1) ? width : 0;
    this.timetableDragOffset = Math.max(min, Math.min(max, event.offsetX));
  }

  private handleTimetablePanEnd(event: GestureEvent): void {
    if (this.timetableAnimating || this.skippingCourse) {
      return;
    }
    const width: number = this.timetableDragLimit();
    const offset: number = event.offsetX;
    const fling: boolean = Math.abs(offset) >= TIMETABLE_FLING_MIN_OFFSET &&
      Math.abs(event.velocityX) >= TIMETABLE_FLING_VELOCITY && event.velocityX * offset > 0;
    const committed: boolean = fling || Math.abs(offset) >= width * TIMETABLE_SWIPE_RATIO;
    if (committed && offset < 0 && this.weekInRange(1)) {
      this.animateTimetableWeek(1);
    } else if (committed && offset > 0 && this.weekInRange(-1)) {
      this.animateTimetableWeek(-1);
    } else if (Math.abs(offset) > 0) {
      this.animateTimetableSnapBack();
    } else {
      this.resetTimetableAnimationState();
    }
  }

  private selectTab(index: number): void {
    if (index === this.currentTab) {
      return;
    }
    this.closeActiveSheet();
    this.stopTimetableMarquee();
    this.currentTab = index;
    if (index === TAB_TIMETABLE) {
      this.courseDeleteEffects.resume();
      // Tabs keeps the canvas alive. Reuse it until data, date or layout changes.
      this.startTimetableMarquee();
    } else {
      this.courseDeleteEffects.pause();
      this.finishCourseSheetDismissal();
    }
  }

  private finishTabAnimation(index: number): void {
    this.tabTransitionRunning = false;
    this.selectTab(index);
    this.selectedNav = index;
    // Also resume after a cancelled swipe, where onChange may not fire.
    this.startTimetableMarquee();
    if (this.pendingLearningTask) this.openPendingLearningTask();
  }

  private dockPageInset(): number {
    return this.railMode() ? this.navBarInset : 64 + this.navBarInset;
  }

  private timetableScrollEndInset(): number {
    // Floating week controls overlay the grid; only the dock and system inset take up space.
    return this.navBarInset + (this.railMode() ? 0 : DOCK_ACTION_SIZE + HitaDesign.spaceSm);
  }

  private railMode(): boolean {
    return dockRailMode(this.homeWidth, this.homeHeight - this.statusBarInset - this.navBarInset,
      deviceInfo.deviceType === 'tablet', this.foldRailPanel !== FoldRailPanel.None);
  }

  private fixedRightRail(): boolean {
    return this.foldRailPanel === FoldRailPanel.LargeInner && this.railMode();
  }

  private railFollowsHand(): boolean {
    return this.foldRailPanel === FoldRailPanel.CompactWide && this.railMode();
  }

  private railOnRight(): boolean {
    return this.fixedRightRail() || (this.railFollowsHand() && this.railRight);
  }

  /** Equal gutter on both edges in rail mode, so content stays put when the rail switches sides. */
  private railGutter(): number {
    return this.railMode() ? DOCK_RAIL_INSET : 0;
  }

  private tabletColumns(): boolean {
    return deviceInfo.deviceType === 'tablet' &&
      this.homeWidth - 2 * this.railGutter() >= HitaDesign.tabletTwoColumnWidth;
  }

  private homeContentLimit(): number {
    return this.tabletColumns() ? HitaDesign.tabletContentMaxWidth : HitaDesign.contentMaxWidth;
  }

  private homeHeaderLimit(): Length {
    return deviceInfo.deviceType === 'tablet' ? this.homeContentLimit() : '100%';
  }

  /**
   * Move the evening and return buttons out of the grid when they fit below the rail.
   */
  private floatingActionsInGutter(): boolean {
    if (!this.railMode()) return false;
    const content: number = this.homeHeight - this.statusBarInset - this.navBarInset;
    const belowRail: number = (content - DOCK_WIDTH) / 2;
    // Both controls stacked (20 vp lift + 48 vp button + gap) must clear the rail with 8 vp to spare.
    return belowRail >= 20 + 48 + FLOATING_ACTION_GAP + 8;
  }

  private availablePaneWidth(): number {
    if (!this.currentTimetable) return 0;
    if (this.hinge && !this.hinge.horizontal) return this.homeWidth - this.hinge.end;
    return timetablePaneWidth(deviceInfo.deviceType === 'tablet', this.timetableInner || !!this.hinge,
      Math.max(0, this.homeWidth - this.railGutter() * 2), this.homeHeight - this.statusBarInset - this.navBarInset,
      this.homeWidth > this.homeHeight);
  }

  private paneWidth(): number {
    // Only a vertical crease requires keeping the sidebar open.
    return this.paneHidden && (!this.hinge || this.hinge.horizontal) ? 0 : this.availablePaneWidth();
  }

  private paneSpace(): number {
    if (this.hinge && !this.hinge.horizontal && this.currentTimetable) return this.homeWidth - this.hinge.start;
    const width = this.paneWidth();
    return width > 0 ? width + HitaDesign.gap : 0;
  }

  private adaptiveGridWidth(): number {
    return deviceInfo.deviceType === 'tablet' || this.paneWidth() > 0 ? this.timetableAreaW : 0;
  }

  private wideWeekHeader(): boolean {
    return this.tabletColumns() && this.homeWidth - this.railGutter() * 2 - this.paneSpace() >= 760;
  }

  /** Keep all three week layers, their hit targets and the date header on the same measured axis. */
  private railContentWidth(): Length {
    return this.railMode() || this.paneSpace() > 0 ?
      Math.max(0, this.homeWidth - this.railGutter() * 2 - this.paneSpace()) : '100%';
  }

  private static readFoldRailPanel(): FoldRailPanel {
    try {
      if (!screenDisplay.isFoldable()) return FoldRailPanel.None;
      const status: screenDisplay.FoldStatus = screenDisplay.getFoldStatus();
      if (status === screenDisplay.FoldStatus.FOLD_STATUS_EXPANDED_WITH_SECOND_EXPANDED) return FoldRailPanel.LargeInner;
      if (status !== screenDisplay.FoldStatus.FOLD_STATUS_EXPANDED ||
        screenDisplay.getFoldDisplayMode() !== screenDisplay.FoldDisplayMode.FOLD_DISPLAY_MODE_FULL) {
        return FoldRailPanel.None;
      }
      const screen: screenDisplay.Display = screenDisplay.getDefaultDisplaySync();
      if (!dockWideFoldScreen(screen.width, screen.height)) return FoldRailPanel.None;
      const shortEdgeVp = Math.min(screen.width, screen.height) / screen.densityPixels;
      return shortEdgeVp >= DOCK_RAIL_MIN_TABLET_WIDTH ? FoldRailPanel.LargeInner : FoldRailPanel.CompactWide;
    } catch (_) {
      return FoldRailPanel.None;
    }
  }

  private onHomeArea(area: Area): void {
    this.homeWidth = Number(area.width);
    this.homeHeight = Number(area.height);
    this.syncDockLayout();
  }

  /** Let the inner screen turn with the hinge while respecting the system rotation lock. */
  private syncFoldRotation(): void {
    if (deviceInfo.deviceType !== 'phone' || !canIUse('SystemCapability.WindowManager.WindowManager.Core')) return;
    const enable = this.pageVisible && this.currentTab === TAB_TIMETABLE &&
      (this.timetableInner || this.hinge !== undefined);
    if (enable === this.foldRotationActive) return;
    try {
      const host = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const main = host.windowStage.getMainWindowSync();
      const normal = window.Orientation.UNSPECIFIED;
      const flexible = window.Orientation.AUTO_ROTATION_RESTRICTED;
      if (main.getPreferredOrientation() !== (enable ? normal : flexible)) {
        this.foldRotationActive = false;
        return;
      }
      this.foldRotationActive = enable;
      void main.setPreferredOrientation(enable ? flexible : normal).catch(() => {
        if (this.foldRotationActive === enable) this.foldRotationActive = !enable;
      });
    } catch (_) {
      // A closing window can no longer accept orientation changes.
    }
  }

  private syncDockLayout(): void {
    this.foldRailPanel = Home.readFoldRailPanel();
    this.timetableInner = timetableInnerScreen();
    this.hinge = timetableHinge(this.homeWidth, this.homeHeight);
    this.syncFoldRotation();
    const following: boolean = this.railFollowsHand();
    if (following !== this.railWasFollowing) {
      this.railGeneration++;
      this.railRight = dockRailOnRight(this.dockSide);
      this.railShift = 0;
    }
    this.railWasFollowing = following;
    this.placePhoneDock();
    // Re-evaluate whether this layout follows the grip when the window changes.
    if (this.pageVisible) this.startDockHandedness();
  }

  private dockTab(icon: Resource, label: string, index: number): BottomTabBarStyle {
    const normal: SymbolGlyphModifier = new SymbolGlyphModifier(icon);
    normal.fontSize(HitaDesign.iconMd);
    normal.fontColor([$r('sys.color.ohos_id_color_text_secondary')]);
    const selected: SymbolGlyphModifier = new SymbolGlyphModifier(icon);
    selected.fontSize(HitaDesign.iconMd);
    selected.fontColor([$r('sys.color.ohos_id_color_text_primary')]);
    const symbol: TabBarSymbol = {
      normal: normal,
      selected: selected
    };
    return BottomTabBarStyle.of(symbol, label)
      .layoutMode(LayoutMode.VERTICAL)
      .labelStyle({
        font: { size: HitaDesign.dockLabel, weight: FontWeight.Medium },
        selectedColor: $r('sys.color.ohos_id_color_text_primary'),
        unselectedColor: $r('sys.color.ohos_id_color_text_secondary')
      });
  }

  private timetableHeaderMonth(side: number): string {
    if (this.currentTimetable === undefined) {
      return '';
    }
    const monday: Date = new Date(this.pageMonday(side));
    return (monday.getMonth() + 1).toString() + '月';
  }

  private timetableHeaderDate(dayIndex: number, side: number): string {
    if (this.currentTimetable === undefined) {
      return '';
    }
    const date = new Date(this.pageMonday(side) + dayIndex * DAY_MS);
    return this.wideWeekHeader() ? (date.getMonth() + 1) + '/' + date.getDate() : date.getDate().toString();
  }

  private timetableHeaderIsToday(dayIndex: number, side: number = 0): boolean {
    if (this.currentTimetable === undefined) {
      return false;
    }
    return EasTimetable.mondayMsOf(this.nowTick) === this.pageMonday(side) &&
      EasTimetable.dowOfMs(Date.now()) === dayIndex + 1;
  }

  /** Zero-based today column for the shown week, or -1 when the week is not current. */
  private timetableTodayColumn(): number {
    if (this.currentTimetable === undefined || this.timetableAreaW <= TIMETABLE_GUTTER_WIDTH) {
      return -1;
    }
    for (let dayIndex = 0; dayIndex < 7; dayIndex++) {
      if (this.timetableHeaderIsToday(dayIndex)) {
        return dayIndex;
      }
    }
    return -1;
  }

  private timetableTodayColumnWidth(): number {
    return Math.max(0, (this.timetableAreaW - TIMETABLE_GUTTER_WIDTH) / 7);
  }

  /**
   * The column stays pinned to the date header's bottom edge and ends at the
   * last hour line; overscroll stretches it instead of opening a gap.
   */
  private timetableTodayMaskVisibleHeight(): number {
    const gridBottom: number = Math.min(this.timetableCanvasHeight - 4,
      TIMETABLE_GRID_TOP_PADDING + this.timetableAxis.hours() * this.timetableAxis.hourHeight(this.timetableCanvasHeight));
    return Math.max(0, gridBottom - this.timetableScrollY);
  }

  private timetableCampusTerm(): string {
    const campus: string = this.sessionInfo === undefined ? '' : Home.campusName(this.sessionInfo.campus);
    if (this.holidayWeek()) return campus || '非教学周';
    if (this.currentTimetable === undefined) {
      return campus.length > 0 ? campus : '当前学期';
    }
    return (campus.length > 0 ? campus + ' · ' : '') + this.currentTimetable.name;
  }

  private onTimetableArea(w: number, h: number): void {
    this.timetableAreaW = w;
    this.timetableAreaH = h;
    this.drawTimetableNow();
  }

  private updateEveningCourseHint(): void {
    if (!this.timetableDisplay.eveningHint || this.currentTimetable === undefined || this.timetableAreaH <= 0) {
      this.showEveningCourseHint = false;
      return;
    }
    const weekEvents = eventsOfWeek(this.currentTimetable, this.timetableEvents, this.timetableWeek);
    const maxOffset = Math.max(0,
      this.timetableChromeH + this.timetableCanvasHeight + this.timetableScrollEndInset() - this.timetableAreaH);
    this.showEveningCourseHint = eveningHintVisible(hasEveningCourse(weekEvents),
      this.timetableScroller.currentOffset().yOffset, maxOffset);
  }

  private hasTimetableBackground(): boolean {
    return this.timetableBgUri.length > 0;
  }

  private onTimetableBackgroundTap(): void {
    if (this.timetableBackgroundBusy) return;
    this.getUIContext().getPromptAction().showActionMenu({
      title: '时间表壁纸',
      buttons: [
        { text: '选择图片作为壁纸', color: COLOR_PRIMARY },
        { text: '选择视频作为动态壁纸', color: COLOR_PRIMARY },
        { text: '移除壁纸', color: $r('app.color.hita_error_e53935') }
      ]
    }).then((ret) => {
      if (ret.index === 0 || ret.index === 1) {
        void this.pickTimetableBackground(ret.index === 1);
      } else if (ret.index === 2) {
        this.removeTimetableBackground();
      }
    }).catch(() => {});
  }

  private async cropPhoto(uri: string, path: string, avatar: boolean, current: () => boolean): Promise<boolean> {
    return PhotoCrop.write(uri, path, avatar, (preview, aspect) => {
      return new Promise<CropBox | undefined>((resolve) => {
        if (!current() || this.photoCropDialog) {
          resolve(undefined);
          return;
        }
        this.photoCropDialog = new CustomDialogController({
          builder: PhotoCropDialog({
            dismissCrop: (): void => { this.photoCropDialog?.close(); },
            preview: preview, aspect: aspect, avatar: avatar,
            frame: avatar ? 1 : this.timetableViewportW / this.timetableViewportH,
            maskDepth: this.timetableMaskDepth,
            finish: (box?: CropBox) => {
              this.photoCropDialog = undefined;
              resolve(current() ? box : undefined);
            }
          }),
          customStyle: true, autoCancel: true, alignment: DialogAlignment.Center
        });
        try { this.photoCropDialog.open(); } catch (error) {
          this.photoCropDialog = undefined;
          throw new Error(String(error));
        }
      });
    });
  }

  private async pickTimetableBackground(video: boolean = false): Promise<void> {
    if (this.timetableBackgroundBusy) return;
    this.timetableBackgroundBusy = true;
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const background = await TimetableBackgroundStore.pickAndSave(ctx, video,
        (uri, path) => this.cropPhoto(uri, path, false, () => this.pageVisible));
      if (background === undefined) return;
      this.timetableVideoUri = '';
      this.timetableVideoFailed = false;
      this.timetableBgUri = TimetableBackgroundStore.toDisplayUri(background.imagePath);
      this.timetableFadeOpacity = 0;
      await this.loadTimetableWallpaperColors(background.imagePath);
      this.timetableVideoUri = background.videoPath ? 'file://' + background.videoPath : '';
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({
        message: video ? '视频导入失败，请检查可用空间或尝试设备支持的视频格式' : '选择图片失败'
      });
    } finally {
      this.timetableBackgroundBusy = false;
    }
  }

  private removeTimetableBackground(): void {
    const ctx: common.Context = this.getUIContext().getHostContext() as common.Context;
    TimetableBackgroundStore.remove(ctx);
    this.timetableVideoUri = '';
    this.timetableVideoFailed = false;
    this.timetableBgUri = '';
    this.timetableWallpaperGeneration++;
    this.timetableWallpaperPixels = undefined;
    this.timetableBackdropKey = '';
    this.drawTimetableNow();
  }

  private async setTimetableTextColor(color: string): Promise<void> {
    await TimetableSelectionStore.getInstance().saveTextColor(color);
    this.timetableTextColor = color;
    this.drawTimetableNow();
  }

  private async saveTimetableDisplay(options: TimetableDisplayOptions): Promise<void> {
    const store = TimetableDisplayStore.getInstance();
    await store.init(this.getUIContext().getHostContext() as common.Context);
    await store.save(options);
    this.timetableDisplay = options.copy();
    this.timetableMaskDepth = options.wallpaperMask;
    this.drawTimetableNow();
  }

  private returningFromCourseEditor: boolean = false;

  private openTimetableEntry(type: EasEventType, slot?: TimetableSlot): void {
    if (!this.canOpenSheet()) return;
    if (this.holidayWeek()) {
      this.getUIContext().getPromptAction().showToast({ message: '假期没有对应学期，请在课表管理中选择课表添加' });
      return;
    }
    if (this.currentTimetable === undefined) {
      this.getUIContext().getPromptAction().showToast({ message: '请先新建或导入课表' });
      return;
    }
    const entry: TimetableEntryDraft = { type, timetableId: this.currentTimetable.id, week: this.timetableWeek };
    if (slot) entry.slot = slot;
    this.timetableEntry = entry;
    this.activeSheetVisible = true;
  }

  private canOpenSheet(): boolean {
    return !this.skippingCourse && this.pageVisible && !this.tabTransitionRunning && !this.activeSheetVisible &&
      !this.sessionSheetOpen && !this.courseSheetOpen && this.timetableEntry === undefined &&
      !this.calendarExportSheetOpen && !this.timetableDisplayOpen && !this.widgetBackgroundSheetOpen &&
      !this.importTimetableSheetOpen && !this.academicPanelOpen && !this.backupSheetOpen;
  }

  private closeActiveSheet(): void {
    if ((this.backupSheetOpen && this.backupBusy) || this.learningBusy || this.importPanelBusy) return;
    // Invalidate pending reads immediately, but retain content until the exit animation ends.
    this.sheetRequestGeneration++;
    if (!this.sessionSheetOpen) this.sessionSheetLoading = false;
    this.activeSheetVisible = false;
  }

  private openWidgetBackgroundSheet(): void {
    if (!this.canOpenSheet()) {
      return;
    }
    this.widgetBackgroundDirty = false;
    this.widgetBackgroundBusy = false;
    this.widgetBackgroundSheetOpen = true;
    this.activeSheetVisible = true;
  }

  private openImportTimetableSheet(): void {
    if (!this.canOpenSheet()) {
      return;
    }
    this.importTimetableSheetOpen = true;
    this.activeSheetVisible = true;
  }

  private openBackupSheet(): void {
    if (!this.canOpenSheet()) return;
    this.backupSheetOpen = true;
    this.activeSheetVisible = true;
  }

  private openAcademicPanel(kind: number): void {
    if (!this.canOpenSheet() || ![1, 2, 3, 4, 5, 7, 9].includes(kind)) {
      return;
    }
    this.academicPanelKind = kind;
    this.academicPanelOpen = true;
    this.activeSheetVisible = true;
    if (kind === 7) this.updateHomeKeyboardAvoidMode();
  }

  private onPendingLearningTaskChanged(): void { this.openPendingLearningTask(); }

  private onSharedEventChanged(): void {
    if (this.pageVisible && this.currentTimetable) void this.refreshSummaries(true);
  }

  private openPendingLearningTask(): void {
    if (!this.remindersReady || !this.pageVisible || !this.pendingLearningTask) return;
    // An already-mounted task panel observes the request itself, including warm launches.
    if (this.canOpenSheet()) {
      this.openAcademicPanel(5);
    } else if (this.activeSheetVisible && !(this.academicPanelOpen && this.academicPanelKind === 5) &&
      !this.linkedTaskSheetExiting) {
      // Keep an unrelated sheet (and its inputs) underneath the desktop request.
      this.linkedTaskSheetVisible = true;
    }
  }

  private springBackWidgetBackgroundSheet(): void {
    const springBack: (() => void) | undefined = this.widgetBackgroundSpringBack;
    this.widgetBackgroundSpringBack = undefined;
    springBack?.();
  }

  private confirmWidgetBackgroundDismiss(dismiss: () => void): void {
    if (this.widgetBackgroundBusy) {
      this.springBackWidgetBackgroundSheet();
      return;
    }
    if (!this.widgetBackgroundDirty) {
      this.widgetBackgroundSpringBack = undefined;
      dismiss();
      return;
    }
    if (this.widgetBackgroundConfirmDismiss === undefined) {
      this.springBackWidgetBackgroundSheet();
      return;
    }
    this.widgetBackgroundConfirmDismiss(dismiss, () => this.springBackWidgetBackgroundSheet());
  }

  private requestCalendarExport(): void {
    if (this.calendarExporting || !this.canOpenSheet()) {
      return;
    }
    if (this.currentTimetable === undefined) {
      this.getUIContext().getPromptAction().showToast({ message: '请先新建或导入课表' });
      return;
    }
    // Keep the confirmed target stable if the current selection refreshes.
    this.calendarExportTimetable = this.currentTimetable;
    this.calendarExportSyncEnabled = this.calendarSyncEnabled;
    this.calendarExportSheetOpen = true;
    this.activeSheetVisible = true;
  }

  private cancelCalendarExport(): void {
    if (this.calendarExportSheetOpen) {
      this.closeActiveSheet();
    }
  }

  private async exportToCalendar(): Promise<void> {
    const timetable: EasTimetable | undefined = this.calendarExportTimetable;
    if (this.calendarExporting || !this.calendarExportSheetOpen || !this.activeSheetVisible ||
      timetable === undefined) {
      return;
    }
    const enabled: boolean = this.calendarExportSyncEnabled;
    this.calendarExporting = true;
    this.closeActiveSheet();
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (enabled) {
        const result: CalendarExportResult = await ScheduleSyncService.enable(ctx, timetable);
        this.getUIContext().getPromptAction().showToast({ message: result.success ? '已同步' : result.message });
      } else if (await CalendarSyncStore.getInstance().enabled(timetable.id)) {
        await ScheduleSyncService.disable(ctx, timetable.id);
        this.getUIContext().getPromptAction().showToast({ message: '已关闭同步' });
      }
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '日历同步设置失败，请稍后重试' });
    } finally {
      try {
        if (this.currentTimetable?.id === timetable.id) this.calendarSyncEnabled = await CalendarSyncStore.getInstance().enabled(timetable.id);
      } finally { this.calendarExporting = false; }
    }
  }

  async importTimetable(showToast: boolean = true): Promise<void> {
    if (this.importing) {
      return;
    }
    const ctx: common.Context = this.getUIContext().getHostContext() as common.Context;
    this.importing = true;
    this.importRequested = true;
    this.importMessage = '正在从教务系统读取课表…';
    this.importError = '';
    try {
      const result: EasImportResult = await EasTimetableImporter.importCurrent(ctx, undefined, undefined, undefined, undefined,
        undefined, undefined, showToast);
      if (result.success) {
        if (result.timetable !== undefined) {
          await TimetableSelectionStore.getInstance().save(result.timetable.id);
        }
        this.importMessage = result.message;
        if (showToast) {
          this.getUIContext().getPromptAction().showToast({ message: result.message });
        }
      } else if (result.needsWebBridge && this.canOpenSheet()) {
        this.importMessage = '';
        this.importError = '';
        this.openImportTimetableSheet();
      } else {
        this.importMessage = '';
        this.importError = result.message.length > 0 ? result.message : '导入课表失败';
        if (showToast) {
          this.getUIContext().getPromptAction().showToast({ message: this.importError });
        }
      }
    } catch (error) {
      const message: string = error instanceof Error ? error.message : String(error);
      this.importMessage = '';
      this.importError = EasUserMessages.fromError(message, '导入课表失败，请稍后重试');
      if (showToast) {
        this.getUIContext().getPromptAction().showToast({ message: this.importError });
      }
    } finally {
      this.importing = false;
      await this.refreshSummaries();
    }
  }

  private async openRecentTimetable(): Promise<void> {
    if (this.openingRecentTimetable) return;
    if (this.importing) {
      this.getUIContext().getPromptAction().showToast({ message: '课表正在准备，请稍候' });
      return;
    }
    this.openingRecentTimetable = true;
    try {
      await this.refreshSummaries();
      if (!this.pageVisible) return;
      // A previous automatic import may have failed. The explicit tap permits a retry.
      if (this.sessionInfo?.demoMode && this.recentTimetable === undefined) {
        await this.importTimetable();
        if (this.recentTimetable === undefined) return;
      }
      const timetable: EasTimetable | undefined = this.recentTimetable;
      if (timetable === undefined) {
        this.getUIContext().getPromptAction().showToast({ message: '暂无课表，请先导入课表' });
        return;
      }
      if (!this.pageVisible) return;
      await this.getUIContext().getRouter().pushUrl({
        url: 'pages/TimetableDetailPage', params: { 'timetableId': timetable.id }
      });
    } catch (_) {
      if (this.pageVisible) this.getUIContext().getPromptAction().showToast({ message: '无法打开课表，请重试' });
    } finally {
      this.openingRecentTimetable = false;
    }
  }

  private async onUpdateTableChanged(): Promise<void> {
    const table = this.currentTimetable;
    const id = table && EasTimetableImporter.isEasTimetable(table) ? table.id : '';
    if (this.updateTableId === id) return;
    this.updateTableId = id;
    this.pendingTimetableUpdate = undefined;
    this.updateSettingsExpanded = false;
    this.updateMode = TimetableUpdateMode.CONFIRM;
    if (!id) return;
    const mode = await TimetableUpdateStore.getInstance().loadMode(id);
    if (this.updateTableId === id && !this.updateModeSaving) this.updateMode = mode;
  }

  private async setUpdateMode(mode: TimetableUpdateMode): Promise<void> {
    const id = this.currentTimetable?.id;
    if (!id || this.updateModeSaving || this.timetableUpdateChecking || this.updateMode === mode) return;
    this.updateModeSaving = true;
    try {
      await TimetableUpdateStore.getInstance().saveMode(id, mode);
      if (this.currentTimetable?.id !== id) return;
      this.updateMode = mode;
      this.pendingTimetableUpdate = undefined;
    } catch (_) {
      this.updateToast('课表更新设置保存失败');
      return;
    } finally {
      this.updateModeSaving = false;
    }
    if (mode !== TimetableUpdateMode.MANUAL) void this.checkTimetableUpdate(true);
  }

  private updateToast(message: string): void {
    if (!this.pageVisible) return;
    try { this.getUIContext().getPromptAction().showToast({ message: message }); } catch (_) {}
  }

  /** 打开或回到首页时按当前课表设置检查，显式点击“检查更新”总是先预览。 */
  private async checkTimetableUpdate(force: boolean = false, manual: boolean = false): Promise<void> {
    const timetable = this.currentTimetable;
    if (this.timetableUpdateChecking || this.timetableUpdatePrompting || this.updateModeSaving || this.importing ||
      !timetable || !EasTimetableImporter.isEasTimetable(timetable) || (!manual && timetable.endTime < Date.now())) return;
    this.timetableUpdateChecking = true;
    try {
      const mode = await TimetableUpdateStore.getInstance().loadMode(timetable.id);
      if (this.currentTimetable?.id !== timetable.id || !this.pageVisible) return;
      this.updateMode = mode;
      if (!manual && mode === TimetableUpdateMode.MANUAL) return;
      if (!manual && this.pendingTimetableUpdate?.timetable.id === timetable.id) {
        this.promptTimetableUpdate();
        return;
      }
      this.pendingTimetableUpdate = undefined;
      const ctx = this.getUIContext().getHostContext() as common.Context;
      const update = await EasTimetableImporter.checkForUpdate(ctx, timetable,
        force || manual ? 0 : TIMETABLE_UPDATE_INTERVAL_MS, manual);
      if (this.currentTimetable?.id !== timetable.id || this.importing) return;
      if (!update) {
        if (manual) this.updateToast('未发现新的课表变动');
        return;
      }
      if (!manual && mode === TimetableUpdateMode.AUTO && update.canAutoApply() && this.canOpenSheet()) {
        await EasTimetableImporter.applyUpdate(ctx, update);
        this.updateToast('已自动更新课表，可在历史版本中查看');
        await this.refreshSummaries(true);
        return;
      }
      this.pendingTimetableUpdate = update;
      this.promptTimetableUpdate();
    } catch (error) {
      if (manual && this.currentTimetable?.id === timetable.id) {
        this.updateToast(EasUserMessages.fromError(error instanceof Error ? error.message : '', '检查课表失败，请稍后重试'));
      }
    } finally {
      this.timetableUpdateChecking = false;
    }
  }

  /** 页面空闲时弹出变化清单；正在操作弹层或切页时留到下次显示页面。 */
  private promptTimetableUpdate(): void {
    const update: EasTimetableUpdate | undefined = this.pendingTimetableUpdate;
    if (update === undefined || this.timetableUpdatePrompting || this.importing || !this.canOpenSheet()) {
      return;
    }
    this.pendingTimetableUpdate = undefined;
    if (this.currentTimetable?.id !== update.timetable.id) {
      return;
    }
    this.timetableUpdatePrompting = true;
    const ctx: common.Context = this.getUIContext().getHostContext() as common.Context;
    this.timetableUpdateDialog = new CustomDialogController({
      builder: TimetableUpdateDialog({
        changes: update.changes,
        conflicts: update.conflicts,
        reviewReason: update.reviewReason,
        title: update.changes.length ? '教务课表有更新' : '核对本地修改',
        applyLabel: update.changes.length ? '确认更新' : '采用所选',
        dismissLabel: update.changes.length ? '暂不更新' : '保留本地',
        onApply: async (selected: string[]) => {
          try {
            await EasTimetableImporter.applyUpdate(ctx, update, selected);
          } catch (error) {
            if (!EasTimetableImporter.isStaleUpdate(error as Error)) {
              throw error as Error;
            }
            // 检查之后课表又被改过：这份清单作废，按现在的课表重新比较。
            this.timetableUpdatePrompting = false;
            this.getUIContext().getPromptAction().showToast({ message: '课表刚有改动，正在重新比较' });
            void this.checkTimetableUpdate(true, true);
            return;
          }
          this.timetableUpdatePrompting = false;
          this.getUIContext().getPromptAction().showToast({ message: '课表已更新' });
          await this.refreshSummaries(true);
        },
        onDismiss: async () => {
          this.timetableUpdatePrompting = false;
          await EasTimetableImporter.dismissUpdate(ctx, update);
        }
      }),
      // 返回键关闭不算选择，下次检查仍会提醒。
      cancel: () => {
        this.timetableUpdatePrompting = false;
      },
      customStyle: true,
      autoCancel: false,
      alignment: DialogAlignment.Center
    });
    this.timetableUpdateDialog.open();
  }

  /** Edited courses keep their id; the key must change with every displayed field or the row is reused stale. */
  private static todayItemKey(event: EasEventItem): string {
    return [event.id, event.type, event.name, event.place, event.teacher, event.from.toString(),
      event.to.toString(), event.fromNumber.toString(), event.lastNumber.toString(), event.color.toString()]
      .join('\u0001');
  }

  private static eventColor(type: EasEventType): ResourceColor {
    if (type === EasEventType.CLASS) {
      return COLOR_CLASS;
    }
    if (type === EasEventType.EXAM) {
      return COLOR_EXAM;
    }
    if (type === EasEventType.TAG) {
      return COLOR_TAG;
    }
    return COLOR_OTHER;
  }

  private static defaultCanvasColor(type: EasEventType): number {
    if (type === EasEventType.EXAM) {
      return 0xFFB24B63;
    }
    if (type === EasEventType.OTHER) {
      return 0xFF4D7CC7;
    }
    if (type === EasEventType.TAG) {
      return 0xFF2F8F72;
    }
    return 0xFF2E86E8;
  }

  private completedTodayCount(): number {
    return this.todayItems.filter(event => event.to <= this.nowTick).length;
  }

  private static durationText(milliseconds: number): string {
    const totalMinutes: number = Math.max(0, Math.ceil(milliseconds / 60000));
    const hours: number = Math.floor(totalMinutes / 60);
    const minutes: number = totalMinutes % 60;
    return hours > 0 ? hours.toString() + '小时' + minutes.toString() + '分钟' :
      totalMinutes.toString() + '分钟';
  }

  private static greeting(now: number): string {
    const hour: number = new Date(now).getHours();
    if (hour < 5) return '夜深了';
    if (hour < 11) return '早上好';
    if (hour < 13) return '中午好';
    if (hour < 18) return '下午好';
    return '晚上好';
  }

  private currentWeekNumber(): number {
    if (this.timeline) return this.timeline.weekAt(this.nowTick);
    return this.currentTimetable !== undefined ? this.currentTimetable.getWeekNumber(this.nowTick) : -1;
  }

  /** 正在进行的安排优先。若待办将在下一项安排前截止，提前显示并允许直接打开。 */
  private heroDeadline(): LearningTask | undefined {
    const task = this.nextDeadlineToday;
    if (this.activeTodayEvent || !task) return undefined;
    return !this.nextTodayEvent || LearningTaskRules.deadline(task) < this.nextTodayEvent.from ? task : undefined;
  }

  private updateTodayDeadlines(): void {
    const now = this.nowTick;
    const remaining = this.todayTaskDeck.filter(task => LearningTaskRules.deadline(task) > now &&
      LearningTaskRules.group(task, now) === 1);
    this.nextDeadlineToday = remaining[0];
    this.remainingToday = remaining.length;
  }

  private heroEvent(): EasEventItem | undefined {
    return this.activeTodayEvent ?? this.nextTodayEvent;
  }

  private todayHeroHeight(): number {
    if (this.activeTodayEvent) return 196;
    return this.nextTodayEvent || this.heroDeadline() ? 180 : 156;
  }

  private heroTag(): string {
    if (this.heroDeadline()) return '今日截止';
    const event = this.heroEvent();
    if (!event) return this.todayItems.length ? '已结束' : '今天';
    if (event.type === EasEventType.EXAM) return this.activeTodayEvent ? '考试中' : '下一场考试';
    if (event.type === EasEventType.OTHER) return this.activeTodayEvent ? '进行中' : '下一项日程';
    return this.activeTodayEvent ? '上课中' : '下一节';
  }

  private heroTagTone(): HitaTagTone {
    return !this.activeTodayEvent && !this.heroDeadline() && this.nextTodayEvent?.type === EasEventType.EXAM ?
      HitaTagTone.PLAIN_ON_PRIMARY : HitaTagTone.ON_PRIMARY;
  }

  private heroIdleTitle(): string {
    if (!this.hasTimetable) return '先导入一份课表吧';
    return this.todayItems.length ? '今天的安排已结束' : '今天暂无安排';
  }

  private heroMinutesLeft(): number {
    const task = this.heroDeadline();
    if (task) return Math.max(0, Math.ceil((LearningTaskRules.deadline(task) - this.nowTick) / 60000));
    const event: EasEventItem | undefined = this.heroEvent();
    if (event === undefined) return 0;
    const target: number = this.activeTodayEvent ? event.to : event.from;
    return Math.max(0, Math.ceil((target - this.nowTick) / 60000));
  }

  private heroCountdownSuffix(): string {
    if (this.heroDeadline()) return ' 后截止';
    if (this.heroEvent()?.type === EasEventType.CLASS) return this.activeTodayEvent ? ' 后下课' : ' 后上课';
    return this.activeTodayEvent ? ' 后结束' : ' 后开始';
  }

  private tomorrowEvents(): EasEventItem[] {
    const day = new Date(this.nowTick);
    const start = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1).getTime();
    const end = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 2).getTime();
    return this.timetableEvents.filter((event: EasEventItem): boolean =>
      event.type !== EasEventType.TAG && event.to > event.from && event.from >= start && event.from < end)
      .sort((a: EasEventItem, b: EasEventItem): number => a.from - b.from);
  }

  private tomorrowText(): string {
    if (!this.hasTimetable) return '登录教务或手动创建课表';
    const events = this.tomorrowEvents();
    if (!events.length) return '明天暂无安排';
    return '明天 ' + events.length + ' 项 · ' + EasTimeTools.printTime(events[0].from) + ' ' + events[0].name;
  }

  private heroDetailAction(): (() => void) | undefined {
    const task = this.heroDeadline();
    if (task) return () => { AppStorage.setOrCreate('hita_learning_open_task', task.id); };
    const event: EasEventItem | undefined = this.heroEvent() ?? this.tomorrowEvents()[0];
    return event === undefined ? undefined : () => this.openEventDetail(event.id);
  }

  private heroSubtitle(): string {
    const task = this.heroDeadline();
    if (task) return Home.todayTaskSubtitle(task);
    const event = this.heroEvent();
    return (event && Home.placeTeacher(event)) || '地点未填写';
  }

  private heroTime(): string {
    const task = this.heroDeadline();
    if (task) return Home.todayTaskTime(task);
    const event = this.heroEvent();
    return event ? EasTimeTools.printTime(event.from) + ' - ' + EasTimeTools.printTime(event.to) : '';
  }

  private todayScheduleItems(): EasEventItem[] {
    return this.todayItems.filter((event: EasEventItem): boolean => event.type !== EasEventType.EXAM);
  }

  /** On a free day keep the summary and upcoming exam together, with tasks in the other column. */
  private todayAgendaOnRight(): boolean {
    return this.tabletColumns() && this.hasTimetable && this.todayItems.length > 0;
  }

  private todayExamItems(): EasEventItem[] {
    const exams: EasEventItem[] = this.todayItems.filter((event: EasEventItem): boolean =>
      event.type === EasEventType.EXAM);
    const next: EasEventItem | undefined = this.upcomingExam();
    if (next !== undefined && !exams.some((event: EasEventItem): boolean => event.id === next.id)) {
      exams.push(next);
      exams.sort((a: EasEventItem, b: EasEventItem): number => a.from - b.from);
    }
    return exams;
  }

  /** Keep the existing reminder for the nearest unfinished exam within 14 days. */
  private upcomingExam(): EasEventItem | undefined {
    let found: EasEventItem | undefined = undefined;
    const limit: number = this.nowTick + 14 * DAY_MS;
    for (let i: number = 0; i < this.timetableEvents.length; i++) {
      const event: EasEventItem = this.timetableEvents[i];
      if (event.type === EasEventType.EXAM && event.to > this.nowTick && event.from < limit &&
        (found === undefined || event.from < found.from)) {
        found = event;
      }
    }
    return found;
  }

  private static examWhenText(exam: EasEventItem): string {
    const date: Date = new Date(exam.from);
    const text: string = (date.getMonth() + 1).toString() + '月' + date.getDate().toString() + '日 ' +
      DOW_FULL[EasTimeTools.getDow(exam.from)] + ' ' + EasTimeTools.printTime(exam.from);
    return exam.place.length > 0 ? text + ' · ' + exam.place : text;
  }

  private static examDistanceText(exam: EasEventItem, now: number): string {
    if (exam.to <= now) return '已结束';
    if (exam.from <= now) return '进行中';
    const today0: number = new Date(new Date(now).setHours(0, 0, 0, 0)).getTime();
    const days: number = Math.floor((exam.from - today0) / DAY_MS);
    if (days <= 0) return '今天';
    if (days === 1) return '明天';
    return days.toString() + ' 天后';
  }

  private async refreshTodayLearningTasks(): Promise<void> {
    const generation: number = ++this.todayLearningGeneration;
    try {
      const tasks: LearningTask[] = await RdbHelper.getInstance().getPendingLearningTasks();
      if (generation === this.todayLearningGeneration && this.pageVisible) {
        this.todayLearningTaskCount = tasks.length;
        this.nextPlatformExpiry = tasks.reduce((next: number, task: LearningTask): number => {
          const expiry = LearningTaskRules.platformExpiresAt(task);
          return expiry > 0 && (!next || expiry < next) ? expiry : next;
        }, 0);
        const ordered: LearningTask[] = tasks.filter((task: LearningTask): boolean => task.showInToday)
          .sort(LearningTaskRules.compareDeadlines);
        if (ordered.length !== this.todayTaskDeck.length ||
          ordered.some((task: LearningTask, index: number): boolean => task.id !== this.todayTaskDeck[index].id)) {
          this.resetTodayDeckMotion();
          this.todayTaskIndex = 0;
        }
        this.todayTaskDeck = ordered;
        this.updateTodayDeadlines();
      }
    } catch (_) {
      // Keep the last successful preview if a read is temporarily unavailable.
    }
  }

  private static todayTaskTime(task: LearningTask | undefined): string {
    if (task === undefined) return '';
    if (!task.dueAt) return '未设';
    return task.allDay ? '全天' : EasTimeTools.printTime(task.dueAt);
  }

  private static todayTaskSubtitle(task: LearningTask | undefined): string {
    if (task === undefined) return '查看学习待办';
    const review: boolean = task.kind === LearningTaskKind.REVIEW;
    const linkedName: string = review ? task.examName : task.courseName;
    const date: string = task.dueAt > 0 ? EasTimeTools.printDate(task.dueAt) + ' · ' : '';
    return date + (task.platform ? platformName(task.platform) : LearningTaskRules.kindLabel(task.kind)) +
      (linkedName ? ' · ' + linkedName : '');
  }

  private todayDeckIndexAt(slot: number): number {
    const count: number = this.todayTaskDeck.length;
    return count === 0 ? 0 : (this.todayTaskIndex + slot + count) % count;
  }

  private todayDeckTaskAt(slot: number): LearningTask | undefined {
    return this.todayTaskDeck[this.todayDeckIndexAt(slot)];
  }

  private stopTodayDeckAnimator(): void {
    this.todayDeckMotionId++;
    this.todayDeckAnimator?.cancel();
    this.todayDeckAnimator = undefined;
  }

  private todayDeckBackingLayers(): number {
    return Math.min(2, Math.max(0, this.todayTaskDeck.length - 1));
  }

  private resetTodayDeckMotion(): void {
    this.stopTodayDeckAnimator();
    this.todayDeckDragOrigin = 0;
    this.todayDeckMoving = false;
    this.todayDeckDrag = 0;
  }

  private beginTodayDeckDrag(event: GestureEvent): void {
    this.stopTodayDeckAnimator();
    this.todayDeckDragOrigin = this.todayDeckDrag;
    this.dragTodayDeck(event.offsetX);
  }

  private todayDeckTravel(): number {
    return Math.max(this.todayDeckHeight, this.todayDeckWidth * 0.45);
  }

  private dragTodayDeck(offset: number): void {
    if (this.todayTaskDeck.length < 2 || this.todayDeckWidth <= 0) return;
    this.todayDeckMoving = true;
    this.todayDeckDrag = Math.max(-1, Math.min(1, this.todayDeckDragOrigin - offset / this.todayDeckTravel()));
  }

  private settleTodayDeck(target: number, velocity: number = 0): void {
    if (this.todayDeckAnimator !== undefined || !this.todayDeckMoving) return;
    const start: number = this.todayDeckDrag;
    const remaining: number = target - start;
    if (Math.abs(remaining) < 0.001) {
      this.todayTaskIndex = this.todayDeckIndexAt(target);
      this.resetTodayDeckMotion();
      return;
    }
    const motionId: number = ++this.todayDeckMotionId;
    const duration: number = Math.round((target === 0 ? 125 : 185) + 140 * Math.abs(remaining));
    const slope: number = Math.max(0, Math.min(2.4, velocity * duration / (1000 * this.todayDeckTravel() * remaining)));
    const animator: AnimatorResult = this.getUIContext().createAnimator({
      duration: duration, easing: 'linear', delay: 0, fill: 'none', direction: 'normal',
      iterations: 1, begin: 0, end: 1
    });
    this.todayDeckAnimator = animator;
    animator.onFrame = (time: number) => {
      if (motionId === this.todayDeckMotionId) this.todayDeckDrag = start + remaining * taskFlipRelease(time, slope);
    };
    animator.onFinish = () => {
      if (motionId !== this.todayDeckMotionId) return;
      this.todayDeckAnimator = undefined;
      this.todayTaskIndex = this.todayDeckIndexAt(target);
      this.resetTodayDeckMotion();
    };
    animator.play();
  }

  private finishTodayDeckDrag(event: GestureEvent): void {
    this.dragTodayDeck(event.offsetX);
    const velocity: number = -event.velocityX;
    const target: number = taskFlipTarget(this.todayDeckDrag * this.todayDeckTravel(), this.todayDeckWidth,
      velocity, HitaDesign.spaceMd);
    this.settleTodayDeck(target, velocity);
  }

  private static placeTeacher(event: EasEventItem): string {
    const parts: string[] = [];
    if (event.place.length > 0) parts.push(event.place);
    if (event.teacher.length > 0) parts.push(event.teacher);
    return parts.join(' · ');
  }

  private static todayChipText(event: EasEventItem, now: number): string {
    if (event.containsTimestamp(now)) return '进行中';
    if (event.to <= now) return '已结束';
    if (event.from - now <= 30 * 60000) return Home.durationText(event.from - now) + '后';
    if (event.type === EasEventType.EXAM) return '考试';
    return '';
  }

  private static todayChipTone(event: EasEventItem, now: number): HitaTagTone {
    if (event.to <= now && !event.containsTimestamp(now)) return HitaTagTone.NEUTRAL;
    if (event.type === EasEventType.EXAM) return HitaTagTone.EXAM;
    return HitaTagTone.BRAND;
  }

  private static accountTitle(session: EasSession): string {
    const name = session.name.trim();
    if (name && !/^(?:null|undefined)$/i.test(name)) return name;
    return session.stuId.trim() || session.username.trim() || '教务账号';
  }

  private static campusName(campus: EasCampus): string {
    if (campus === EasCampus.SHENZHEN) {
      return '深圳校区';
    }
    if (campus === EasCampus.BENBU) {
      return '本部';
    }
    return '威海校区';
  }

  private static campusFromCode(code: string): EasCampus {
    if (code === 'SHENZHEN') {
      return EasCampus.SHENZHEN;
    }
    if (code === 'BENBU') {
      return EasCampus.BENBU;
    }
    return EasCampus.WEIHAI;
  }

  private async openSessionSheet(): Promise<void> {
    if (this.sessionSheetLoading || !this.canOpenSheet()) {
      return;
    }
    const generation: number = ++this.sheetRequestGeneration;
    this.sessionSheetLoading = true;
    try {
      const storedCampus: EasCampus | undefined = await EasSessionStore.getInstance().loadSheetCampus();
      if (generation !== this.sheetRequestGeneration || !this.canOpenSheet()) {
        return;
      }
      const campus: EasCampus = this.sessionInfo === undefined ?
        (storedCampus === undefined ? EasCampus.WEIHAI : storedCampus) : this.sessionInfo.campus;
      const session: EasSession | undefined = await EasSessionStore.getInstance().load(campus);
      if (generation !== this.sheetRequestGeneration || !this.canOpenSheet()) {
        return;
      }
      this.sessionSheetCampus = campus.toString();
      this.sessionSheetStudentType = campus !== EasCampus.SHENZHEN && session?.stutype === EasStudentType.GRAD ? '2' : '1';
      this.sessionSheetInfo = session;
      this.sessionWebVisible = false;
      this.sessionSheetStatus = EasSessionStatus.UNKNOWN;
      this.sessionSheetOpen = true;
      this.updateHomeKeyboardAvoidMode();
      this.activeSheetVisible = true;
      this.sessionSheetStatus = session?.loginExpired ? EasSessionStatus.EXPIRED : EasSessionStatus.SAVED;
    } catch (_) {
      if (generation === this.sheetRequestGeneration && this.canOpenSheet()) {
        this.getUIContext().getPromptAction().showToast({ message: '账号信息读取失败，请重试' });
      }
    } finally {
      if (generation === this.sheetRequestGeneration) {
        this.sessionSheetLoading = false;
      }
    }
  }

  private async selectSessionCampus(code: string): Promise<void> {
    if (!this.activeSheetVisible || !this.sessionSheetOpen || this.sessionWebVisible ||
      this.sessionDemoVisible || code === this.sessionSheetCampus) {
      return;
    }
    const generation: number = ++this.sheetRequestGeneration;
    this.sessionSheetCampus = code;
    void EasSessionStore.getInstance().setSheetCampus(Home.campusFromCode(code));
    this.sessionSheetStudentType = '1';
    this.sessionStudentTypeManuallySelected = false;
    this.sessionSheetInfo = undefined;
    this.editingCredentials = false;
    this.localDataLoginTaps = 0;
    this.sessionDemoVisible = false;
    this.sessionWebVisible = false;
    this.sessionSheetLoading = true;
    this.updateHomeKeyboardAvoidMode();
    this.sessionSheetStatus = EasSessionStatus.UNKNOWN;
    try {
      const session: EasSession | undefined = await EasSessionStore.getInstance().load(Home.campusFromCode(code));
      if (generation === this.sheetRequestGeneration && this.activeSheetVisible && this.sessionSheetOpen) {
        this.sessionSheetInfo = session;
        if (!this.sessionStudentTypeManuallySelected && code !== 'SHENZHEN' && session?.stutype === EasStudentType.GRAD) {
          this.sessionSheetStudentType = '2';
        }
        this.sessionSheetStatus = session?.loginExpired ? EasSessionStatus.EXPIRED : EasSessionStatus.SAVED;
      }
    } catch (_) {
      if (generation === this.sheetRequestGeneration && this.activeSheetVisible && this.sessionSheetOpen) {
        this.getUIContext().getPromptAction().showToast({ message: '账号信息读取失败，请重试' });
      }
    } finally {
      if (generation === this.sheetRequestGeneration) {
        this.sessionSheetLoading = false;
      }
    }
  }

  private selectSessionStudentType(index: number): void {
    if (!this.activeSheetVisible || !this.sessionSheetOpen || this.sessionWebVisible ||
      this.sessionDemoVisible || this.sessionSheetCampus === 'SHENZHEN') return;
    this.sessionStudentTypeManuallySelected = true;
    this.sessionSheetStudentType = index === 1 ? '2' : '1';
  }

  private beginSessionLogin(): void {
    if (!this.activeSheetVisible || !this.sessionSheetOpen || this.sessionSheetLoading ||
      this.sessionDemoVisible || this.sessionWebVisible) return;
    this.sheetRequestGeneration++;
    this.sessionWebVisible = true;
    this.updateHomeKeyboardAvoidMode();
  }

  private onLocalDataLoginIconTap(): void {
    if (!this.activeSheetVisible || !this.sessionSheetOpen || this.sessionSheetLoading ||
      this.sessionWebVisible || this.sessionDemoVisible || this.sessionSheetInfo !== undefined ||
      this.campusWebsiteNoticeOpen) return;
    this.localDataLoginTaps++;
    if (this.localDataLoginTaps < 7) return;
    this.localDataLoginTaps = 0;
    this.sessionDemoVisible = true;
  }

  private onSessionLoggedIn(campusCode: string, session: EasSession): void {
    if (!this.activeSheetVisible || !this.sessionSheetOpen ||
      campusCode !== this.sessionSheetCampus || session.campus !== Home.campusFromCode(campusCode) ||
      (session.demoMode ? !this.sessionDemoVisible : !this.sessionWebVisible)) return;
    this.closeActiveSheet();
    if (session.demoMode) void this.importTimetable();
    else void this.refreshSummaries();
  }

  private async logoutSession(): Promise<void> {
    const generation: number = this.sheetRequestGeneration;
    const campus: EasCampus = Home.campusFromCode(this.sessionSheetCampus);
    const isDemo: boolean = this.sessionSheetInfo?.demoMode === true;
    try {
      await EasSessionStore.getInstance().clear(campus);
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '未能清除本机凭据，请解锁后重试' });
      return;
    }
    if (campus === EasCampus.SHENZHEN) await CampusCardClient.clearShenzhenLogin();
    if (!isDemo) {
      try {
        // The web sign-in would otherwise log the next person straight into this account.
        await EasWebLoginState.clear(campus);
      } catch (_) {}
    }
    if (generation === this.sheetRequestGeneration && this.sessionSheetOpen) {
      // Keep the signed-in content while the sheet slides away; reopening loads the fresh state.
      this.closeActiveSheet();
    }
    await this.refreshSummaries();
    this.getUIContext().getPromptAction().showToast({ message: '已退出' + Home.campusName(campus) + '账号' });
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      this.homeTabs();
      if (this.railMode()) {
        this.dockRail();
      } else {
        this.splitDock();
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_old: Area, area: Area) => this.onHomeArea(area))
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.KEYBOARD], [SafeAreaEdge.BOTTOM])
  }

  private judgeTimetableWeekPan(info: GestureInfo, event: BaseGestureEvent): GestureJudgeResult {
    if (info.tag !== 'timetable-week') {
      return GestureJudgeResult.CONTINUE;
    }
    return this.weekGestureActive && !this.skippingCourse ? GestureJudgeResult.CONTINUE : GestureJudgeResult.REJECT;
  }

  private judgePagePan(current: GestureRecognizer, fromDock: boolean = false,
    fromTodayDeck: boolean = false): GestureJudgeResult {
    const dock: boolean = fromDock || this.dockNavigation.isDock();
    if (!current.isBuiltIn()) {
      return GestureJudgeResult.CONTINUE;
    }
    const type: GestureControl.GestureType = current.getType();
    if ((dock || fromTodayDeck) && type === GestureControl.GestureType.SWIPE_GESTURE) {
      return GestureJudgeResult.REJECT;
    }
    if ((this.weekGestureActive || dock || fromTodayDeck) && type === GestureControl.GestureType.PAN_GESTURE) {
      const direction: PanDirection = (current as PanRecognizer).getPanGestureOptions().getDirection();
      if (direction === PanDirection.Horizontal || direction === PanDirection.Left ||
        direction === PanDirection.Right || direction === PanDirection.All) {
        return GestureJudgeResult.REJECT;
      }
    }
    return GestureJudgeResult.CONTINUE;
  }

  private requestDockClick(index: number): void {
    const source: number = this.dockNavigation.hasDockPointer() ? this.dockPressSource : this.selectedNav;
    const sequence: number = this.dockNavigation.requestClick();
    // Native click and raw Up callback ordering varies by renderer. Wait until
    // this dispatch completes; a held gesture always uses its release target.
    setTimeout(() => {
      this.dockNavigation.commitClick(sequence, index, (target: number) => {
        if (!this.dockNavigation.isHolding()) {
          this.dockLight.transfer(source, target);
        }
        this.tabsController.changeIndex(target);
      });
    }, 0);
  }

  private clearDockHoldTimer(): void {
    if (this.dockHoldTimer >= 0) {
      clearTimeout(this.dockHoldTimer);
      this.dockHoldTimer = -1;
    }
  }

  private updateDockHoldLight(holding: boolean): void {
    const began: boolean = holding && !this.dockHolding;
    this.dockHolding = holding;
    if (began && this.dockHolding) this.dockLight.move(this.dockLightPosition);
  }

  /** One grip offset keeps the separated navigation, assistant and light together. */
  private startDockHandedness(): void {
    if (this.homeWidth <= 0 || (this.railMode() && !this.railFollowsHand())) {
      this.dockHandObserver.stop();
      this.dockHandednessActive = false;
      this.dockSide = 0;
      return;
    }
    const subscribed: boolean = this.dockHandObserver.start((left: boolean) => {
      const side: number = left ? -1 : 1;
      if (side === this.dockSide) return;
      this.dockLight.stop();
      if (this.railFollowsHand()) {
        this.dockSide = side;
        this.moveRailTo(side > 0);
        return;
      }
      if (this.phoneDock()) {
        this.dockSide = side;
        this.movePhoneActionTo(side < 0);
        return;
      }
      this.getUIContext().animateTo({ duration: DOCK_HANDEDNESS_DURATION, curve: Curve.FastOutSlowIn }, () => {
        this.dockSide = side;
      });
    }, () => {
      this.dockSide = 0;
      if (this.railFollowsHand() && this.railRight) this.moveRailTo(false);
      if (this.phoneDock() && this.phoneActionLeft) this.movePhoneActionTo(false);
    });
    this.dockHandednessActive = subscribed;
  }

  /**
   * Same handoff as the evening / return controls: leave through the current edge with the
   * bounded 180 ms exit, swap edges while offscreen, then spring in from the other edge.
   */
  private moveRailTo(right: boolean): void {
    const generation: number = ++this.railGeneration;
    if (right === this.railRight) {
      // Reversed before the swap: come back from wherever the exit has reached.
      this.springRailIn();
      return;
    }
    this.getUIContext().animateTo({
      duration: FLOATING_ACTION_EXIT_DURATION,
      curve: curves.customCurve(floatingActionExitProgress),
      onFinish: () => {
        if (generation !== this.railGeneration) return;
        this.railRight = right;
        this.railShift = right ? DOCK_RAIL_EXIT : -DOCK_RAIL_EXIT;
        this.springRailIn();
      }
    }, () => {
      this.railShift = this.railRight ? DOCK_RAIL_EXIT : -DOCK_RAIL_EXIT;
    });
  }

  private springRailIn(): void {
    this.getUIContext().animateTo({
      duration: FLOATING_ACTION_EXIT_DURATION,
      curve: curves.interpolatingSpring(0, 1, 170, 17)
    }, () => {
      this.railShift = 0;
    });
  }

  /** The complete dock stays centred on phone windows and follows the grip on wide screens. */
  private bottomDockOffset(): number {
    if (this.hinge && !this.hinge.horizontal && this.currentTab === TAB_TIMETABLE && this.currentTimetable) {
      return (this.hinge.start - this.homeWidth) / 2 + (this.assistantDockVisible ? 0 : (DOCK_WIDTH - DOCK_NAV_WIDTH) / 2);
    }
    return this.homeWidth >= DOCK_RAIL_MIN_TABLET_WIDTH ? this.dockOffset() : 0;
  }

  /**
   * Narrow phone windows (API 26 split dock): centred navigation with the assistant alone on the holding-hand
   * edge. Tablets, folds and wide windows keep the combined group and its existing grip offset.
   */
  private phoneDock(): boolean {
    return deviceInfo.deviceType === 'phone' && !this.railMode() &&
      this.foldRailPanel === FoldRailPanel.None && this.homeWidth > 0 && this.homeWidth < DOCK_RAIL_MIN_TABLET_WIDTH;
  }

  /** Re-anchor the phone assistant without a slide when the layout or width changes. */
  private placePhoneDock(): void {
    const active: boolean = this.phoneDock();
    if (active && !this.phoneDockWasActive) {
      this.phoneActionGeneration++;
      this.phoneActionLeft = this.dockSide < 0;
      this.phoneActionShift = 0;
    }
    this.phoneDockWasActive = active;
    this.phoneNavShift = active ? dockPhoneNavShift(this.homeWidth, this.phoneActionLeft ? -1 : 1) : 0;
  }

  /**
   * Same handoff as the evening / return controls: leave through the current edge with the bounded 180 ms
   * exit, swap edges while offscreen, then spring in from the other edge.
   */
  private movePhoneActionTo(left: boolean): void {
    const generation: number = ++this.phoneActionGeneration;
    if (left === this.phoneActionLeft) {
      // Reversed before the swap: come back from wherever the exit has reached.
      this.springPhoneActionIn();
      return;
    }
    this.getUIContext().animateTo({
      duration: FLOATING_ACTION_EXIT_DURATION,
      curve: curves.customCurve(floatingActionExitProgress),
      onFinish: () => {
        if (generation !== this.phoneActionGeneration) return;
        this.phoneActionLeft = left;
        this.phoneActionShift = left ? -DOCK_ACTION_EXIT : DOCK_ACTION_EXIT;
        this.springPhoneActionIn();
      }
    }, () => {
      this.phoneActionShift = this.phoneActionLeft ? -DOCK_ACTION_EXIT : DOCK_ACTION_EXIT;
    });
  }

  private springPhoneActionIn(): void {
    this.getUIContext().animateTo({
      duration: FLOATING_ACTION_EXIT_DURATION,
      curve: curves.interpolatingSpring(0, 1, 170, 17)
    }, () => {
      this.phoneActionShift = 0;
      // Narrow screens nudge the navigation away from the assistant's new edge in the same spring.
      this.phoneNavShift = dockPhoneNavShift(this.homeWidth, this.phoneActionLeft ? -1 : 1);
    });
  }

  private setBottomDockBounds(x: number, y: number): void {
    if (!Number.isFinite(x) || !Number.isFinite(y)) return;
    if (!this.assistantDockVisible) {
      this.dockNavigation.setBounds(x, y, DOCK_NAV_WIDTH, DOCK_ACTION_SIZE,
        DOCK_NATIVE_PADDING, false, false, 0, 0, false);
      return;
    }
    if (this.phoneDock()) {
      // Keep the 280 vp item grid so the three pages scrub as before; the assistant is its own button
      // outside these bounds, so no position along the dock ever reaches the action slot.
      this.dockNavigation.setBounds(x, y, DOCK_WIDTH, DOCK_ACTION_SIZE, DOCK_NATIVE_PADDING, false, true,
        DOCK_NAV_WIDTH, DOCK_WIDTH + DOCK_ACTION_SIZE);
      return;
    }
    this.dockNavigation.setBounds(x, y, DOCK_WIDTH, DOCK_ACTION_SIZE,
      DOCK_NATIVE_PADDING, false, true, DOCK_NAV_WIDTH, DOCK_ACTION_START);
  }

  /** Read the shared rendered position only for hit testing, including during an interrupted slide. */
  private syncBottomDockBounds(): void {
    if (this.railMode()) return;
    try {
      const group: FrameNode | null = this.getUIContext().getFrameNodeById(DOCK_GROUP_ID);
      if (group === null) return;
      const position: Position = group.getPositionToWindowWithTransform();
      this.setBottomDockBounds(Number(position.x), Number(position.y));
    } catch (_) {
      // The initial layout bounds remain available before the node is attached.
    }
  }

  private dockOffset(): number {
    return dockSideOffset(this.homeWidth, this.dockSide);
  }

  private resetDockInteraction(): void {
    this.clearDockHoldTimer();
    this.updateDockHoldLight(false);
    this.dockNavigation.reset();
    this.dockLight.stop();
  }

  private updateDockBounds(area: Area, padding: number = 0, vertical: boolean = false): void {
    this.dockNavigation.setBounds(Number(area.globalPosition.x), Number(area.globalPosition.y),
      Number(area.width), Number(area.height), padding, vertical, this.assistantDockVisible, 0, 0,
      this.assistantDockVisible);
  }

  private observeDockTouch(event: TouchEvent, fromDock: boolean = false): void {
    if (fromDock && event.type === TouchType.Down && event.touches.length === 1) {
      this.syncBottomDockBounds();
      this.dockNavigation.begin(event, true);
    }
    if (!this.dockNavigation.observe(event) || !this.dockNavigation.isDock()) {
      return;
    }
    if (this.dockNavigation.isRejected()) {
      this.clearDockHoldTimer();
      this.updateDockHoldLight(false);
      this.dockLight.release(true);
      return;
    }
    if (event.type === TouchType.Down && event.touches.length === 1) {
      this.clearDockHoldTimer();
      const actionTarget: number = this.dockNavigation.actionTarget();
      this.dockPressSource = actionTarget >= 0 ? actionTarget : this.selectedNav;
      this.dockLightPosition = this.dockNavigation.lightPosition(event) ??
        (this.dockPressSource + 0.5) * DOCK_WIDTH / DOCK_ITEM_COUNT;
      this.dockLight.press(this.dockPressSource);
      if (actionTarget >= 0) this.dockLight.move(this.dockLightPosition);
      this.updateDockHoldLight(false);
      this.dockHoldTimer = setTimeout(() => {
        this.dockHoldTimer = -1;
        const holding: boolean = this.dockNavigation.activateHold();
        this.updateDockHoldLight(holding);
      }, DOCK_HOLD_DELAY_MS);
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.clearDockHoldTimer();
      this.updateDockHoldLight(false);
      if (this.dockNavigation.isHolding()) {
        const x: number | undefined = this.dockNavigation.lightPosition(event);
        if (x !== undefined) this.dockLight.move(x);
      }
      this.dockLight.release(event.type === TouchType.Cancel);
      const target: number = this.dockNavigation.releaseTarget();
      if (target >= 0) {
        this.requestDockClick(target);
      }
    } else {
      const x: number | undefined = this.dockNavigation.lightPosition(event);
      if (x !== undefined) this.dockLightPosition = x;
      this.updateDockHoldLight(this.dockNavigation.isHolding());
      if (this.dockHolding) {
        this.dockLight.move(this.dockLightPosition);
      }
    }
  }

  @Builder
  homeTabs() {
    Tabs({ barPosition: BarPosition.End, controller: this.tabsController }) {
      TabContent() {
        Column() {
          this.tabToday();
        }
        // The list reserves the dock inset itself so cards scroll under the dock.
        .tabPage(0, COLOR_SURFACE, this.railGutter(), this.railGutter())
      }
      .clip(false)
      .tabBar(this.dockTab($r('sys.symbol.calendar'), '今日', 0))

      TabContent() {
        Column() {
          this.tabTimetable();
        }
        .tabPage(0, Color.Transparent)
      }
      .clip(false)
      .tabBar(this.dockTab($r('sys.symbol.doc_plaintext'), '时间表', 1))

      TabContent() {
        Column() {
          this.tabMine();
        }
        .tabPage(0, COLOR_SURFACE, this.railGutter(), this.railGutter())
      }
      .clip(false)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.BOTTOM])
      .tabBar(this.dockTab($r('sys.symbol.more'), '更多', 2))
    }
    .width('100%')
    .height('100%')
    .vertical(false)
    .barOverlap(true)
    .barMode(BarMode.Fixed)
    .barHeight(0)
    .barBackgroundColor(Color.Transparent)
    .divider(null)
    // Native paging remains available outside the timetable grid and the Today task deck.
    .scrollable(true)
    .onTouchIntercept((event: TouchEvent) => {
      if (event.type === TouchType.Down && event.touches.length > 0) {
        this.dockNavigation.begin(event, false);
        // Latch the region at touch-down, before either recognizer starts.
        // Crossing the date row later cannot turn week paging into page paging.
        this.weekGestureActive = this.currentTab === TAB_TIMETABLE && this.currentTimetable !== undefined &&
          (this.paneSpace() === 0 || event.touches[0].windowX <= this.railGutter() + this.timetableAreaW) &&
          event.touches[0].windowY >= this.timetableDateBottom - TIMETABLE_HEADER_HEIGHT;
      }
      return HitTestMode.Default;
    })
    .onTouch((event: TouchEvent) => {
      this.observeDockTouch(event);
    })
    .onGestureRecognizerJudgeBegin((_event: BaseGestureEvent, current: GestureRecognizer,
      others: GestureRecognizer[]) => {
      const fromTodayDeck: boolean = this.currentTab === TAB_TODAY &&
        others.some((recognizer: GestureRecognizer) => recognizer.getTag() === TODAY_TASK_DECK_PAN);
      return this.judgePagePan(current, false, fromTodayDeck);
    }, true)
    .onTabBarClick((index: number) => {
      this.requestDockClick(index);
    })
    .onContentWillChange((currentIndex: number, comingIndex: number) => {
      return this.dockNavigation.allowsChange(comingIndex);
    })
    .animationDuration(TAB_SWIPE_MS)
    .backgroundColor(this.currentTab === 1 ? Color.Transparent : COLOR_SURFACE)
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.KEYBOARD], [SafeAreaEdge.BOTTOM])
    .onAnimationStart((index: number, targetIndex: number, extraInfo: TabsAnimationEvent) => {
      if (index !== targetIndex) {
        this.closeActiveSheet();
      }
      this.tabTransitionRunning = true;
      this.stopTimetableMarquee();
      this.selectedNav = targetIndex;
    })
    .onAnimationEnd((index: number, extraInfo: TabsAnimationEvent) => {
      this.finishTabAnimation(index);
    })
    .onChange((index: number) => {
      this.selectTab(index);
      this.selectedNav = index;
    })
    .bindSheet($$this.activeSheetVisible, this.activeSheet(), CompatibleSheetMaterial.options({
      height: this.backupSheetOpen || this.timetableEntry !== undefined || this.academicPanelKind === 7 ? SheetSize.MEDIUM :
        this.widgetBackgroundSheetOpen || this.importTimetableSheetOpen || this.academicPanelOpen || this.sessionWebVisible ? SheetSize.LARGE :
        SheetSize.FIT_CONTENT,
      // The first detent sets the opening height.
      detents: this.backupSheetOpen || this.timetableEntry !== undefined || this.academicPanelKind === 7 ? [SheetSize.MEDIUM, SheetSize.LARGE] :
        this.widgetBackgroundSheetOpen || this.importTimetableSheetOpen || this.academicPanelOpen || this.sessionWebVisible ?
        [SheetSize.LARGE, SheetSize.MEDIUM] : undefined,
      scrollSizeMode: this.timetableEntry !== undefined || this.backupSheetOpen || this.widgetBackgroundSheetOpen || this.importTimetableSheetOpen || this.academicPanelOpen || this.sessionWebVisible ?
        ScrollSizeMode.CONTINUOUS : undefined,
      keyboardAvoidMode: this.academicPanelKind === 7 ? SheetKeyboardAvoidMode.TRANSLATE_AND_RESIZE :
        this.timetableEntry !== undefined ? SheetKeyboardAvoidMode.TRANSLATE_AND_SCROLL :
        this.sessionSheetOpen ? (this.sessionWebVisible || this.editingCredentials ?
        SheetKeyboardAvoidMode.TRANSLATE_AND_SCROLL : SheetKeyboardAvoidMode.NONE) : undefined,
      dragBar: true,
      // Every sheet owns its header control; the system close bubble overlaps
      // the web login toolbar's trailing actions.
      showClose: false,
      preferType: SheetType.BOTTOM,
      backgroundColor: COLOR_SURFACE,
      maskColor: $r('app.color.hita_sheet_mask'),
      onWillDismiss: this.importTimetableSheetOpen ? (action: DismissSheetAction) => {
        if (this.importPanelBusy || (action.reason === DismissReason.PRESS_BACK && this.importPanelBack?.())) return;
        action.dismiss();
      } : this.academicPanelKind === 7 ? (action: DismissSheetAction) => {
        if (action.reason === DismissReason.PRESS_BACK && this.friendPanelBack?.()) return;
        action.dismiss();
      } : this.academicPanelKind === 9 ? (action: DismissSheetAction) => {
        if (this.learningBusy || (action.reason === DismissReason.PRESS_BACK && this.studyPanelBack?.())) return;
        action.dismiss();
      } : undefined,
      shouldDismiss: this.backupSheetOpen ? (sheetDismiss: SheetDismiss) => {
        if (!this.backupBusy) sheetDismiss.dismiss();
      } : this.academicPanelOpen && this.academicPanelKind !== 7 && this.academicPanelKind !== 9 ?
        (sheetDismiss: SheetDismiss) => {
        if (!this.learningBusy) sheetDismiss.dismiss();
      } : this.widgetBackgroundSheetOpen ? (sheetDismiss: SheetDismiss) => {
        this.confirmWidgetBackgroundDismiss(() => sheetDismiss.dismiss());
      } : undefined,
      onWillSpringBackWhenDismiss: this.importTimetableSheetOpen ? (springBack: SpringBackAction) => {
        if (this.importPanelBusy) springBack.springBack();
      } : this.backupSheetOpen ? (springBack: SpringBackAction) => {
        if (this.backupBusy) springBack.springBack();
      } : this.academicPanelOpen ? (springBack: SpringBackAction) => {
        if (this.learningBusy) springBack.springBack();
      } : this.widgetBackgroundSheetOpen ? (springBack: SpringBackAction) => {
        // Defer the rebound until confirmation is declined; successful dismissals close directly.
        this.widgetBackgroundSpringBack = () => springBack.springBack();
      } : undefined,
      onWillDisappear: () => {
        this.closeActiveSheet();
      },
      onDisappear: () => {
        // Keep content and height stable until the dismissal animation finishes.
        this.activeSheetVisible = false;
        this.sessionSheetOpen = false;
        this.editingCredentials = false;
        this.timetableEntry = undefined;
        this.updateHomeKeyboardAvoidMode();
        this.sessionSheetLoading = false;
        this.localDataLoginTaps = 0;
        this.sessionDemoVisible = false;
        this.sessionWebVisible = false;
        this.widgetBackgroundSheetOpen = false;
        this.importTimetableSheetOpen = false;
        this.importPanelBack = undefined;
        this.importPanelBusy = false;
        this.backupSheetOpen = false;
        this.backupBusy = false;
        // 可能写入时间表的面板关闭后保留当前查看周。
        const scheduleClosed = this.academicPanelOpen && [1, 5, 7, 9].includes(this.academicPanelKind);
        this.academicPanelOpen = false;
        this.academicPanelKind = 0;
        this.paneTaskEvent = undefined;
        this.paneTaskSubject = '';
        this.paneTaskId = '';
        this.friendPanelBack = undefined;
        this.studyPanelBack = undefined;
        this.learningBusy = false;
        this.widgetBackgroundDirty = false;
        this.widgetBackgroundBusy = false;
        this.widgetBackgroundConfirmDismiss = undefined;
        this.widgetBackgroundSpringBack = undefined;
        this.courseSheetOpen = false;
        this.timetableDisplayOpen = false;
        this.selectedCourse = undefined;
        this.calendarExportSheetOpen = false;
        this.calendarExportTimetable = undefined;
        this.finishCourseSheetDismissal();
        this.openPendingLearningTask();
        if (scheduleClosed) {
          void this.refreshSummaries(true);
        }
      }
    }, this.timetableEntry !== undefined || this.sessionSheetOpen || this.courseSheetOpen || this.timetableDisplayOpen ||
      this.calendarExportSheetOpen || this.widgetBackgroundSheetOpen || this.importTimetableSheetOpen ||
      this.academicPanelOpen || this.backupSheetOpen,
    !this.timetableDisplayOpen));
  }

  /**
   * Tablet / tri-fold rail, vertically centred between the system bars. The
   * timetable's evening and return buttons stay at the bottom corner and are
   * inset by the same DOCK_RAIL_INSET, so the two never overlap.
   */
  @Builder
  dockRailMask() {
    Column()
      .width(DOCK_RAIL_MASK_WIDTH)
      .height('100%')
      .linearGradient({
        direction: this.railOnRight() ? GradientDirection.Left : GradientDirection.Right,
        colors: [[this.darkMode ? '#99101214' : '#66F1F3F5', 0], [this.darkMode ? '#00101214' : '#00F1F3F5', 1]]
      })
      .position(this.railOnRight() ? { right: 0, top: 0 } : { left: 0, top: 0 })
      .translate({ x: this.railShift, y: 0 })
      .hitTestBehavior(HitTestMode.None)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  dockRail() {
    if (!(this.selectedNav === TAB_TIMETABLE && this.hasTimetableBackground())) {
      this.dockRailMask();
    }
    Stack({ alignContent: Alignment.Top }) {
      DockRail({
        selectedIndex: this.selectedNav,
        darkMode: this.darkMode,
        assistant: this.assistantDockVisible,
        assistantExitX: this.railOnRight() ? DOCK_RAIL_EXIT : -DOCK_RAIL_EXIT,
        onRailAreaChanged: (area: Area) => this.updateDockBounds(area, 4, true),
        onRailTouch: (event: TouchEvent) => {
          this.dockNavigation.begin(event, true);
          this.observeDockTouch(event, true);
        },
        onSelect: (index: number) => {
          this.requestDockClick(index);
        }
      })
      // The bottom-dock light drawn along the upright rail: slot 0 is the top item.
      DockLightOverlay({ controller: this.dockLight, vertical: true, itemPadding: 4,
        navOnly: !this.assistantDockVisible })
        .hitTestBehavior(HitTestMode.None)
    }
    .width(DOCK_RAIL_THICKNESS)
    .height(DOCK_WIDTH)
    .clip(false)
    .translate({ x: this.railShift, y: 0 })
    .position({
      x: this.railOnRight() ? this.homeWidth - DOCK_SIDE_MARGIN - DOCK_RAIL_THICKNESS : DOCK_SIDE_MARGIN,
      y: this.statusBarInset + Math.max(0,
        (this.homeHeight - this.statusBarInset - this.navBarInset - DOCK_WIDTH) / 2)
    })
  }

  @Builder
  splitDock() {
    if (!(this.selectedNav === TAB_TIMETABLE && this.hasTimetableBackground())) {
      Column()
        .width('100%')
        .height(DOCK_RAIL_MASK_WIDTH + this.navBarInset)
        .linearGradient({
          angle: 0,
          colors: [[$r('app.color.hita_dock_mask'), 0], [$r('app.color.hita_dock_mask_clear'), 1]]
        })
        .hitTestBehavior(HitTestMode.None);
    }
    if (this.phoneDock()) {
      this.phoneDockNav();
      if (this.assistantDockVisible) {
        this.phoneDockAction();
      }
    } else {
      this.wideDock();
    }
  }

  /** Phones: the navigation alone, centred on the screen. */
  @Builder
  phoneDockNav() {
    Stack({ alignContent: Alignment.TopStart }) {
      SplitDock({
        selectedIndex: this.selectedNav,
        darkMode: this.darkMode,
        assistant: false,
        onSelect: (index: number) => this.requestDockClick(index)
      });
      DockLightOverlay({ controller: this.dockLight, navOnly: true })
        .hitTestBehavior(HitTestMode.None);
    }
    .id(DOCK_GROUP_ID)
    .width(DOCK_NAV_WIDTH)
    .height(DOCK_ACTION_SIZE)
    .margin({ bottom: HitaDesign.spaceSm + this.navBarInset })
    .translate({ x: this.phoneNavShift, y: 0 })
    .clip(false)
    .hitTestBehavior(HitTestMode.Default)
    .onAreaChange((_old: Area, area: Area) => {
      this.setBottomDockBounds(Number(area.globalPosition.x), Number(area.globalPosition.y));
    })
    .onTouchIntercept((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.syncBottomDockBounds();
        this.dockNavigation.begin(event, true);
      }
      return HitTestMode.Default;
    })
    .onTouch((event: TouchEvent) => this.observeDockTouch(event, true))
    .onGestureRecognizerJudgeBegin((event: BaseGestureEvent, current: GestureRecognizer) => {
      return this.judgePagePan(current, true);
    }, true);
  }

  /** Phones: the assistant on the holding-hand edge, right when unknown. */
  @Builder
  phoneDockAction() {
    AssistantDockButton({ darkMode: this.darkMode })
      .position(this.phoneActionLeft ?
        { left: DOCK_SIDE_MARGIN, bottom: HitaDesign.spaceSm + this.navBarInset } :
        { right: DOCK_SIDE_MARGIN, bottom: HitaDesign.spaceSm + this.navBarInset })
      .translate({ x: this.phoneActionShift, y: 0 })
      .transition(TransitionEffect.translate({ x: this.phoneActionLeft ? -DOCK_ACTION_EXIT : DOCK_ACTION_EXIT }))
      .onGestureRecognizerJudgeBegin((event: BaseGestureEvent, current: GestureRecognizer) => {
        return this.judgePagePan(current, true);
      }, true);
  }

  @Builder
  wideDock() {
    Stack({ alignContent: Alignment.TopStart }) {
      SplitDock({
        selectedIndex: this.selectedNav,
        darkMode: this.darkMode,
        assistant: this.assistantDockVisible,
        assistantExitX: this.homeWidth / 2 + DOCK_ACTION_EXIT - this.bottomDockOffset(),
        onSelect: (index: number) => this.requestDockClick(index)
      });
      DockLightOverlay({ controller: this.dockLight, navOnly: !this.assistantDockVisible })
        .hitTestBehavior(HitTestMode.None);
    }
    .id(DOCK_GROUP_ID)
    .width(this.assistantDockVisible ? DOCK_WIDTH : DOCK_NAV_WIDTH)
    .height(DOCK_ACTION_SIZE)
    .margin({ bottom: HitaDesign.spaceSm + this.navBarInset })
    .translate({ x: this.bottomDockOffset() +
      (this.assistantDockVisible ? 0 : (DOCK_NAV_WIDTH - DOCK_WIDTH) / 2), y: 0 })
    .clip(false)
    .hitTestBehavior(HitTestMode.Default)
    .onAreaChange((_old: Area, area: Area) => {
      this.setBottomDockBounds(Number(area.globalPosition.x), Number(area.globalPosition.y));
    })
    .onTouchIntercept((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.syncBottomDockBounds();
        this.dockNavigation.begin(event, true);
      }
      return HitTestMode.Default;
    })
    .onTouch((event: TouchEvent) => this.observeDockTouch(event, true))
    .onGestureRecognizerJudgeBegin((event: BaseGestureEvent, current: GestureRecognizer) => {
      return this.judgePagePan(current, true);
    }, true);
  }

  @Builder
  activeSheet() {
    SheetContent({ fillHeight: this.widgetBackgroundSheetOpen || this.importTimetableSheetOpen ||
      this.academicPanelOpen || this.backupSheetOpen || this.sessionWebVisible || this.timetableEntry !== undefined }) {
      if (this.timetableEntry !== undefined) {
        EventEditorForm({
          sheetMode: true,
          initialType: this.timetableEntry.type,
          targetTimetableId: this.timetableEntry.timetableId,
          targetWeek: this.timetableEntry.week,
          targetSlot: this.timetableEntry.slot,
          onCancel: () => this.closeActiveSheet(),
          onSaved: () => {
            this.closeActiveSheet();
            void this.refreshSummaries(true);
          }
        }).width('100%').height('100%');
      } else if (this.widgetBackgroundSheetOpen) {
        WidgetBackgroundPage({
          onBackgroundChanged: (enabled: boolean) => {
            this.widgetBackgroundSet = enabled;
          },
          onDirtyChanged: (dirty: boolean) => {
            this.widgetBackgroundDirty = dirty;
          },
          onBusyChanged: (busy: boolean) => {
            this.widgetBackgroundBusy = busy;
          },
          onConfirmDismissReady: (confirm: (dismiss: () => void, springBack: () => void) => void) => {
            this.widgetBackgroundConfirmDismiss = confirm;
          },
          onClose: () => {
            this.closeActiveSheet();
          }
        })
          .width('100%')
          .height('100%');
      } else if (this.importTimetableSheetOpen) {
        ImportTimetablePanel({
          presentedAsSheet: true,
          visible: this.activeSheetVisible,
          timetableId: this.timeline?.termAt(this.nowTick)?.id ?? this.timeline?.anchor.id ?? this.currentTimetable?.id ?? '',
          onBackReady: (handler: () => boolean) => { this.importPanelBack = handler; },
          onBusy: (busy: boolean) => { this.importPanelBusy = busy; },
          onClose: () => this.closeActiveSheet(),
          onSynced: () => { void this.refreshSummaries(true); },
          onImported: () => { void this.refreshSummaries(false, true); }
        })
          .width('100%')
          .height('100%');
      } else if (this.backupSheetOpen) {
        BackupPanel({
          presentedAsSheet: true,
          onClose: () => this.closeActiveSheet(),
          onBusyChanged: (busy: boolean) => { this.backupBusy = busy; },
          onRestored: () => { void this.onBackupRestored(); }
        }).width('100%').height('100%');
      } else if (this.academicPanelOpen && this.academicPanelKind === 1) {
        ExamPage({ presentedAsSheet: true, onClose: () => this.closeActiveSheet() })
          .width('100%').height('100%');
      } else if (this.academicPanelOpen && this.academicPanelKind === 2) {
        ScorePage({ presentedAsSheet: true, onClose: () => this.closeActiveSheet() })
          .width('100%').height('100%');
      } else if (this.academicPanelOpen && this.academicPanelKind === 3) {
        CreditPage({ presentedAsSheet: true, onClose: () => this.closeActiveSheet() })
          .width('100%').height('100%');
      } else if (this.academicPanelOpen && this.academicPanelKind === 4) {
        EmptyClassroomPage({ presentedAsSheet: true, onClose: () => this.closeActiveSheet() })
          .width('100%').height('100%');
      } else if (this.academicPanelOpen && this.academicPanelKind === 5) {
        this.learningPanel(false);
      } else if (this.academicPanelOpen && this.academicPanelKind === 9) {
        StudyPlannerPanel({
          anchorId: this.timeline?.anchor.id ?? this.currentTimetable?.id ?? '',
          onBackReady: (handler: () => boolean) => { this.studyPanelBack = handler; },
          onClose: () => this.closeActiveSheet(),
          onBusyChanged: (busy: boolean) => { this.learningBusy = busy; }
        }).width('100%').height('100%')
          .attributeModifier(new CompatibleLightModifier(HitaDesign.radiusXl, CompatibleSheetMaterial.isEnabled(), true));
      } else if (this.academicPanelOpen && this.academicPanelKind === 7) {
        FriendTimetablePanel({
          visible: this.activeSheetVisible && this.pageVisible,
          defaultNickname: EasNicknameStore.shareName(this.nicknameProfiles, this.sessionInfo),
          onBackReady: (handler: () => boolean) => { this.friendPanelBack = handler; },
          onClose: () => this.closeActiveSheet()
        }).width('100%').height('100%');
      } else if (this.timetableDisplayOpen) {
        TimetableDisplaySettings({
          options: this.timetableDisplay,
          textColor: this.timetableTextColor,
          darkMode: this.darkMode,
          hasWallpaper: this.hasTimetableBackground(),
          adaptiveTextColor: this.timetableBackdrop.titleText,
          adaptiveLineColor: this.timetableBackdrop.linePicker,
          onSave: async (options: TimetableDisplayOptions) => { await this.saveTimetableDisplay(options); },
          onTextColorSave: async (color: string) => { await this.setTimetableTextColor(color); },
          onMaskPreview: (value: number) => {
            this.timetableMaskDepth = value;
            this.drawTimetableNow();
          },
          onClose: () => { this.closeActiveSheet(); }
        })
      } else if (this.courseSheetOpen && this.selectedCourse !== undefined) {
        this.courseDetailSheet(this.selectedCourse as EasEventItem);
      } else if (this.calendarExportSheetOpen && this.calendarExportTimetable !== undefined) {
        this.calendarExportConfirmationSheet(this.calendarExportTimetable as EasTimetable);
      } else if (this.sessionSheetOpen) {
        this.sessionSheet();
      }
      this.linkedTaskAnchor();
    }

  }

  @Builder
  private linkedTaskAnchor() {
    Row().height(0).width(0).accessibilityLevel('no')
    .bindSheet($$this.linkedTaskSheetVisible, this.linkedTaskSheet(), CompatibleSheetMaterial.options({
      height: SheetSize.LARGE, dragBar: true, showClose: false, preferType: SheetType.BOTTOM,
      backgroundColor: COLOR_SURFACE, maskColor: $r('app.color.hita_sheet_mask'),
      shouldDismiss: (dismiss: SheetDismiss) => { if (!this.learningBusy) dismiss.dismiss(); },
      onWillDisappear: () => { this.linkedTaskSheetExiting = true; this.linkedTaskSheetVisible = false; },
      onDisappear: () => {
        this.linkedTaskSheetVisible = false;
        this.linkedTaskSheetExiting = false;
        this.learningBusy = false;
        if (this.pageVisible) void this.refreshSummaries(true);
        this.openPendingLearningTask();
      }
    }))
  }

  @Builder
  private linkedTaskSheet() {
    SheetContent({ fillHeight: true }) {
      this.learningPanel(true);
    }
  }

  @Builder
  private learningPanel(linked: boolean) {
    LearningTasksPanel({
      initialTaskId: this.pendingLearningTask || this.paneTaskId,
      timetableId: this.paneTaskEvent?.timetableId ?? '',
      subjectId: this.paneTaskSubject,
      examId: this.paneTaskEvent?.type === EasEventType.EXAM ? this.paneTaskEvent.id : '',
      filterKind: this.paneTaskEvent === undefined ? '' :
        this.paneTaskEvent.type === EasEventType.EXAM ? 'REVIEW' : 'HOMEWORK',
      onRequestHandled: (id: string) => {
        if (this.paneTaskId === id) this.paneTaskId = '';
        if (AppStorage.get<string>('hita_learning_open_task') === id) AppStorage.setOrCreate('hita_learning_open_task', '');
      },
      onClose: () => {
        if (linked) this.linkedTaskSheetVisible = false;
        else this.closeActiveSheet();
      },
      onBusyChanged: (busy: boolean) => { this.learningBusy = busy; }
    }).width('100%').height('100%')
      .attributeModifier(new CompatibleLightModifier(24, CompatibleSheetMaterial.isEnabled(), true));
  }

  @Builder
  calendarExportConfirmationSheet(timetable: EasTimetable) {
    Column() {
      Text('同步至手机日历')
        .fontSize(HitaDesign.title)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_TEXT_PRIMARY)
        .width('100%')
        .margin({ bottom: 20 });

      Text(timetable.name)
        .fontSize(HitaDesign.body)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_TEXT_PRIMARY)
        .width('100%')
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis });
      Row() {
        Text('自动同步')
          .fontSize(HitaDesign.body)
          .fontColor(COLOR_TEXT_PRIMARY)
          .layoutWeight(1);
        Toggle({ type: ToggleType.Switch, isOn: this.calendarExportSyncEnabled })
          .selectedColor(COLOR_PRIMARY)
          .margin(0)
          .enabled(!this.calendarExporting)
          .accessibilityText('自动同步此课表到手机日历')
          .onChange((enabled: boolean) => { this.calendarExportSyncEnabled = enabled; });
      }
      .width('100%')
      .height(56)
      .alignItems(VerticalAlign.Center)
      .margin({ top: 12, bottom: 24 });
      if (this.calendarSyncEnabled && (this.calendarSyncStatus.indexOf('未完成') >= 0 ||
        this.calendarSyncStatus.indexOf('提醒已关闭') >= 0)) {
        Text(this.calendarSyncStatus)
          .fontSize(HitaDesign.caption)
          .lineHeight(18)
          .fontColor(COLOR_TEXT_SECONDARY)
          .width('100%')
          .margin({ bottom: 16 });
      }

      Row({ space: HitaDesign.gap }) {
        HitaButton({ label: '取消', variant: HitaButtonVariant.NEUTRAL, disabled: this.calendarExporting,
          onTap: () => this.cancelCalendarExport() })
          .width(0)
          .layoutWeight(1);
        HitaButton({ label: '保存', variant: HitaButtonVariant.PRIMARY, disabled: this.calendarExporting,
          onTap: () => this.exportToCalendar() })
          .width(0)
          .layoutWeight(1);
      }
      .width('100%');
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 20, right: 20, top: 0, bottom: 20 })
    .attributeModifier(new CompatibleLightModifier(24, CompatibleSheetMaterial.isEnabled(), true));
  }

  @Builder
  tabToday() {
    Column() {
      this.todayHeader();

      Row({ space: HitaDesign.spaceMd }) {
        this.todayList(false);
        if (this.tabletColumns()) {
          this.todayList(true);
        }
      }
      .width('100%')
      .layoutWeight(1)
      .constraintSize({ maxWidth: this.homeContentLimit() })
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private todayList(secondary: boolean) {
    List({ space: HitaDesign.gap }) {
      if (!secondary) {
        ListItem() {
          Column() {
            ImmersiveHeader({ barHeight: this.todayHeroHeight() }) {
              if (CompatibleSheetMaterial.isEnabled()) {
                ImmersiveEventCard({ hero: true, content: () => { this.todayHeroCard(); } })
              } else {
                this.todayHeroCard();
              }
            }
          }
          .width('100%')
          .borderRadius(HitaDesign.heroRadius)
          .clip(true)
        }
      }

      if (secondary === this.todayAgendaOnRight()) {
        if (!this.hasTimetable) {
          ListItem() {
            this.emptyToday();
          }
        } else if (this.todayScheduleItems().length > 0) {
          ListItem() {
            this.todaySectionHeader({ title: '今日安排', countText: this.todayScheduleItems().length + ' 项' });
          }
          ForEach(this.todayScheduleItems(), (event: EasEventItem) => {
            ListItem() {
              if (CompatibleSheetMaterial.isEnabled()) {
                ImmersiveEventCard({ content: () => { this.eventRow(event, true); } })
                  .opacity(1)
              } else {
                this.eventRow(event);
              }
            }
          }, (event: EasEventItem) => Home.todayItemKey(event));
        }

        if (this.todayExamItems().length > 0) {
          ListItem() {
            this.todaySectionHeader({ title: '考试', countText: this.todayExamItems().length + ' 项' });
          }
          ForEach(this.todayExamItems(), (exam: EasEventItem) => {
            ListItem() {
              this.todayExamCard(exam);
            }
          }, (exam: EasEventItem) => Home.todayItemKey(exam));
        }
      }

      if (!this.tabletColumns() || secondary !== this.todayAgendaOnRight()) {
        ListItem() {
          this.todaySectionHeader({ title: '待办', countText: (this.remainingToday > 0 ?
            '今日截止 ' + this.remainingToday + ' 项 · ' : '') + '共 ' + this.todayLearningTaskCount + ' 项未处理' });
        }
        ListItem() {
          this.todayLearningTaskEntry();
        }
      }
    }
    .layoutWeight(1)
    .height('100%')
    .contentStartOffset(8)
    .contentEndOffset(this.dockPageInset() + 16)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  @Builder
  todayHeader() {
    Column() {
      Text(Home.greeting(this.nowTick))
        .fontSize(HitaDesign.caption)
        .fontColor(COLOR_TEXT_SECONDARY);
      Row() {
        Text((new Date(this.nowTick).getMonth() + 1).toString() + '月' +
          new Date(this.nowTick).getDate().toString() + '日')
          .fontSize(HitaDesign.display)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_TEXT_PRIMARY);
        Text(DOW_FULL[EasTimeTools.getDow(this.nowTick)])
          .fontSize(HitaDesign.body)
          .fontColor(COLOR_TEXT_SECONDARY)
          .margin({ left: HitaDesign.spaceSm, bottom: HitaDesign.space2xs });
        Blank();
        if (this.currentWeekNumber() > 0) {
          Text('第 ' + this.currentWeekNumber().toString() + ' 周')
            .fontSize(HitaDesign.caption)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_PRIMARY)
            .padding({ left: HitaDesign.spaceSm, right: HitaDesign.spaceSm, top: HitaDesign.space2xs,
              bottom: HitaDesign.space2xs })
            .margin({ bottom: HitaDesign.space2xs });
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
      .margin({ top: HitaDesign.space2xs });
    }
    .width('100%')
    .constraintSize({ maxWidth: this.homeHeaderLimit() })
    .alignItems(HorizontalAlign.Start)
    .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.spaceMd + this.statusBarInset,
      bottom: HitaDesign.spaceSm });
  }

  @Builder
  todayHeroCard() {
    Column() {
      Row() {
        HitaTag({ text: this.heroTag(), tone: this.heroTagTone(), showBackground: false });
        Blank();
        if (this.todayItems.length > 0) {
          Text('已结束 ' + this.completedTodayCount() + ' / ' + this.todayItems.length + ' 项')
            .fontSize(HitaDesign.label)
            .fontColor($r('app.color.hita_on_primary_secondary'));
        }
      }
      .width('100%');

      if (this.heroDeadline() || this.heroEvent()) {
        Text(this.heroDeadline()?.title ?? this.heroEvent()?.name ?? '')
          .fontSize(HitaDesign.title)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.hita_on_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 12 });
        Text(this.heroSubtitle())
          .fontSize(HitaDesign.caption)
          .fontColor($r('app.color.hita_on_primary_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 4 });
        Blank();
        Row() {
          Text() {
            Span(this.heroMinutesLeft() >= 60 ? Math.floor(this.heroMinutesLeft() / 60).toString() : '')
              .fontSize(HitaDesign.display)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.hita_on_primary'));
            Span(this.heroMinutesLeft() >= 60 ? ' 小时 ' : '')
              .fontSize(HitaDesign.caption)
              .fontColor($r('app.color.hita_on_primary_secondary'));
            Span((this.heroMinutesLeft() % 60).toString())
              .fontSize(HitaDesign.display)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.hita_on_primary'));
            Span(' 分钟' + this.heroCountdownSuffix())
              .fontSize(HitaDesign.caption)
              .fontColor($r('app.color.hita_on_primary_secondary'));
          }
          Blank();
          Text(this.heroTime())
            .fontSize(HitaDesign.caption)
            .fontColor($r('app.color.hita_on_primary'))
            .margin({ bottom: HitaDesign.space2xs });
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom);
        if (this.activeTodayEvent !== undefined) {
          Progress({ value: this.activeTodayEvent.getProgress(this.nowTick) * 100, total: 100, type: ProgressType.Linear })
            .width('100%')
            .height(HitaDesign.space2xs)
            .color($r('app.color.hita_on_primary'))
            .backgroundColor($r('app.color.hita_hero_chip'))
            .margin({ top: HitaDesign.spaceSm });
        }
      } else {
        Text(this.heroIdleTitle())
          .fontSize(HitaDesign.title)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.hita_on_primary'))
          .margin({ top: 12 });
        Blank();
        Row() {
          SymbolGlyph($r('sys.symbol.calendar'))
            .fontSize(HitaDesign.iconSm)
            .fontColor([$r('app.color.hita_on_primary_secondary')]);
          Text(this.tomorrowText())
            .fontSize(HitaDesign.caption)
            .fontColor($r('app.color.hita_on_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
            .margin({ left: HitaDesign.spaceXs });
        }
        .width('100%');
      }
    }
    .width('100%')
    .height(this.todayHeroHeight())
    .alignItems(HorizontalAlign.Start)
    .padding(20)
    .backgroundColor($r('app.color.hita_primary_fill'))
    .borderRadius(HitaDesign.heroRadius)
    .attributeModifier(new CompatibleMaterialModifier($r('app.color.hita_primary_fill'), true))
    .onClick(this.heroDetailAction());
  }

  @Builder
  todayExamCard(exam: EasEventItem) {
    if (CompatibleSheetMaterial.isEnabled()) {
      ImmersiveEventCard({ content: () => { this.todayExamRow(exam, true); } })
    } else {
      this.todayExamRow(exam);
    }
  }

  @Builder
  private todayLearningTaskEntry() {
    if (this.todayTaskDeck.length > 1) {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.todayTaskDeck.length > 2 && this.todayDeckDrag > 0) {
          this.todayTaskBackingLayer(3);
        }
        if (this.todayTaskDeck.length > 2 || this.todayDeckDrag > 0) {
          this.todayTaskBackingLayer(2);
        }
        this.todayTaskLayer(1);
        this.todayTaskLayer(0);
        if (this.todayDeckDrag < 0) {
          this.todayTaskLayer(-1);
        }
      }
      .width('100%')
      .padding({ right: this.todayDeckBackingLayers() * HitaDesign.spaceXs })
      .clip(true)
      .accessibilityDescription('左右滑动切换待办，当前第 ' + (this.todayTaskIndex + 1).toString() + ' 项')
      .gesture(PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: HitaDesign.spaceXs })
        .tag(TODAY_TASK_DECK_PAN)
        .onActionStart((event: GestureEvent) => { this.beginTodayDeckDrag(event); })
        .onActionUpdate((event: GestureEvent) => { this.dragTodayDeck(event.offsetX); })
        .onActionEnd((event: GestureEvent) => { this.finishTodayDeckDrag(event); })
        .onActionCancel(() => { this.settleTodayDeck(0); }))
      .onDisAppear(() => { this.resetTodayDeckMotion(); });
    } else {
      this.todayLearningTaskFace(0);
    }
  }

  @Builder
  private todayTaskBackingLayer(slot: number) {
    Row()
      .width('100%')
      .height(this.todayDeckHeight)
      .position({ x: 0, y: 0 })
      .backgroundColor(COLOR_CARD)
      .borderRadius(HitaDesign.cardRadius)
      .border({ width: 1, color: $r('app.color.hita_divider_edf1f7') })
      .scale({ x: 1, y: 1, centerX: '0%', centerY: '0%' })
      .transform3D(taskFlipProjection(slot - this.todayDeckDrag, this.getUIContext().vp2px(this.todayDeckWidth),
        this.getUIContext().vp2px(this.todayDeckHeight), this.getUIContext().vp2px(HitaDesign.spaceXs)))
      .opacity(taskFlipOpacity(slot - this.todayDeckDrag, this.todayDeckBackingLayers()))
      .accessibilityLevel('no')
      .hitTestBehavior(HitTestMode.None);
  }

  @Builder
  private todayTaskLayer(slot: number) {
    Stack() {
      this.todayLearningTaskFace(slot);
    }
    .width('100%')
    .backgroundColor(COLOR_CARD)
    .borderRadius(HitaDesign.cardRadius)
    .clip(true)
    .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
      const width: number = Number(size.width);
      const height: number = Number(size.height);
      if (slot === 0 && Number.isFinite(height) && height > 0 && Number.isFinite(width) && width > 0) {
        this.todayDeckWidth = width;
        this.todayDeckHeight = height;
      }
    })
    .scale({ x: 1, y: 1, centerX: '0%', centerY: '0%' })
    .transform3D(taskFlipProjection(slot - this.todayDeckDrag, this.getUIContext().vp2px(this.todayDeckWidth),
      this.getUIContext().vp2px(this.todayDeckHeight), this.getUIContext().vp2px(HitaDesign.spaceXs)))
    .opacity(taskFlipOpacity(slot - this.todayDeckDrag, this.todayDeckBackingLayers()))
    .hitTestBehavior(slot === 0 && !this.todayDeckMoving ? HitTestMode.Default : HitTestMode.None)
    .accessibilityLevel(slot === 0 ? 'auto' : 'no-hide-descendants');
  }

  @Builder
  private todayLearningTaskFace(slot: number) {
    Stack() {
      if (CompatibleSheetMaterial.isEnabled()) {
        ImmersiveEventCard({ content: () => { this.todayLearningTaskRow(slot, true); } })
      } else {
        this.todayLearningTaskRow(slot);
      }
    }
    .width('100%')
    .onClick(() => {
      if (slot === 0 && !this.todayDeckMoving) this.openAcademicPanel(5);
    });
  }

  @Builder
  private todayLearningTaskRow(slot: number, immersive: boolean = false) {
    // The material keeps its content builder. Resolve the task inside the row so its text observes page changes.
    Row() {
      this.todayTimeRail({ color: this.todayDeckTaskAt(slot) === undefined ? COLOR_TEXT_HINT : COLOR_PRIMARY,
        primary: Home.todayTaskTime(this.todayDeckTaskAt(slot)), secondary: '截止' });
      Column() {
        Text(this.todayDeckTaskAt(slot)?.title ?? (this.todayLearningTaskCount === 0 ? '暂无未处理待办' : '没有设为今日显示的待办'))
          .fontSize(HitaDesign.body)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
        Text(Home.todayTaskSubtitle(this.todayDeckTaskAt(slot)))
          .fontSize(HitaDesign.caption)
          .fontColor(COLOR_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: HitaDesign.space2xs });
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: HitaDesign.spaceSm });
    }
    .width('100%')
    .padding(HitaDesign.inset)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(immersive ? Color.Transparent : COLOR_CARD)
    .borderRadius(HitaDesign.cardRadius)
    .border({ width: 1, color: $r('app.color.hita_divider_edf1f7') })
    .clip(true)
    .hitTestBehavior(immersive ? HitTestMode.Transparent : HitTestMode.Default);
  }

  @Builder
  private todayExamRow(exam: EasEventItem, immersive: boolean = false) {
    Row() {
      Row()
        .width(EVENT_RAIL_WIDTH)
        .height(EVENT_RAIL_HEIGHT)
        .borderRadius(EVENT_RAIL_WIDTH / 2)
        .backgroundColor(COLOR_EXAM);
      Column() {
        Text(exam.name)
          .fontSize(HitaDesign.body)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
        Text(Home.examWhenText(exam))
          .fontSize(HitaDesign.caption)
          .fontColor(COLOR_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: HitaDesign.space2xs });
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: HitaDesign.spaceSm, right: HitaDesign.spaceSm });
      HitaTag({ text: Home.examDistanceText(exam, this.nowTick), tone: HitaTagTone.EXAM, showBackground: false });
    }
    .width('100%')
    .padding(HitaDesign.inset)
    .backgroundColor(immersive ? Color.Transparent : COLOR_CARD)
    .borderRadius(HitaDesign.cardRadius)
    .alignItems(VerticalAlign.Center)
    .onClick(() => this.openEventDetail(exam.id));
  }

  @Builder
  todaySectionHeader($$: TodaySectionLabels) {
    Row() {
      Text($$.title)
        .fontSize(HitaDesign.section)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_TEXT_PRIMARY);
      Blank();
      Text($$.countText)
        .fontSize(HitaDesign.caption)
        .fontColor(COLOR_TEXT_HINT);
    }
    .width('100%')
    .alignItems(VerticalAlign.Bottom)
    .padding({ left: HitaDesign.space2xs, right: HitaDesign.space2xs, top: HitaDesign.spaceXs });
  }

  /** Text only: import and management entries live on the timetable tab and the More page. */
  @Builder
  emptyToday() {
    Column() {
      Text('还没有可展示的课表')
        .fontSize(HitaDesign.body)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_TEXT_PRIMARY);
      Text('可在“更多”中导入或新建课表')
        .fontSize(HitaDesign.caption)
        .fontColor(COLOR_TEXT_SECONDARY)
        .margin({ top: HitaDesign.spaceXs });
    }
    .width('100%')
    .padding({ top: 28, bottom: 28 })
    .alignItems(HorizontalAlign.Center);
  }

  @Builder
  private todayTimeRail($$: TodayTimeRailOptions) {
    Row() {
      Row()
        .width(EVENT_RAIL_WIDTH)
        .height(EVENT_RAIL_HEIGHT)
        .borderRadius(EVENT_RAIL_WIDTH / 2)
        .backgroundColor($$.color);
      if ($$.primary.length > 0) {
        Column() {
          Text($$.primary)
            .fontSize(HitaDesign.body)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_TEXT_PRIMARY);
          Text($$.secondary)
            .fontSize(HitaDesign.caption)
            .fontColor(COLOR_TEXT_HINT)
            .margin({ top: HitaDesign.space2xs });
        }
        .width(52)
        .alignItems(HorizontalAlign.Start)
        .margin({ left: HitaDesign.spaceSm });
      }
    }
    .alignItems(VerticalAlign.Center);
  }

  @Builder
  eventRow(event: EasEventItem, immersive: boolean = false) {
    Row() {
      this.todayTimeRail({ color: event.type === EasEventType.CLASS ?
        Home.canvasColorCss(timetableBlockColor(event.color)) : Home.eventColor(event.type),
        primary: EasTimeTools.printTime(event.from), secondary: EasTimeTools.printTime(event.to) });

      Column() {
        Row() {
          Text(event.name)
            .fontSize(HitaDesign.body)
            .fontWeight(FontWeight.Medium)
            .fontColor(event.type === EasEventType.EXAM ? COLOR_EXAM : COLOR_TEXT_PRIMARY)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
          if (Home.todayChipText(event, this.nowTick).length > 0) {
            HitaTag({ text: Home.todayChipText(event, this.nowTick), tone: Home.todayChipTone(event, this.nowTick),
              showBackground: false })
              .margin({ left: HitaDesign.spaceXs });
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center);
        if (Home.placeTeacher(event).length > 0) {
          Text(Home.placeTeacher(event))
            .fontSize(HitaDesign.caption)
            .fontColor(COLOR_TEXT_SECONDARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: HitaDesign.space2xs });
        }
        if (event.containsTimestamp(this.nowTick)) {
          Progress({ value: event.getProgress(this.nowTick) * 100, total: 100, type: ProgressType.Linear })
            .width('100%')
            .height(HitaDesign.space2xs)
            .color(COLOR_PRIMARY)
            .backgroundColor($r('app.color.hita_selected_e8f1fb'))
            .margin({ top: HitaDesign.spaceXs });
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: HitaDesign.spaceSm });
    }
    .width('100%')
    .padding(HitaDesign.inset)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(immersive ? Color.Transparent : COLOR_CARD)
    .borderRadius(HitaDesign.cardRadius)
    .border({ width: event.containsTimestamp(this.nowTick) ? 1.5 : 1,
      color: event.containsTimestamp(this.nowTick) ? $r('app.color.hita_focus') : $r('app.color.hita_divider_edf1f7') })
    .clip(true)
    .opacity(1)
    .hitTestBehavior(immersive ? HitTestMode.Transparent : HitTestMode.Default)
    .onClick(event.type === EasEventType.CLASS || event.type === EasEventType.EXAM || event.type === EasEventType.OTHER ?
      () => this.openEventDetail(event.id) : undefined);
  }

  @Builder
  emptyTimetableActions() {
    Row({ space: HitaDesign.gap }) {
      HitaButton({ label: this.sessionInfo === undefined ? '登录教务' : '导入课表',
        buttonHeight: HitaDesign.controlHeight, fitContent: true, onTap: () => {
          if (this.sessionInfo === undefined) {
            this.openSessionSheet();
          } else {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/ImportTimetablePage' });
          }
        } });
      HitaButton({ label: '课表管理', variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.controlHeight,
        fitContent: true, onTap: () => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/TimetableManagerPage' });
        } });
    }
  }

  @Builder
  weekDates(side: number) {
    Row() {
      Text(this.wideWeekHeader() ? '时间' : this.timetableHeaderMonth(side))
        .width(TIMETABLE_GUTTER_WIDTH)
        .fontSize(this.wideWeekHeader() ? HitaDesign.caption : TIMETABLE_HEADER_EMPHASIS_FONT)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.timetableInk('date'))
        .textAlign(TextAlign.Center)
      ForEach(DOW_NAMES, (name: string, dayIndex: number) => {
        Column() {
          if (this.wideWeekHeader()) {
            Text('周' + name + '  ' + this.timetableHeaderDate(dayIndex, side))
              .fontSize(HitaDesign.body)
              .minFontSize(HitaDesign.caption)
              .maxFontSize(HitaDesign.body)
              .maxLines(1)
              .fontWeight(this.timetableHeaderIsToday(dayIndex, side) ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(this.timetableInk('date'))
          } else {
            Text(name)
              .fontSize(this.timetableHeaderIsToday(dayIndex, side) ? TIMETABLE_HEADER_EMPHASIS_FONT : TIMETABLE_HEADER_FONT)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.timetableInk('date'))
            Text(this.timetableHeaderDate(dayIndex, side))
              .fontSize(TIMETABLE_HEADER_FONT)
              .fontColor(this.timetableInk('date'))
              .margin({ top: HitaDesign.space2xs })
          }
        }
        .layoutWeight(1)
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.timetableHeaderIsToday(dayIndex, side) ? this.timetableBackdrop.todayHeader : Color.Transparent)
      }, (name: string, dayIndex: number) => dayIndex.toString() + name)
    }
    .width('100%')
    .height(TIMETABLE_HEADER_HEIGHT)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(Color.Transparent)
    .translate({ x: side * this.timetableAreaW })
  }

  @Builder
  timetableDateHeader() {
    Stack() {
      Stack() {
        if (this.weekInRange(-1)) {
          this.weekDates(-1)
        }
        this.weekDates(0)
        if (this.weekInRange(1)) {
          this.weekDates(1)
        }
      }.width('100%').height(TIMETABLE_HEADER_HEIGHT)
      .clip(this.distantWeekTransition)
      .translate({ x: this.timetableDragOffset })
      .opacity(this.weekContentOpacity())
      .animation({ duration: this.timetableAnimationDuration, curve: Curve.EaseOut })
    }.width('100%').height(TIMETABLE_HEADER_HEIGHT).clip(true)
    .hitTestBehavior(HitTestMode.None)
    .onAreaChange((oldValue: Area, newValue: Area) => {
      this.timetableDateBottom = (newValue.globalPosition.y as number) + (newValue.height as number);
    })
  }

  private neighbourHeight(side: number): number {
    return side < 0 ? this.previousHeight : this.nextHeight;
  }

  private neighbourScroll(side: number): number {
    const limit = this.timetableChromeH + this.neighbourHeight(side) + this.timetableScrollEndInset() - this.timetableAreaH;
    return Math.min(this.timetableScrollY, Math.max(0, limit));
  }

  @Builder
  weekNeighbour(side: number) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (EasTimetable.mondayMsOf(this.nowTick) === this.pageMonday(side)) {
        Column().width(this.timetableTodayColumnWidth())
          .height(Math.max(0, this.neighbourHeight(side) - this.neighbourScroll(side) - 4))
          .position({ x: TIMETABLE_GUTTER_WIDTH + (EasTimetable.dowOfMs(this.nowTick) - 1) *
            this.timetableTodayColumnWidth(), y: this.timetableChromeH })
          .backgroundColor(this.timetableBackdrop.todayHeader)
      }
      Stack({ alignContent: Alignment.TopStart }) {
        Canvas(side < 0 ? this.previousGrid : this.nextGrid)
          .width('100%').height('100%')
          .onReady(() => { this.drawWeekNeighbour(side); })
        TimetableCardMaterials({
          cards: side < 0 ? this.previousCards : this.nextCards,
          contentHeight: this.neighbourHeight(side),
          painter: side < 0 ? this.previousPainter : this.nextPainter
        })
      }.width('100%').height(this.neighbourHeight(side))
      .translate({ y: this.timetableChromeH - this.neighbourScroll(side) })
      if (!this.hasTimetableBackground()) {
        HeaderFadeMask({ maskOpacity: this.timetableFadeOpacity, rgb: COLOR_SURFACE_RGB,
          headerHeight: this.timetableChromeH })
      }
    }.width('100%').height('100%').clip(true)
    .translate({ x: side * this.timetableAreaW })
    .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }

  @Builder
  private tabletWeekButton(side: number) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(side < 0 ? $r('sys.symbol.chevron_left') : $r('sys.symbol.chevron_right'))
        .fontSize(HitaDesign.iconMd)
        .fontColor([this.timetableInk()])
    }
    .width(HitaDesign.minTouchTarget)
    .height(HitaDesign.minTouchTarget)
    .backgroundColor(Color.Transparent)
    .accessibilityText(side < 0 ? '上一周' : '下一周')
    .enabled(this.weekInRange(side) && !this.timetableAnimating)
    .opacity(this.weekInRange(side) ? 1 : 0.4)
    .onClick(() => {
      if (this.canOpenSheet() && this.timetableDragOffset === 0 && this.weekInRange(side)) {
        this.animateTimetableWeek(side);
      }
    })
  }

  @Builder
  private coursePane() {
    Column() {
      if (this.paneCourse !== undefined) {
        TimetableCoursePane({
          event: this.paneCourse,
          creaseTop: this.hinge?.horizontal ? this.hinge.start - this.statusBarInset : 0,
          creaseHeight: this.hinge?.horizontal ? this.hinge.end - this.hinge.start : 0,
          endTime: this.eventDetailEndTime(this.paneCourse),
          periodText: Home.coursePeriodText(this.paneCourse),
          dateText: Home.courseDateText(this.paneCourse.from),
          progressText: this.courseProgressText(this.paneCourse),
          revision: this.paneRevision,
          onMore: (event: EasEventItem) => this.openEventDetail(event.id),
          onTasks: (event: EasEventItem, subject: string, task: string) => this.openPaneTasks(event, subject, task),
          onResources: (event: EasEventItem) => { void this.openCourseResources(event, true); }
        })
      } else {
        Text('本周暂无课程或考试')
          .fontSize(HitaDesign.caption)
          .fontColor(COLOR_TEXT_SECONDARY)
          .margin({ top: HitaDesign.spaceLg })
      }
    }
    .width(this.paneWidth())
    .height('100%')
    .padding({ top: this.statusBarInset,
      bottom: this.hinge && !this.hinge.horizontal ? this.navBarInset : this.dockPageInset(),
      right: this.railMode() ? HitaDesign.spaceXs : HitaDesign.inset, left: HitaDesign.spaceXs })
    .backgroundColor(COLOR_SURFACE)
    .position({ x: this.homeWidth - this.railGutter() - this.paneWidth(), y: 0 })
    .clip(true)
  }

  @Builder
  private paneToggle() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph($r('sys.symbol.rectangle_righthalf_inset_filled'))
        .fontSize(HitaDesign.iconMd)
        .fontColor([CompatibleMaterialModifier.foreground(COLOR_PRIMARY)])
    }
    .width(HitaDesign.minTouchTarget)
    .height(HitaDesign.minTouchTarget)
    .backgroundColor(COLOR_NAV_ACTIVE)
    .attributeModifier(new CompatibleMaterialModifier(COLOR_NAV_ACTIVE))
    .margin({ left: HitaDesign.spaceXs })
    .flexShrink(0)
    .enabled(!this.timetableAnimating)
    .accessibilityText(this.paneHidden ? '展开课程侧栏' : '收起课程侧栏')
    .onClick(() => {
      if (this.canOpenSheet() && this.timetableDragOffset === 0) this.paneHidden = !this.paneHidden;
    })
  }

  @Builder
  private paneSelection() {
    ForEach(this.timetableCardSurfaces.filter((card: TimetableCardSurface): boolean =>
      card.eventIds.includes(this.paneCourse?.id ?? '')), (card: TimetableCardSurface) => {
      Column()
        .width(card.width + HitaDesign.space2xs)
        .height(card.height + HitaDesign.space2xs)
        .position({ x: card.left - HitaDesign.space2xs / 2, y: card.top - HitaDesign.space2xs / 2 })
        .borderRadius(card.radius + HitaDesign.space2xs / 2)
        .border({ width: HitaDesign.space2xs / 2, color: COLOR_PRIMARY })
        .hitTestBehavior(HitTestMode.None)
    }, (card: TimetableCardSurface): string => card.renderKey())
  }

  @Builder
  tabTimetable() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.hasTimetableBackground()) {
        Image(this.timetableBgUri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .hitTestBehavior(HitTestMode.None)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        if (this.timetableVideoUri.length > 0 && !this.timetableVideoFailed &&
          this.pageVisible && this.appForeground && this.currentTab === TAB_TIMETABLE) {
          TimetableVideoBackground({
            source: this.timetableVideoUri,
            onPlaybackError: () => {
              this.timetableVideoFailed = true;
              this.getUIContext().getPromptAction().showToast({ message: '当前视频无法播放，已显示静态封面' });
            }
          })
        }
        Row()
          .width('100%')
          .height('100%')
          .backgroundColor(Color.Black)
          .opacity(this.timetableMaskDepth / 100)
          .hitTestBehavior(HitTestMode.None)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }

      if (this.currentTimetable === undefined) {
        Column() {
          Blank().height(this.timetableChromeH);
          Column() {
            Text('还没有课表数据')
              .fontSize(HitaDesign.body)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.timetableInk())
            Text('暂无已导入或手动创建的课表')
              .fontSize(HitaDesign.caption)
              .fontColor(this.timetableInk())
              .margin({ top: 8, bottom: 16 })
            this.emptyTimetableActions();
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .padding(24);
        }
        .width(this.railContentWidth())
        .height('100%');
      } else {
        Stack({ alignContent: Alignment.Top }) {
          Stack({ alignContent: Alignment.Top }) {
            if (this.weekInRange(-1)) {
              this.weekNeighbour(-1)
            }
            if (this.weekInRange(1)) {
              this.weekNeighbour(1)
            }
            // Today column lives outside the scroll and starts below the date header,
            // so scrolled content never adds a second tint under the header's today cell.
            if (this.timetableTodayColumn() >= 0) {
              Column()
                .width(this.timetableTodayColumnWidth())
                .height(this.timetableTodayMaskVisibleHeight())
                .position({
                  x: TIMETABLE_GUTTER_WIDTH + this.timetableTodayColumn() * this.timetableTodayColumnWidth(),
                  y: this.timetableChromeH
                })
                .backgroundColor(this.timetableBackdrop.todayHeader)
                .hitTestBehavior(HitTestMode.None)
            }
            Scroll(this.timetableScroller) {
              Column() {
                Blank().height(this.timetableChromeH);
                Stack({ alignContent: Alignment.TopStart }) {
                  Canvas(this.timetableCanvas)
                    .width('100%')
                    .height('100%')
                    .backgroundColor(Color.Transparent)
                    .hitTestBehavior(HitTestMode.None)
                    .onReady(() => {
                      this.drawTimetableNow();
                    })
                  TimetableCardMaterials({
                    cards: this.timetableCardSurfaces,
                    contentHeight: this.timetableCanvasHeight,
                    painter: this.timetableCardPainter,
                    deleteEffects: this.courseDeleteEffects,
                    onCardClick: (key: string) => this.openCourseCard(key)
                  })
                  if (this.paneWidth() > 0 && this.paneCourse !== undefined && !this.skippingCourse) {
                    this.paneSelection()
                  }
                }
                .width('100%')
                .height(this.timetableCanvasHeight)
                .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
                // Keep the grid hit target when a native material host does not dispatch its card's click.
                .onClick((event: ClickEvent) => {
                  this.openCourseAt(event.x, event.y);
                })
                .gesture(LongPressGesture({ fingers: 1, duration: 450, repeat: false })
                  .onAction((event: GestureEvent) => {
                    const finger = event.fingerList[0];
                    if (finger) this.addCourseAt(finger.localX, finger.localY);
                  }))
                .onDisAppear(() => {
                  this.stopTimetableMarquee();
                })
                Blank().height(this.timetableScrollEndInset())
                  .onSizeChange((oldSize: SizeOptions, newSize: SizeOptions) => {
                    if (oldSize.height !== newSize.height) this.drawTimetableNow();
                  });
              }
              .width('100%')
            }
            .width('100%')
            .height('100%')
            .scrollable(ScrollDirection.Vertical)
            .scrollBar(BarState.Off)
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
            .onDidScroll(() => {
              this.timetableScrollY = this.timetableScroller.currentOffset().yOffset;
              this.updateEveningCourseHint();
              if (this.hasTimetableBackground()) {
                this.timetableFadeOpacity = 0;
                return;
              }
              this.timetableFadeOpacity = HeaderFade.opacity(this.timetableScroller.currentOffset().yOffset);
            })

            if (!this.hasTimetableBackground()) {
              HeaderFadeMask({
                maskOpacity: this.timetableFadeOpacity,
                rgb: COLOR_SURFACE_RGB,
                headerHeight: this.timetableChromeH,
                // Under the header the fade uses page + today tint, so the fixed today
                // column below stays one even tint instead of a washed-out second band.
                highlight: this.timetableTodayColumn() >= 0 ? this.timetableBackdrop.todayHeader : 0,
                highlightLeft: TIMETABLE_GUTTER_WIDTH + this.timetableTodayColumn() * this.timetableTodayColumnWidth(),
                highlightWidth: this.timetableTodayColumnWidth(),
                highlightTop: this.timetableChromeH,
                maskWidth: this.timetableAreaW
              });
            }
          }
          .width('100%').height('100%')
          .clip(this.distantWeekTransition)
          .translate({ x: this.timetableDragOffset })
          .opacity(this.weekContentOpacity())
          .animation({ duration: this.timetableAnimationDuration, curve: Curve.EaseOut })
        }
        .width(this.railContentWidth())
        .height('100%')
        .translate({ x: -this.paneSpace() / 2 })
        .backgroundColor(Color.Transparent)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .clip(true)
        .onAreaChange((oldValue: Area, newValue: Area) => {
          const width: number = newValue.width as number;
          const height: number = newValue.height as number;
          if (width !== this.timetableAreaW || height !== this.timetableAreaH) {
            this.onTimetableArea(width, height);
          }
        })
        .priorityGesture(
          PanGesture({ direction: PanDirection.Horizontal, distance: 10 })
            .tag('timetable-week')
            .onActionUpdate((event: GestureEvent) => {
              this.handleTimetablePanUpdate(event);
            })
            .onActionEnd((event: GestureEvent) => {
              this.handleTimetablePanEnd(event);
            })
            .onActionCancel(() => {
              if (!this.timetableAnimating) {
                this.animateTimetableSnapBack();
              }
            })
        )
        .onGestureJudgeBegin((info: GestureInfo, event: BaseGestureEvent) => {
          return this.judgeTimetableWeekPan(info, event);
        });
      }

      Column() {
        ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
          Row() {
            Column() {
              Text(this.currentTimetable === undefined ? '时间表' : this.holidayWeek() ? '假期' :
                '第' + this.timetableWeek.toString() + '周')
                .fontSize(HitaDesign.title)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.timetableInk())
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.timetableCampusTerm())
                .fontSize(HitaDesign.caption)
                .fontColor(this.timetableInk())
                .margin({ top: HitaDesign.space2xs })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            .backgroundColor(Color.Transparent)

            if (this.currentTimetable !== undefined && this.tabletColumns()) {
              this.tabletWeekButton(-1);
              this.tabletWeekButton(1);
              Blank().width(HitaDesign.spaceSm).flexGrow(0);
            }

            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(HitaDesign.iconMd)
                .fontColor([CompatibleMaterialModifier.foreground(COLOR_PRIMARY)]);
            }
            .width(44)
            .height(44)
            .backgroundColor(COLOR_NAV_ACTIVE)
            .attributeModifier(new CompatibleMaterialModifier(COLOR_NAV_ACTIVE))
            .flexShrink(0)
            .margin({ left: 8 })
            .accessibilityText('添加课程、考试、日程或安排自习')
            .bindMenu([
              { value: '添加课程', action: () => this.openTimetableEntry(EasEventType.CLASS) },
              { value: '添加考试', action: () => this.openTimetableEntry(EasEventType.EXAM) },
              { value: '添加日程', action: () => this.openTimetableEntry(EasEventType.OTHER) },
              { value: '安排自习', action: () => this.openAcademicPanel(9) }
            ], {
              placement: Placement.BottomRight,
              transition: TransitionEffect.scale({ x: 0.2, y: 0.2,
                centerX: '88%', centerY: 0 }).combine(TransitionEffect.OPACITY).animation({ duration: 180, curve: Curve.EaseOut })
            })

            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.slider_horizontal_2'))
                .fontSize(HitaDesign.iconMd)
                .fontColor([CompatibleMaterialModifier.foreground(COLOR_PRIMARY)]);
            }
            .width(44)
            .height(44)
            .backgroundColor(COLOR_NAV_ACTIVE)
            .attributeModifier(new CompatibleMaterialModifier(COLOR_NAV_ACTIVE))
            .flexShrink(0)
            .margin({ left: 8 })
            .accessibilityText('时间表显示设置')
            .onClick(() => {
              if (this.canOpenSheet()) {
                this.timetableDisplayOpen = true;
                this.activeSheetVisible = true;
              }
            })

            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.picture'))
                .fontSize(HitaDesign.iconMd)
                .fontColor([CompatibleMaterialModifier.foreground(COLOR_PRIMARY)]);
            }
            .width(44)
            .height(44)
            .backgroundColor(COLOR_NAV_ACTIVE)
            .attributeModifier(new CompatibleMaterialModifier(COLOR_NAV_ACTIVE))
            .flexShrink(0)
            .margin({ left: 8 })
            .accessibilityText('选择时间表背景')
            .onClick(() => {
              this.onTimetableBackgroundTap();
            })
            if ((!this.hinge || this.hinge.horizontal) && this.availablePaneWidth() > 0) {
              this.paneToggle()
            }
          }
          .width('100%')
          .height(HitaDesign.headerHeight)
          .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
          .alignItems(VerticalAlign.Center)
          .backgroundColor(Color.Transparent)
        }

        if (this.currentTimetable !== undefined) {
          this.timetableDateHeader()
        }
      }
      .width(this.railContentWidth())
      .translate({ x: -this.paneSpace() / 2 })
      .padding({ top: this.statusBarInset })
      .backgroundColor(Color.Transparent)
      .onAreaChange((oldValue: Area, newValue: Area) => {
        const height: number = newValue.height as number;
        if (height > 0 && height !== this.timetableChromeH) {
          this.timetableChromeH = height;
          if (this.timetableAreaW > 0 && this.timetableAreaH > 0) {
            this.onTimetableArea(this.timetableAreaW, this.timetableAreaH);
          }
        }
      })

      if (this.paneWidth() > 0) {
        this.coursePane()
      }

      TimetableFloatingActions({
        active: this.pageVisible && this.currentTab === TAB_TIMETABLE,
        followGrip: !this.fixedRightRail(),
        eveningVisible: this.currentTimetable !== undefined && this.showEveningCourseHint,
        returnVisible: this.showReturnToCurrentWeek(),
        returnEnabled: !this.timetableAnimating,
        interactionBlocked: this.tabTransitionRunning || this.timetableAnimating || this.activeSheetVisible,
        bottomInset: this.dockPageInset(),
        leftInset: this.floatingActionsInGutter() ? 0 : this.railGutter(),
        rightInset: this.floatingActionsInGutter() ? 0 : this.railGutter() + this.paneSpace(),
        edgeMargin: this.floatingActionsInGutter() ? DOCK_GUTTER_ACTION_EDGE : 18,
        onEvening: (): void => { this.timetableScroller.scrollEdge(Edge.Bottom, { velocity: 1200 }); },
        onReturn: (): void => { this.returnToCurrentWeek(); }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_SURFACE)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const width = newValue.width as number;
      const height = newValue.height as number;
      if (width > 0 && height > 0 && (width !== this.timetableViewportW || height !== this.timetableViewportH)) {
        this.timetableViewportW = width;
        this.timetableViewportH = height;
        this.drawTimetableNow();
      }
    })
  }

  @Builder
  tabMine() {
    Stack({ alignContent: Alignment.Top }) {
      Scroll(this.moreScroller) {
        Column() {
          Blank().height(MORE_HEADER_HEIGHT + this.statusBarInset);
          GridRow({ columns: this.tabletColumns() ? 2 : 1, gutter: { x: HitaDesign.spaceMd, y: 0 } }) {
            this.moreStudyColumn();
            this.moreCampusColumn();
          }
          .width('100%')
          .alignItems(ItemAlign.Start);
          Blank().height(this.dockPageInset() + HitaDesign.spaceLg);
        }
        .width('100%')
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
        .constraintSize({ maxWidth: this.homeContentLimit() });
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .onDidScroll(() => {
        this.moreHeaderMaskOpacity = HeaderFade.opacity(this.moreScroller.currentOffset().yOffset);
      });

      // 内容滚入抬头下方时淡入；由下至上不透明度渐高，标题区完全遮住下层内容。
      HeaderFadeMask({
        maskOpacity: this.moreHeaderMaskOpacity,
        rgb: COLOR_SURFACE_RGB,
        headerHeight: MORE_HEADER_HEIGHT + this.statusBarInset
      });

      Row() {
        Text('功能中心')
          .fontSize(HitaDesign.title)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
      }
      .width('100%')
      .height(MORE_HEADER_HEIGHT + this.statusBarInset)
      .constraintSize({ maxWidth: this.homeHeaderLimit() })
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: this.statusBarInset })
      .alignItems(VerticalAlign.Center)
      .hitTestBehavior(HitTestMode.Transparent);
    }
    .width('100%')
    .height('100%');
  }

  @Builder
  private moreStudyColumn() {
    GridCol({ span: 1 }) {
      Column() {
        this.userCard();

        Row() {
          this.moreShortcut({
            symbol: $r('sys.symbol.calendar'),
            title: '最近课表',
            subtitle: this.importing ? '正在准备课表…' :
              this.recentTimetable === undefined ? '暂无课表' : this.recentTimetable.name,
            action: () => { void this.openRecentTimetable(); }
          });
          Blank().width(HitaDesign.gap);
          this.moreShortcut({
            symbol: $r('sys.symbol.doc_plaintext'),
            title: '课表管理',
            subtitle: this.timetableCount === 0 ? '暂无课表' : '共 ' + this.timetableCount.toString() + ' 张课表',
            action: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/TimetableManagerPage' });
            }
          });
        }
        .width('100%')
        .padding({ top: HitaDesign.gap });

        this.moreSectionTitle('课表工具');
        Column() {
          this.desktopWidgetSettings();
          HitaListRow({ symbol: $r('sys.symbol.checkmark_square'), title: '学习待办', subtitle: '课程作业、考试复习与其他待办',
            divider: true, onTap: () => {
              this.openAcademicPanel(5);
            } });
          HitaListRow({ symbol: $r('sys.symbol.repeat_1'), title: '导入课表',
            subtitle: this.importing ? '正在从教务系统同步' : '从教务系统同步当前学期', divider: true, onTap: () => {
              this.openImportTimetableSheet();
            } });
          HitaListRow({ symbol: $r('sys.symbol.person_2_fill'), title: '好友课表',
            subtitle: '分享课表口令，查找共同空闲', divider: true, onTap: () => {
              this.openAcademicPanel(7);
            } });
          HitaListRow({ symbol: $r('sys.symbol.calendar'),
            title: this.calendarExporting ? '正在同步至手机日历…' : '同步至手机日历',
            subtitle: this.currentTimetable === undefined ? '暂无课表' : this.currentTimetable.name, divider: true,
            onTap: () => {
              this.requestCalendarExport();
            } });
        }
        .width('100%')
        .padding({ top: HitaDesign.space2xs, bottom: HitaDesign.space2xs })
        .backgroundColor(COLOR_CARD)
        .borderRadius(HitaDesign.cardRadius);

        this.moreSectionTitle('教务功能');
        Column() {
          HitaListRow({ symbol: $r('sys.symbol.calendar'), title: '考试',
            subtitle: '查询教务考试或手动添加安排', onTap: () => {
              this.openAcademicPanel(1);
            } });
          HitaListRow({ symbol: $r('sys.symbol.doc_plaintext'), title: '成绩管理',
            subtitle: '查询成绩、分数分布与学期趋势', divider: true, onTap: () => {
              this.openAcademicPanel(2);
            } });
          HitaListRow({ symbol: $r('sys.symbol.course'),
            title: this.sessionInfo?.campus === EasCampus.SHENZHEN ? '选课' : '查看已选课程',
            subtitle: this.sessionInfo?.campus === EasCampus.SHENZHEN && !this.sessionInfo?.demoMode ?
              '分类选课、模拟排课与已选课程' : '查看下学期已选课程与周表', divider: true, onTap: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/CourseSelectionPage' });
            } });
          HitaListRow({ symbol: $r('sys.symbol.graduationcap'), title: '学分查询',
            subtitle: '培养方案完成度与分类学分统计', divider: true, onTap: () => {
              this.openAcademicPanel(3);
            } });
          HitaListRow({ symbol: $r('sys.symbol.magnifyingglass'), title: '空教室',
            subtitle: '查询空闲时段与场地借用', divider: true, onTap: () => {
              this.openAcademicPanel(4);
            } });
        }
        .width('100%')
        .padding({ top: HitaDesign.space2xs, bottom: HitaDesign.space2xs })
        .backgroundColor(COLOR_CARD)
        .borderRadius(HitaDesign.cardRadius);
      }
      .width('100%');
    }
  }

  @Builder
  private moreCampusColumn() {
    GridCol({ span: 1 }) {
      Column() {
        this.moreSectionTitle('校园生活');
        Column() {
          HitaListRow({ symbol: $r('sys.symbol.creditcard'), title: '校园卡',
            disabled: !CampusPortal.canUseCampusCard(this.sessionInfo),
            subtitle: CampusPortal.canUseCampusCard(this.sessionInfo) ?
              (this.sessionInfo?.campus === EasCampus.WEIHAI ? '查询校园卡余额' : '查询余额与消费统计') : '请先登录教务系统',
            onTap: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/CampusCardPage' });
            } });
          HitaListRow({ symbol: $r('sys.symbol.wallet'), title: '财务查询',
            subtitle: (this.sessionInfo?.campus ?? EasCampus.SHENZHEN) === EasCampus.SHENZHEN ?
              '学宿费、报销与项目经费' : '缴费平台与财务服务', divider: true, onTap: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/FinancePage',
                params: { campus: this.sessionInfo?.campus ?? EasCampus.SHENZHEN } });
            } });
          HitaListRow({ symbol: $r('sys.symbol.book'), title: '图书馆',
            subtitle: CampusPortal.library(this.sessionInfo).title,
            divider: true, onTap: () => {
              const library = CampusPortal.library(this.sessionInfo);
              if (library === CampusPortal.weihaiLibrary || library === CampusPortal.benbuLibrary) {
                this.getUIContext().getRouter().pushUrl({ url: 'pages/CampusLibraryPage',
                  params: { campus: library === CampusPortal.weihaiLibrary ? EasCampus.WEIHAI : EasCampus.BENBU } });
                return;
              }
              this.getUIContext().getRouter().pushUrl({ url: 'pages/ShenzhenLibraryPage' });
            } });
          HitaListRow({ symbol: $r('sys.symbol.folder'), title: '课程资料',
            subtitle: '按课程名称或课号搜索资料', divider: true, onTap: () => {
              this.getUIContext().getRouter().pushUrl({
                url: 'pages/CourseResourcesPage', params: { mode: 'search' }
              });
            } });
        }
        .width('100%')
        .padding({ top: HitaDesign.space2xs, bottom: HitaDesign.space2xs })
        .backgroundColor(COLOR_CARD)
        .borderRadius(HitaDesign.cardRadius);
        this.moreSectionTitle('设置');
        Column() {
          this.classReminderSettings();
          this.timetableUpdateSettings();
          this.appearanceSettings();
          this.assistantDockSettings();
        }
        .width('100%')
        .padding({ top: HitaDesign.space2xs, bottom: HitaDesign.space2xs })
        .backgroundColor(COLOR_CARD)
        .borderRadius(HitaDesign.cardRadius);

        this.moreSectionTitle('更多');
        Column() {
          HitaListRow({ symbol: $r('sys.symbol.doc_text'), title: '资讯',
            subtitle: '博客与通知', onTap: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/NewsPage' });
            } });
          HitaListRow({ symbol: $r('sys.symbol.link'), title: '常用入口',
            subtitle: '校园网站与课程攻略', divider: true, onTap: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/PortalsPage' });
            } });
          HitaListRow({ symbol: $r('sys.symbol.magnifyingglass'), title: '办事查',
            subtitle: '校内办事与联系方式', divider: true, onTap: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/CampusContactsPage',
                params: { campus: this.sessionInfo?.campus ?? EasCampus.SHENZHEN } });
            } });
          HitaListRow({ symbol: $r('sys.symbol.envelope'), title: '校长信箱',
            subtitle: '向学校反映问题与提出建议', divider: true, onTap: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/PresidentMailboxPage',
                params: { campus: this.sessionInfo?.campus ?? EasCampus.SHENZHEN } });
            } });
          HitaListRow({ symbol: $r('sys.symbol.doc_plaintext'), title: '备份与恢复',
            subtitle: '课表、设置与背景', divider: true, onTap: () => this.openBackupSheet() });
          HitaListRow({ symbol: $r('sys.symbol.doc_plaintext'), title: '公告',
            subtitle: '版本更新 · 服务与故障通知', divider: true, onTap: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/NoticesPage' });
            } });
          HitaListRow({ symbol: $r('sys.symbol.info_circle'), title: '关于',
            subtitle: '关于HITA NEXT', divider: true, onTap: () => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/AppAboutPage' });
            } });
        }
        .width('100%')
        .padding({ top: HitaDesign.space2xs, bottom: HitaDesign.space2xs })
        .backgroundColor(COLOR_CARD)
        .borderRadius(HitaDesign.cardRadius);
      }
      .width('100%');
    }
  }

  private openDesktopWidgetManager(): void {
    try {
      formProvider.openFormManager({
        bundleName: 'cn.berry.hitanext',
        abilityName: 'NextClassFormAbility',
        parameters: {
          'ohos.extra.param.key.form_dimension': formInfo.FormDimension.Dimension_2_2,
          'ohos.extra.param.key.form_name': 'LessonCountdownCard',
          'ohos.extra.param.key.module_name': 'entry'
        }
      });
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '请长按桌面 HITA 图标，选择服务卡片' });
    }
  }

  /** 与课表详情中点击课程展开的二级菜单相同：分隔线下逐行列出单一选项。 */
  @Builder
  desktopWidgetSettings() {
    Column() {
      HitaListRow({ symbol: $r('sys.symbol.clock'), title: '桌面服务卡片', subtitle: '课程倒计时、考试与学习待办',
        accessory: HitaRowAccessory.DISCLOSURE, expanded: this.widgetMenuExpanded, onTap: () => {
          this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseInOut }, () => {
            this.widgetMenuExpanded = !this.widgetMenuExpanded;
          });
        } });
      if (this.widgetMenuExpanded) {
        Column() {
        ImmersiveHeader({ barHeight: this.widgetMaterialHeight, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Column() {
          Column() {
            Row() {
              Text('设置桌面服务卡片')
                .fontSize(HitaDesign.body)
                .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_TEXT_PRIMARY) :
                  COLOR_TEXT_PRIMARY)
                .layoutWeight(1)
                .maxLines(1);
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(HitaDesign.iconXs)
                .fontColor([$r('app.color.hita_text_hint_b2b8c4')])
                .width(HitaDesign.iconSm).height(HitaDesign.iconLg).flexShrink(0)
                .accessibilityLevel('no')
                .margin({ left: HitaDesign.spaceXs });
            }
            .width('100%')
            .constraintSize({ minHeight: 48 })
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.openDesktopWidgetManager();
            });
            Row() {
              Text('自定义背景')
                .fontSize(HitaDesign.body)
                .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_TEXT_PRIMARY) :
                  COLOR_TEXT_PRIMARY)
                .layoutWeight(1)
                .maxLines(1);
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(HitaDesign.iconXs)
                .fontColor([$r('app.color.hita_text_hint_b2b8c4')])
                .width(HitaDesign.iconSm).height(HitaDesign.iconLg).flexShrink(0)
                .accessibilityLevel('no')
                .margin({ left: HitaDesign.spaceXs });
            }
            .width('100%')
            .constraintSize({ minHeight: 48 })
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.openWidgetBackgroundSheet();
            });
          }
          .width('100%')
          .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.space2xs, bottom: HitaDesign.space2xs })
          .backgroundColor($r('app.color.hita_control'))
          .borderRadius(HitaDesign.radiusMd)
          .attributeModifier(new CompatibleMaterialModifier($r('app.color.hita_control'), false,
            CompatibleSheetMaterial.isEnabled()))
          .alignItems(HorizontalAlign.Start);
        }
        .width('100%')
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.space2xs, bottom: HitaDesign.spaceSm })
        .onAreaChange((_old: Area, area: Area) => {
          const height: number = Number(area.height);
          if (height > 0 && Math.abs(height - this.widgetMaterialHeight) > 1) {
            this.widgetMaterialHeight = height;
          }
        })
        }
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY);
      }
    }
    .width('100%')
    .clip(true)
    .alignItems(HorizontalAlign.Start);
  }

  @Builder
  assistantDockSettings() {
    Column() {
      HitaListRow({ symbol: $r('sys.symbol.AI_message'), title: '显示底部助手入口',
        subtitle: this.assistantDockVisible ? '已开启' : '已关闭',
        accessory: HitaRowAccessory.DISCLOSURE, expanded: this.assistantDockExpanded, divider: true, onTap: () => {
          this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseInOut }, () => {
            this.assistantDockExpanded = !this.assistantDockExpanded;
          });
        } });
      if (this.assistantDockExpanded) {
        Column() {
          ImmersiveHeader({ barHeight: 60, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
            Row({ space: HitaDesign.spaceXs }) {
              MoreSettingChoice({ group: 'assistant_dock', value: 'on', label: '开启',
                accessibilityLabel: '显示底部助手入口：开启', selected: this.assistantDockVisible,
                available: !this.assistantDockSaving, onSelect: () => { void this.setAssistantDockVisible(true); } });
              MoreSettingChoice({ group: 'assistant_dock', value: 'off', label: '关闭',
                accessibilityLabel: '显示底部助手入口：关闭', selected: !this.assistantDockVisible,
                available: !this.assistantDockSaving, onSelect: () => { void this.setAssistantDockVisible(false); } });
            }
            .width('100%')
            .padding({ left: HitaDesign.spaceMd, right: HitaDesign.spaceMd, top: HitaDesign.space2xs,
              bottom: HitaDesign.spaceSm })
          }
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY);
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start);
  }

  @Builder
  timetableUpdateSettings() {
    if (this.currentTimetable && EasTimetableImporter.isEasTimetable(this.currentTimetable)) {
      Column() {
        HitaListRow({ symbol: $r('sys.symbol.repeat_1'), title: '课表自动更新',
          subtitle: this.currentTimetable.name, divider: true,
          accessory: HitaRowAccessory.DISCLOSURE, expanded: this.updateSettingsExpanded, onTap: () => {
            this.updateSettingsExpanded = !this.updateSettingsExpanded;
          } })
        if (this.updateSettingsExpanded) {
          ImmersiveHeader({ barHeight: 60, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
            Row({ space: HitaDesign.spaceXs }) {
              this.updateOption(TimetableUpdateMode.MANUAL, '手动')
              this.updateOption(TimetableUpdateMode.CONFIRM, '先确认')
              this.updateOption(TimetableUpdateMode.AUTO, '自动')
            }
            .width('100%')
            .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.space2xs, bottom: HitaDesign.spaceSm })
          }
          Row({ space: HitaDesign.spaceXs }) {
            Text(this.updateMode === TimetableUpdateMode.AUTO ? '调课、删课或有冲突时先确认' :
              (this.updateMode === TimetableUpdateMode.MANUAL ? '仅手动检查' : '发现变动后先核对'))
              .fontSize(HitaDesign.caption).fontColor(COLOR_TEXT_SECONDARY).layoutWeight(1)
            HitaButton({ label: this.timetableUpdateChecking ? '检查中' : '检查更新', fitContent: true,
              variant: HitaButtonVariant.SECONDARY, buttonHeight: UPDATE_CHECK_HEIGHT,
              disabled: this.timetableUpdateChecking || this.updateModeSaving || this.importing,
              onTap: () => { void this.checkTimetableUpdate(true, true); } })
              .responseRegion({ x: 0, y: (UPDATE_CHECK_HEIGHT - HitaDesign.minTouchTarget) / 2,
                width: '100%', height: HitaDesign.minTouchTarget })
          }
          .width('100%')
          .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: HitaDesign.spaceSm })
        }
      }.width('100%')
    }
  }

  @Builder
  updateOption(mode: TimetableUpdateMode, label: string) {
    MoreSettingChoice({ group: 'timetable_update', value: mode, label: label, accessibilityLabel: '课表自动更新：' + label,
      selected: this.updateMode === mode, available: !this.updateModeSaving && !this.timetableUpdateChecking,
      onSelect: () => { void this.setUpdateMode(mode); } })
  }

  @Builder
  appearanceSettings() {
    Column() {
      HitaListRow({ symbol: $r('sys.symbol.moon'), title: '深色模式',
        subtitle: this.appearanceMode === AppearanceMode.DARK ? '已开启' :
          (this.appearanceMode === AppearanceMode.LIGHT ? '已关闭' : '跟随系统'),
        accessory: HitaRowAccessory.DISCLOSURE, expanded: this.appearanceExpanded, divider: true, onTap: () => {
          this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseInOut }, () => {
            this.appearanceExpanded = !this.appearanceExpanded;
          });
        } });
      if (this.appearanceExpanded) {
        Column() {
          ImmersiveHeader({ barHeight: 60, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
            Row({ space: 8 }) {
              this.appearanceOption(AppearanceMode.DARK, '开启');
              this.appearanceOption(AppearanceMode.LIGHT, '关闭');
              this.appearanceOption(AppearanceMode.SYSTEM, '跟随系统');
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 4, bottom: 12 })
          }
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY);
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start);
  }

  @Builder
  appearanceOption(mode: AppearanceMode, label: string) {
    MoreSettingChoice({ group: 'appearance_mode', value: mode, label: label, accessibilityLabel: '深色模式：' + label,
      selected: this.appearanceMode === mode, available: !this.appearanceBusy,
      onSelect: () => { void this.selectAppearance(mode); } });
  }

  private editNickname(): void {
    if (this.nicknameDialog || !this.sessionSheetInfo || !this.sessionSheetOpen || !this.activeSheetVisible) return;
    const profile = EasNicknameStore.profile(this.nicknameProfiles, this.sessionSheetInfo);
    const generation = this.sheetRequestGeneration;
    this.nicknameDialog = new CustomDialogController({
      builder: EasNicknameDialog({
        initial: profile,
        academicName: EasNicknameStore.academicName(this.sessionSheetInfo),
        dismiss: (): void => { this.nicknameDialog?.close(); },
        finish: (): void => { this.nicknameDialog = undefined; },
        onSave: (nickname: string): void => {
          if (!this.sessionSheetOpen || !this.activeSheetVisible || this.sessionWebVisible ||
            generation !== this.sheetRequestGeneration || EasAvatarStore.owner(this.sessionSheetInfo) !== profile.owner) {
            this.nicknameDialog?.close();
            return;
          }
          try {
            const ctx = this.getUIContext().getHostContext() as common.Context;
            this.nicknameProfiles = EasNicknameStore.save(ctx, profile.owner, nickname);
            this.nicknameDialog?.close();
          } catch (_) {
            this.getUIContext().getPromptAction().showToast({ message: '昵称保存失败，请重试' });
          }
        }
      }),
      customStyle: true, autoCancel: true, alignment: DialogAlignment.Center
    });
    try { this.nicknameDialog.open(); } catch (_) {
      this.nicknameDialog = undefined;
    }
  }

  private async changeAvatar(): Promise<void> {
    if (this.avatarBusy || !this.sessionSheetInfo) return;
    const owner = EasAvatarStore.owner(this.sessionSheetInfo);
    const generation = this.sheetRequestGeneration;
    const current = (): boolean => this.sessionSheetOpen && this.activeSheetVisible && !this.sessionWebVisible &&
      generation === this.sheetRequestGeneration && EasAvatarStore.owner(this.sessionSheetInfo) === owner;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.avatarBusy = true;
    try {
      let reset = false;
      if (EasAvatarStore.uri(this.avatarPaths, this.sessionSheetInfo)) {
        try {
          const choice = await this.getUIContext().getPromptAction().showActionMenu({
            title: '更换头像',
            buttons: [{ text: '从相册选择', color: COLOR_PRIMARY },
              { text: '恢复默认头像', color: COLOR_PRIMARY }]
          });
          if (!current() || (choice.index !== 0 && choice.index !== 1)) return;
          reset = choice.index === 1;
        } catch (_) { return; }
      }
      if (reset) {
        EasAvatarStore.remove(ctx, owner);
      } else if (!await EasAvatarStore.pick(ctx, owner, current,
        (uri, path) => this.cropPhoto(uri, path, true, current))) {
        return;
      }
      this.avatarPaths = EasAvatarStore.list(ctx);
    } catch (_) {
      if (current()) this.getUIContext().getPromptAction().showToast({ message: '头像更新失败，请重试' });
    } finally {
      this.avatarBusy = false;
    }
  }

  @Builder
  userCard() {
    Row() {
      AccountAvatar({ avatarId: 'eas-account-avatar',
        inactive: this.sessionInfo === undefined || this.sessionInfo.loginExpired,
        uri: EasAvatarStore.uri(this.avatarPaths, this.sessionInfo) })
      Column() {
        Text(this.sessionInfo === undefined ? '未登录教务' :
          this.sessionInfo.loginExpired ? '已过期教务' :
          EasNicknameStore.displayOverride(this.nicknameProfiles, this.sessionInfo) ||
            (this.sessionInfo.demoMode ? '已登录' : Home.accountTitle(this.sessionInfo)))
          .fontSize(HitaDesign.section)
          .fontWeight(FontWeight.Medium)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor(COLOR_TEXT_PRIMARY);
        Text(this.sessionInfo === undefined ? '点击进行教务登录' :
          this.sessionInfo.demoMode ? '本地数据' :
          this.sessionInfo.loginExpired ? Home.campusName(this.sessionInfo.campus) + ' · 点击重新登录' :
          Home.campusName(this.sessionInfo.campus))
          .fontSize(HitaDesign.caption)
          .fontColor(COLOR_TEXT_SECONDARY)
          .margin({ top: HitaDesign.space2xs })
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: HitaDesign.spaceSm });
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(HitaDesign.iconXs)
        .fontColor([COLOR_TEXT_SECONDARY])
        .width(HitaDesign.iconSm).height(HitaDesign.iconLg).flexShrink(0)
        .accessibilityLevel('no');
    }
    .width('100%')
    .padding(HitaDesign.inset)
    .backgroundColor(COLOR_CARD)
    .borderRadius(HitaDesign.cardRadius)
    .margin({ top: HitaDesign.spaceXs })
    .onClick(() => {
      this.openSessionSheet();
    });
  }

  @Builder
  courseDetailSheet(event: EasEventItem) {
    CourseDetailContent({
      event: event, endTime: this.eventDetailEndTime(event), periodText: Home.coursePeriodText(event),
      dateText: Home.courseDateText(event.from), progressText: this.courseProgressText(event),
      textColor: this.timetableTextColor, busy: this.skippingCourse,
      courseColorEditing: $courseColorEditing, courseColorPreview: $courseColorPreview,
      onSaveColor: async (color: number) => { await this.saveCourseColor(event, color); },
      onResources: () => { void this.openCourseResources(event); },
      onEdit: () => { void this.editCourse(event); },
      onDelete: () => {
        if (event.type === EasEventType.EXAM) void this.confirmDeleteExam(event);
        else void this.confirmSkipCourse(event);
      }
    })
  }

  private async openCourseResources(event: EasEventItem, fromPane: boolean = false): Promise<void> {
    if (this.skippingCourse || event.type !== EasEventType.CLASS) return;
    if (fromPane) {
      if (!this.canOpenSheet() || this.paneCourse?.id !== event.id || this.timetableAnimating) return;
    } else {
      if (!this.activeSheetVisible) return;
      await this.closeCourseSheetBeforeSkip();
    }
    if (!this.pageVisible) return;
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/CourseResourcesPage',
      params: { timetableId: event.timetableId, subjectId: event.subjectId, name: event.name }
    }).catch(() => {
      try { this.getUIContext().getPromptAction().showToast({ message: '无法打开课程资料' }); } catch (_) {}
    });
  }

  /** Same confirmation and wording as the exam page; the exam leaves the grid once the sheet has closed. */
  private async confirmDeleteExam(event: EasEventItem): Promise<void> {
    if (this.skippingCourse || !this.pageVisible || !this.activeSheetVisible || !this.courseSheetOpen ||
      this.selectedCourse?.id !== event.id || event.type !== EasEventType.EXAM) {
      return;
    }
    this.skippingCourse = true;
    const sheetGeneration: number = this.sheetRequestGeneration;
    let deleted: boolean = false;
    try {
      const result = await this.getUIContext().getPromptAction().showDialog({
        title: '删除考试',
        message: '确定删除“' + event.name + '”吗？',
        buttons: [
          { text: '取消', color: $r('app.color.hita_text_secondary') },
          { text: '删除', color: $r('app.color.hita_error') }
        ]
      });
      if (result.index !== 1 || sheetGeneration !== this.sheetRequestGeneration || !this.pageVisible ||
        !this.activeSheetVisible) {
        return;
      }
      await RdbHelper.getInstance().deleteEvent(event.id);
      deleted = true;
      await this.closeCourseSheetBeforeSkip();
      this.timetableEvents = this.timetableEvents.filter((item: EasEventItem): boolean => item.id !== event.id);
      this.todayItems = this.todayItems.filter((item: EasEventItem): boolean => item.id !== event.id);
      this.updateTodayHighlights();
      this.drawTimetableNow();
      if (this.pageVisible) this.getUIContext().getPromptAction().showToast({ message: '考试已删除' });
    } catch (_) {
      // Dismissing the dialog is cancellation; only a confirmed write can fail.
      if (deleted === false && this.pageVisible && sheetGeneration === this.sheetRequestGeneration &&
        this.activeSheetVisible) {
        this.getUIContext().getPromptAction().showToast({ message: '删除失败，请重试' });
      }
    } finally {
      this.skippingCourse = false;
      if (deleted) {
        NextClassWidgetService.scheduleRefresh();
        if (this.classReminderEnabled || this.examReminderEnabled) {
          try {
            const host: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
            await ClassReminderScheduler.sync(host);
          } catch (_) {
            console.warn('Failed to update reminders after deleting an exam');
          }
        }
        if (this.pageVisible) await this.refreshSummaries(true).catch(() => {});
      }
    }
  }

  private async editCourse(event: EasEventItem): Promise<void> {
    if (this.skippingCourse) return;
    const parts = event.displayParts;
    if (parts) {
      this.getUIContext().showTextPickerDialog({
        range: parts.map((part: EasEventItem): string =>
          '编辑 ' + EasTimeTools.printTime(part.from) + ' – ' + EasTimeTools.printTime(part.to)),
        selected: 0, canLoop: false,
        onAccept: (result: TextPickerResult) => {
          const part = parts[Number(result.index)];
          if (part && this.courseSheetOpen && this.selectedCourse?.id === event.id) void this.editCourse(part);
        }
      });
      return;
    }
    await this.closeCourseSheetBeforeSkip();
    if (!this.pageVisible) return;
    this.returningFromCourseEditor = true;
    this.getUIContext().getRouter().pushUrl({ url: 'pages/AddEventPage',
      params: { id: event.id, type: event.type === EasEventType.EXAM ? 'EXAM' : 'CLASS',
        timetableId: event.timetableId } }).catch(() => {
      this.returningFromCourseEditor = false;
      this.getUIContext().getPromptAction().showToast({
        message: event.type === EasEventType.EXAM ? '无法打开考试编辑，请重试' : '无法打开课程编辑，请重试' });
    });
  }

  private static canvasColorCss(argb: number): string {
    const r: number = (argb >> 16) & 0xFF;
    const g: number = (argb >> 8) & 0xFF;
    const b: number = argb & 0xFF;
    return 'rgb(' + r.toString() + ',' + g.toString() + ',' + b.toString() + ')';
  }

  private async showCampusWebsiteNotice(): Promise<void> {
    if (!this.sessionSheetOpen || this.campusWebsiteNoticeOpen) return;
    this.campusWebsiteNoticeOpen = true;
    try {
      await this.getUIContext().getPromptAction().showDialog({
        title: '校方网页访问说明',
        message: '你选择校区并打开教务入口后，HITA NEXT 会在应用内浏览器中加载校方网站提供的网页。' +
          '网页上的校名、校徽等标识来自校方网站，表明当前网页的来源。账号验证和验证码校验由校方系统完成。' +
          'HITA NEXT 使用校方登录会话读取所选校区的教务数据。\n\n' +
          'HITA NEXT 是由学生独立开发和运营的第三方应用，技术支持由开发者提供。' +
          '校方网页及其中标识的相关权利归各自权利人。',
        buttons: [{ text: '知道了', color: COLOR_PRIMARY }]
      });
    } catch (_) {
      // The system can dismiss the dialog without a button selection.
    } finally {
      this.campusWebsiteNoticeOpen = false;
    }
  }

  @Builder
  sessionSheet() {
    if (this.sessionWebVisible) {
      EasLoginPage({
        campusCode: this.sessionSheetCampus,
        studentType: this.sessionSheetCampus === 'SHENZHEN' ? '1' : this.sessionSheetStudentType,
        active: this.activeSheetVisible && this.sessionSheetOpen,
        onCancel: () => this.closeActiveSheet(),
        onLoggedIn: (session: EasSession) => this.onSessionLoggedIn(this.sessionSheetCampus, session)
      })
        .width('100%')
        .height('100%')
        .attributeModifier(new CompatibleLightModifier(HitaDesign.heroRadius, CompatibleSheetMaterial.isEnabled(), true));
    } else {
      this.sessionAccountPanel();
    }
  }

  @Builder
  credentialSettings() {
    EasCredentialEditor({
      studentId: this.sessionSheetInfo?.stuId ?? '',
      sessionGeneration: this.sessionSheetInfo?.sessionGeneration ?? 0,
      credentialRevision: this.sessionSheetInfo?.credentialRevision ?? 0,
      trustDevice: this.sessionSheetInfo?.trustDevice === true,
      onEditing: (editing: boolean) => {
        this.editingCredentials = editing;
        this.updateHomeKeyboardAvoidMode();
      },
      onSave: async (studentId: string, generation: number, revision: number, trustDevice: boolean,
        credentials?: EasCredentials): Promise<void> => {
        // ArkUI 会复用组件的回调。读取当前弹层状态，并与点击时的账号和版本比对。
        const current = this.sessionSheetInfo;
        if (!this.sessionSheetOpen || current?.campus !== EasCampus.SHENZHEN ||
          current.stuId !== studentId || current.sessionGeneration !== generation ||
          current.credentialRevision !== revision) throw new Error('当前账号已变化');
        if (credentials !== undefined) {
          await EasSessionStore.getInstance().configureCredentials(current,
            () => EasCredentialStore.save(current.campus, credentials), trustDevice);
        } else {
          await EasSessionStore.getInstance().updateCredentialTrustDevice(current, trustDevice);
        }
      },
      onDelete: async (studentId: string, generation: number, revision: number): Promise<void> => {
        const current = this.sessionSheetInfo;
        if (!this.sessionSheetOpen || current?.campus !== EasCampus.SHENZHEN ||
          current.stuId !== studentId || current.sessionGeneration !== generation ||
          current.credentialRevision !== revision) throw new Error('当前账号已变化');
        await EasSessionStore.getInstance().configureCredentials(current, undefined);
      }
    })
      .width('100%')
      .margin({ top: HitaDesign.gap });
  }

  @Builder
  sessionAccountPanel() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row() {
          HeaderBackButton({
            onBack: () => {
              if (this.sessionDemoVisible) {
                this.sessionDemoVisible = false;
              } else {
                this.closeActiveSheet();
              }
            }
          })
            .margin({ right: HitaDesign.spaceSm });
          Column() {
            Text(this.sessionDemoVisible ? '使用本地数据' : '教务认证')
              .fontSize(HitaDesign.title)
              .maxFontSize(HitaDesign.title)
              .minFontSize(HitaDesign.body)
              .maxLines(1)
              .fontWeight(FontWeight.Medium)
              .fontColor(COLOR_TEXT_PRIMARY);
            Text(this.sessionDemoVisible ? '载入内置课表与示例数据' :
              this.sessionSheetInfo === undefined ? '请登录教务账号以继续' :
                this.sessionSheetInfo.demoMode ? '当前账号' : '当前教务会话')
              .fontSize(HitaDesign.caption)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontColor(COLOR_TEXT_SECONDARY)
              .margin({ top: HitaDesign.space2xs });
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start);

          if (!this.sessionDemoVisible && !this.sessionSheetLoading && this.sessionSheetInfo !== undefined) {
            HeaderActionButton({ label: '更改头像', onTap: () => { void this.changeAvatar(); } })
              .margin({ right: HitaDesign.spaceXs })
            HeaderActionButton({ label: '修改昵称', onTap: () => this.editNickname() })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center);
      }

      if (this.sessionDemoVisible) {
        EasLocalDataConfirmation({
          campus: Home.campusFromCode(this.sessionSheetCampus),
          active: this.activeSheetVisible && this.sessionSheetOpen,
          onConfirmed: (session: EasSession) => this.onSessionLoggedIn(this.sessionSheetCampus, session)
        })
          .margin({ top: HitaDesign.spaceMd });
      } else {
        Column() {
          HitaListRow({ symbol: $r('sys.symbol.info_circle'), title: '说明', subtitle: '校方网页来源与账号验证',
            onTap: () => { void this.showCampusWebsiteNotice(); } });
        }
        .width('100%')
        .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface_soft_f8fafd')))
        .border({ width: 1, color: $r('app.color.hita_divider_e3eaf2') })
        .borderRadius(HitaDesign.cardRadius)
        .margin({ top: HitaDesign.spaceMd });

        Column() {
          Text('认证校区')
            .fontSize(HitaDesign.caption)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_TEXT_SECONDARY)
            .width('100%');

          this.sessionCampusSelector();
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .margin({ top: HitaDesign.spaceMd });

        if (this.sessionSheetCampus !== 'SHENZHEN') {
          Column() {
            CourseModeSegment({
              labels: ['本科', '研究生'],
              selectedIndex: this.sessionSheetStudentType === '2' ? 1 : 0,
              onSelect: (index: number) => this.selectSessionStudentType(index)
            });
          }
          .width('100%')
          .margin({ top: HitaDesign.spaceXs });
        }

        if (this.sessionSheetLoading) {
          Row({ space: HitaDesign.spaceXs }) {
            LoadingProgress().width(HitaDesign.iconMd).height(HitaDesign.iconMd).color(COLOR_PRIMARY);
            Text('正在读取账号信息').fontSize(HitaDesign.caption).fontColor(COLOR_TEXT_SECONDARY);
          }
          .width('100%')
          .margin({ top: HitaDesign.spaceMd });
        } else if (this.sessionSheetInfo !== undefined) {
          Row() {
            Stack({ alignContent: Alignment.BottomEnd }) {
              AccountAvatar({ avatarId: 'eas-sheet-avatar',
                inactive: this.sessionSheetInfo.loginExpired,
                uri: EasAvatarStore.uri(this.avatarPaths, this.sessionSheetInfo) })
              Stack() {
                SymbolGlyph($r('sys.symbol.pencil_line'))
                  .fontSize(HitaDesign.iconXs)
                  .fontColor([COLOR_PRIMARY]);
              }
              .width(HitaDesign.iconMd)
              .height(HitaDesign.iconMd)
              .backgroundColor(COLOR_CARD)
              .borderRadius(HitaDesign.iconMd / 2)
              .alignContent(Alignment.Center);
            }
            .accessibilityGroup(true)
            .accessibilityText('更换教务头像')
            .onClick(() => { void this.changeAvatar(); });
            Column() {
              Text(EasNicknameStore.displayOverride(this.nicknameProfiles, this.sessionSheetInfo) ||
                (this.sessionSheetInfo.demoMode ? '本地账号' : Home.accountTitle(this.sessionSheetInfo)))
                .fontSize(HitaDesign.body)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_TEXT_PRIMARY)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis });
              Text(this.sessionSheetInfo.demoMode ? '本地数据' :
                Home.campusName(this.sessionSheetInfo.campus))
                .fontSize(HitaDesign.caption)
                .fontColor(COLOR_TEXT_SECONDARY)
                .margin({ top: HitaDesign.space2xs });
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            .margin({ left: HitaDesign.spaceSm });

            HitaTag({ text: this.sessionSheetStatus,
              tone: this.sessionSheetStatus === EasSessionStatus.SAVED ?
              HitaTagTone.SUCCESS : this.sessionSheetStatus === EasSessionStatus.EXPIRED ? HitaTagTone.DANGER :
                HitaTagTone.NEUTRAL });
          }
          .width('100%')
          .padding(HitaDesign.inset)
          .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface_soft_f8fafd')))
          .border({ width: 1, color: $r('app.color.hita_divider_e3eaf2') })
          .borderRadius(HitaDesign.cardRadius)
          .margin({ top: HitaDesign.spaceMd });

          if (this.sessionSheetStatus === EasSessionStatus.EXPIRED && this.sessionSheetInfo.expiredReason.length > 0) {
            Text('失效原因：' + this.sessionSheetInfo.expiredReason)
              .fontSize(HitaDesign.caption)
              .fontColor(COLOR_TEXT_HINT)
              .width('100%')
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: HitaDesign.spaceXs });
          }

          Row({ space: HitaDesign.gap }) {
            HitaButton({ label: '重新登录', variant: HitaButtonVariant.SECONDARY, onTap: () => {
              this.beginSessionLogin();
            } })
              .layoutWeight(1);
            HitaButton({ label: '退出登录', variant: HitaButtonVariant.DANGER, onTap: () => {
              this.logoutSession();
            } })
              .layoutWeight(1);
          }
          .width('100%')
          .margin({ top: HitaDesign.gap });
          if (this.sessionSheetInfo.campus === EasCampus.SHENZHEN && !this.sessionSheetInfo.demoMode &&
            this.sessionSheetInfo.stuId.trim().length > 0) {
            this.credentialSettings();
          }
        } else {
          Column() {
            Row() {
              Stack() {
                SymbolGlyph($r('sys.symbol.lock_shield'))
                  .fontSize(HitaDesign.iconMd)
                  .fontColor([COLOR_PRIMARY]);
              }
              .width(HitaDesign.listIconSize)
              .height(HitaDesign.listIconSize)
              .borderRadius(HitaDesign.listIconSize / 2)
              .backgroundColor(COLOR_NAV_ACTIVE)
              .alignContent(Alignment.Center)
              .onClick(() => this.onLocalDataLoginIconTap());
              Column() {
                Text('登录教务系统')
                  .fontSize(HitaDesign.body)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(COLOR_TEXT_PRIMARY);
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              .margin({ left: HitaDesign.spaceSm });
            }
            .width('100%');

            HitaButton({ label: '网页登录', variant: HitaButtonVariant.PRIMARY, onTap: () => {
              this.beginSessionLogin();
            } })
              .width('100%')
              .margin({ top: HitaDesign.spaceMd });

            Row() {
              SymbolGlyph($r('sys.symbol.lock_shield'))
                .fontSize(HitaDesign.iconSm)
                .fontColor([COLOR_TEXT_HINT]);
              Text(this.sessionSheetCampus === 'SHENZHEN' ?
                '网页登录不保存密码，登录后可自选本机自动重登录' : 'HITA 不保存您的教务密码')
                .fontSize(HitaDesign.caption)
                .fontColor(COLOR_TEXT_HINT)
                .margin({ left: HitaDesign.spaceXs });
            }
            .margin({ top: HitaDesign.gap });
          }
          .width('100%')
          .padding(HitaDesign.inset)
          .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface_soft_f8fafd')))
          .border({ width: 1, color: $r('app.color.hita_divider_e3eaf2') })
          .borderRadius(HitaDesign.cardRadius)
          .margin({ top: HitaDesign.spaceMd });
        }
      }
    }
    .width('100%')
    .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: 0, bottom: HitaDesign.spaceLg })
    .attributeModifier(new CompatibleLightModifier(HitaDesign.heroRadius, CompatibleSheetMaterial.isEnabled(), true));
  }

  @Builder
  sessionCampusSelector() {
    Column() {
      CourseModeSegment({
        labels: ['深圳', '本部', '威海'],
        selectedIndex: SESSION_CAMPUS_CHOICES.indexOf(Home.campusFromCode(this.sessionSheetCampus)),
        onSelect: (index: number) => {
          const campus: EasCampus | undefined = SESSION_CAMPUS_CHOICES[index];
          if (campus !== undefined) void this.selectSessionCampus(campus.toString());
        }
      });
    }
    .width('100%')
    .margin({ top: HitaDesign.spaceXs });
  }

  @Builder
  moreShortcut(options: MoreShortcutOptions) {
    Row() {
      Stack() {
        SymbolGlyph(options.symbol)
          .fontSize(HitaDesign.iconMd)
          .fontColor([COLOR_PRIMARY]);
      }
      .width(HitaDesign.listIconSize)
      .height(HitaDesign.listIconSize)
      .borderRadius(HitaDesign.listIconSize / 2)
      .alignContent(Alignment.Center)
      .backgroundColor(COLOR_NAV_ACTIVE);
      Column() {
        Text(options.title)
          .fontSize(HitaDesign.body)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
        Text(options.subtitle)
          .fontSize(HitaDesign.caption)
          .fontColor(COLOR_TEXT_SECONDARY)
          .margin({ top: HitaDesign.space2xs })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: HitaDesign.spaceSm });
    }
    // Give each shortcut a zero base width so the two weighted cards remain
    // exactly equal on narrow devices.
    .width(0)
    .layoutWeight(1)
    .constraintSize({ minHeight: 88 })
    .padding({ left: HitaDesign.spaceSm, right: HitaDesign.spaceSm })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(COLOR_CARD)
    .borderRadius(HitaDesign.cardRadius)
    .onClick(options.action);
  }

  /** List group heading: quieter than the page title, aligned with the row icons inside the card below. */
  @Builder
  moreSectionTitle(title: string) {
    Text(title)
      .fontSize(HitaDesign.caption)
      .fontWeight(FontWeight.Medium)
      .fontColor(COLOR_TEXT_SECONDARY)
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      .margin({ top: HitaDesign.sectionGap, bottom: HitaDesign.spaceXs })
      .alignSelf(ItemAlign.Start);
  }

  @Builder
  courseLiveSettings() {
    Row({ space: HitaDesign.spaceSm }) {
      Text(CloudLiveReminders.demoAvailable() ? '实况窗调测' : '课程实况窗')
        .fontSize(HitaDesign.body)
        .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_TEXT_PRIMARY) :
          COLOR_TEXT_PRIMARY).layoutWeight(1)
      if (CloudLiveReminders.demoAvailable()) {
        HitaButton({ label: '撤销', fitContent: true, variant: HitaButtonVariant.NEUTRAL,
          buttonHeight: UPDATE_CHECK_HEIGHT, disabled: this.reminderBusy,
          onTap: () => { void this.changeCourseLive(false); } })
      }
      HitaButton({ label: CloudLiveReminders.demoAvailable() ? '测试' : (this.courseLiveEnabled ? '关闭' : '开启'),
        fitContent: true, variant: HitaButtonVariant.SECONDARY, buttonHeight: UPDATE_CHECK_HEIGHT,
        disabled: this.reminderBusy || (!CloudLiveReminders.demoAvailable() && !this.courseLiveEnabled && !this.classReminderEnabled),
        onTap: () => { void this.changeCourseLive(!this.courseLiveEnabled || CloudLiveReminders.demoAvailable()); } })
    }.width('100%').constraintSize({ minHeight: 48 }).alignItems(VerticalAlign.Center)
    if (this.courseLiveStatus) {
      Text(this.courseLiveStatus).fontSize(HitaDesign.caption).fontColor(COLOR_TEXT_SECONDARY)
        .width('100%').margin({ bottom: HitaDesign.spaceSm })
    }
  }

  @Builder
  classReminderSettings() {
    Column() {
      HitaListRow({ symbol: $r('sys.symbol.bell'), title: '课程与考试提醒',
        subtitle: this.classReminderSubtitle().length === 0 ? '' : (this.examReminderEnabled ?
          this.classReminderSubtitle() + ' · 考试前 ' + this.examReminderLeadMinutes.toString() + ' 分钟' :
          this.classReminderSubtitle()),
        accessory: HitaRowAccessory.DISCLOSURE, expanded: this.reminderExpanded, onTap: () => {
          this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseInOut }, () => {
            this.reminderExpanded = !this.reminderExpanded;
          });
        } });
      if (this.reminderExpanded) {
        Column() {
        ImmersiveHeader({ barHeight: Math.max(this.reminderMaterialHeight, 231 +
          (CloudLiveReminders.demoAvailable() || (CloudLiveReminders.productionAvailable() &&
            (this.classReminderEnabled || this.courseLiveEnabled || this.courseLiveStatus.length > 0)) ? 48 : 0) +
          (this.courseLiveStatus.length > 0 ? 48 : 0)), materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Column() {
          Column() {
            Row() {
              Text('开启课程提醒')
                .fontSize(HitaDesign.body)
                .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_TEXT_PRIMARY) :
                  COLOR_TEXT_PRIMARY)
                .layoutWeight(1);
              Toggle({ type: ToggleType.Switch, isOn: this.classReminderEnabled })
                .selectedColor(COLOR_PRIMARY)
                .margin(0)
                .enabled(!this.reminderBusy)
                .accessibilityText('开启课程提醒')
                .onChange((isOn: boolean) => {
                  void this.setClassReminderEnabled(isOn);
                });
            }
            .width('100%')
            .constraintSize({ minHeight: 48 })
            .alignItems(VerticalAlign.Center);
            Row({ space: 8 }) {
              Text('提醒时间')
                .fontSize(HitaDesign.body)
                .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_TEXT_PRIMARY) :
                  COLOR_TEXT_PRIMARY)
                .layoutWeight(1);
              Text('上课前 ' + this.reminderLeadMinutes.toString() + ' 分钟')
                .fontSize(HitaDesign.caption)
                .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_PRIMARY) :
                  COLOR_PRIMARY)
                .maxLines(1);
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(HitaDesign.iconXs)
                .fontColor([COLOR_TEXT_SECONDARY])
                .width(HitaDesign.iconSm)
                .height(HitaDesign.iconMd);
            }
            .width('100%')
            .constraintSize({ minHeight: 48 })
            .alignItems(VerticalAlign.Center)
            .enabled(!this.reminderBusy)
            .accessibilityText('提醒时间，上课前 ' + this.reminderLeadMinutes.toString() + ' 分钟，点击修改')
            .onClick(() => { this.showReminderTimePicker(); });
            if (CloudLiveReminders.demoAvailable() ||
              (CloudLiveReminders.productionAvailable() && (this.classReminderEnabled || this.courseLiveEnabled || this.courseLiveStatus.length > 0))) {
              this.courseLiveSettings()
            }
            Divider().color($r('app.color.hita_divider')).margin({ top: HitaDesign.space2xs, bottom: HitaDesign.space2xs });
            Row() {
              Text('开启考试提醒')
                .fontSize(HitaDesign.body)
                .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_TEXT_PRIMARY) :
                  COLOR_TEXT_PRIMARY)
                .layoutWeight(1);
              Toggle({ type: ToggleType.Switch, isOn: this.examReminderEnabled })
                .selectedColor(COLOR_PRIMARY).margin(0).enabled(!this.reminderBusy)
                .onChange((enabled: boolean) => { void this.setExamReminderEnabled(enabled); });
            }.width('100%').constraintSize({ minHeight: 48 }).alignItems(VerticalAlign.Center);
            Row({ space: 8 }) {
              Text('考试提醒时间')
                .fontSize(HitaDesign.body)
                .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_TEXT_PRIMARY) :
                  COLOR_TEXT_PRIMARY)
                .layoutWeight(1);
              Text('考试前 ' + this.examReminderLeadMinutes.toString() + ' 分钟')
                .fontSize(HitaDesign.caption)
                .fontColor(CompatibleSheetMaterial.isEnabled() ? CompatibleMaterialModifier.foreground(COLOR_PRIMARY) :
                  COLOR_PRIMARY)
                .maxLines(1);
              SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(HitaDesign.iconXs).fontColor([COLOR_TEXT_SECONDARY]).width(HitaDesign.iconSm).height(HitaDesign.iconMd);
            }.width('100%').constraintSize({ minHeight: 48 }).alignItems(VerticalAlign.Center).enabled(!this.reminderBusy)
            .onClick(() => { this.showExamReminderTimePicker(); });
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 4 })
          .backgroundColor($r('app.color.hita_control'))
          .borderRadius(HitaDesign.radiusMd)
          .attributeModifier(new CompatibleMaterialModifier($r('app.color.hita_control'), false,
            CompatibleSheetMaterial.isEnabled()))
          .alignItems(HorizontalAlign.Start);
        }
        .width('100%')
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.space2xs, bottom: HitaDesign.spaceSm })
        .onAreaChange((_old: Area, area: Area) => {
          const height: number = Number(area.height);
          if (height > 0 && Math.abs(height - this.reminderMaterialHeight) > 1) {
            this.reminderMaterialHeight = height;
          }
        })
        }
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY);
    }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start);
  }
}
