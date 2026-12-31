import { display as screenDisplay } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { HitaDesign } from '../../../common/theme/HitaDesign';

const MIN_WEEK_WIDTH: number = 360;
const MIN_PANE_HEIGHT: number = 360;
const INNER_PANE_MIN: number = 248;
const TABLET_PANE_MIN: number = 320;
const MAX_PANE_WIDTH: number = 400;

function innerPanel(triple: boolean): screenDisplay.Display | undefined {
  try {
    if (deviceInfo.deviceType !== 'phone' || !canIUse('SystemCapability.Window.SessionManager')) return undefined;
    const mode = screenDisplay.getFoldDisplayMode();
    // A tri-fold can use its own three-panel display mode.
    if (mode === screenDisplay.FoldDisplayMode.FOLD_DISPLAY_MODE_MAIN ||
      mode === screenDisplay.FoldDisplayMode.FOLD_DISPLAY_MODE_SUB ||
      mode === screenDisplay.FoldDisplayMode.FOLD_DISPLAY_MODE_UNKNOWN ||
      mode === screenDisplay.FoldDisplayMode.FOLD_DISPLAY_MODE_COORDINATION) return undefined;
    if (!triple && mode !== screenDisplay.FoldDisplayMode.FOLD_DISPLAY_MODE_FULL) return undefined;
    const panel = screenDisplay.getDefaultDisplaySync();
    const shortEdge = Math.min(panel.width, panel.height);
    const longEdge = Math.max(panel.width, panel.height);
    // Exclude phone-shaped vertical flips even if reported as FULL. Use the panel, not a split window.
    if (shortEdge > 0 && Number.isFinite(longEdge) && longEdge <= shortEdge * 1.8) return panel;
  } catch (_) {
    return undefined;
  }
  return undefined;
}

/** Read on every posture/layout change. A book fold has an inner screen even without a navigation rail. */
export function timetableInnerScreen(): boolean {
  try {
    if (deviceInfo.deviceType !== 'phone' || !screenDisplay.isFoldable()) return false;
    const posture = screenDisplay.getFoldStatus();
    const triple = posture === screenDisplay.FoldStatus.FOLD_STATUS_EXPANDED_WITH_SECOND_EXPANDED;
    return (triple || posture === screenDisplay.FoldStatus.FOLD_STATUS_EXPANDED) && innerPanel(triple) !== undefined;
  } catch (_) {
    return false;
  }
}

/** Bounds are in full-window vp, including space for fingers on both sides of the crease. */
export class TimetableHinge {
  horizontal: boolean;
  start: number;
  end: number;

  constructor(horizontal: boolean, start: number, end: number) {
    this.horizontal = horizontal;
    const clearance = horizontal ? Math.max(HitaDesign.spaceXs, HitaDesign.spaceXl - (end - start) / 2) :
      HitaDesign.spaceXs;
    this.start = Math.floor(start - clearance);
    this.end = Math.ceil(end + clearance);
  }
}

function readCreases(panel: screenDisplay.Display): screenDisplay.Rect[] {
  if (deviceInfo.deviceType === 'phone') {
    try {
      const live = panel.getLiveCreaseRegion();
      if (live.displayId === panel.id && live.creaseRects.length) return live.creaseRects;
    } catch (_) {
      // Some devices only expose the crease in the panel's original orientation.
    }
    try {
      const region = screenDisplay.getCurrentFoldCreaseRegion();
      if (region.displayId === panel.id) return region.creaseRects;
    } catch (_) {
      // The posture is still available when the emulator omits physical crease geometry.
    }
  }
  return [];
}

function creaseBounds(panel: screenDisplay.Display, rect: screenDisplay.Rect): TimetableHinge | undefined {
  let horizontal = rect.width > rect.height;
  const span = Math.max(rect.width, rect.height);
  const thickness = Math.min(rect.width, rect.height);
  let start = horizontal ? rect.top : rect.left;
  const along = horizontal ? panel.width : panel.height;
  const across = horizontal ? panel.height : panel.width;
  if (!Number.isFinite(start) || !Number.isFinite(span) || thickness < 0 || start <= 0 ||
    thickness > Math.min(along, across) / 5) return undefined;
  // Live rectangles already follow rotation. Recognise unrotated ones by the edge they span.
  const swapped = panel.rotation % 2 === 1 && Math.abs(span - across) < Math.abs(span - along);
  if (Math.abs(span - (swapped ? across : along)) > span * 0.1) return undefined;
  if (swapped) {
    if ((panel.rotation === 1 && horizontal) || (panel.rotation === 3 && !horizontal)) {
      start = along - start - thickness;
    }
    horizontal = !horizontal;
  }
  if (start <= 0 || start + thickness >= (horizontal ? panel.height : panel.width)) return undefined;
  return new TimetableHinge(horizontal, start / panel.densityPixels, (start + thickness) / panel.densityPixels);
}

/** Only a full inner-screen window can use display coordinates directly as layout coordinates. */
export function timetableHinge(width: number, height: number): TimetableHinge | undefined {
  try {
    if (deviceInfo.deviceType !== 'phone' || !screenDisplay.isFoldable() ||
      !Number.isFinite(width) || !Number.isFinite(height)) return undefined;
    const status = screenDisplay.getFoldStatus();
    const first = status === screenDisplay.FoldStatus.FOLD_STATUS_HALF_FOLDED_WITH_SECOND_EXPANDED;
    const second = status === screenDisplay.FoldStatus.FOLD_STATUS_EXPANDED_WITH_SECOND_HALF_FOLDED;
    // Two simultaneously bent axes cannot be avoided with just one split.
    if (!first && !second && status !== screenDisplay.FoldStatus.FOLD_STATUS_HALF_FOLDED &&
      status !== screenDisplay.FoldStatus.FOLD_STATUS_FOLDED_WITH_SECOND_HALF_FOLDED) return undefined;
    const panel = innerPanel(first || second);
    if (!panel || !Number.isFinite(panel.densityPixels) || panel.densityPixels <= 0) return undefined;
    const screenWidth = panel.width / panel.densityPixels;
    const screenHeight = panel.height / panel.densityPixels;
    // Some roots exclude the status/navigation bars from measurement even with expandSafeArea.
    if (Math.abs(width - screenWidth) > 3 || height > screenHeight + 3 || height < screenHeight - 80) return undefined;

    // Viewed with the charging port down, the first hinge is on the right and the second on the left.
    const reversed = panel.rotation === 2 || panel.rotation === 3;
    const fraction = first || second ? (first !== reversed ? 2 / 3 : 1 / 3) : 0.5;
    let hinge: TimetableHinge | undefined = undefined;
    let distance = Number.POSITIVE_INFINITY;
    for (const rect of readCreases(panel)) {
      const bounds = creaseBounds(panel, rect);
      if (!bounds) continue;
      const delta = Math.abs((bounds.start + bounds.end) / 2 - (bounds.horizontal ? screenHeight : screenWidth) * fraction);
      if (delta < distance) {
        hinge = bounds;
        distance = delta;
      }
    }
    if (!hinge) {
      if (Math.min(screenWidth, screenHeight) < 600 || !Number.isInteger(panel.rotation)) return undefined;
      const horizontal = panel.rotation % 2 === 1;
      const center = (horizontal ? screenHeight : screenWidth) * fraction;
      hinge = new TimetableHinge(horizontal, center, center);
    }
    const remaining = (hinge.horizontal ? height : width) - hinge.end;
    if (hinge.start < (hinge.horizontal ? 240 : 320) || remaining < INNER_PANE_MIN) return undefined;
    return hinge;
  } catch (_) {
    return undefined;
  }
}

/** Inputs exclude rail and system insets. The returned width includes pane padding but excludes Home's gap. */
export function timetablePaneWidth(tablet: boolean, inner: boolean, contentWidth: number, height: number,
  landscape: boolean = contentWidth > height): number {
  if ((tablet ? !landscape : !inner) || !Number.isFinite(contentWidth) || !Number.isFinite(height) ||
    height < MIN_PANE_HEIGHT) return 0;
  const minimum = tablet ? TABLET_PANE_MIN : INNER_PANE_MIN;
  if (contentWidth < MIN_WEEK_WIDTH + HitaDesign.gap + minimum) return 0;
  const unit = HitaDesign.space2xs;
  const target = Math.round(contentWidth * 0.3 / unit) * unit;
  return Math.max(minimum, Math.min(MAX_PANE_WIDTH, target));
}
