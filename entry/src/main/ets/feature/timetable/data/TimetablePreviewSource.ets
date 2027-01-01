const PREFIX: string = 'LOCAL:SZ-PREVIEW:';

/** 预览与正式课表分开保存。即使连续切换多个预览，提醒仍跟随原先选择的课表。 */
export class TimetablePreviewSource {
  static isPreview(code: string): boolean {
    return !!code && code.startsWith(PREFIX);
  }

  static code(owner: string, studentType: string, year: string, term: string, originalId: string, id: string): string {
    return PREFIX + [owner, studentType, year, term, originalId, id]
      .map((part: string) => encodeURIComponent(part)).join(':');
  }

  static originalId(code: string): string {
    if (!TimetablePreviewSource.isPreview(code)) return '';
    const parts = code.slice(PREFIX.length).split(':');
    if (parts.length !== 6 || !parts[5]) return '';
    try {
      return decodeURIComponent(parts[4]);
    } catch (_) {
      return '';
    }
  }
}
