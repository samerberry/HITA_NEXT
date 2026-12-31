import { HitaDesign } from '../../../common/theme/HitaDesign';

/** Only measured when a tablet week is laid out, never on a marquee frame. */
export class TabletCardText {
  titleLines: string[] = [];
  titleFont: string = '';
  titleY: number = 0;
  lineHeight: number = 0;
  teacher: string = '';
  teacherY: number = 0;
  secondaryFont: string;
  place: string = '';
  placeTop: number = 0;
  placeHeight: number = 0;
  inset: number;

  constructor(ctx: CanvasRenderingContext2D, width: number, height: number, name: string, place: string, teacher: string) {
    this.inset = width >= 112 ? 8 : width >= 56 ? 4 : 2;
    const available = width - this.inset * 2;
    const padding = height >= 48 ? 4 : height >= 32 ? 2 : 1;
    const secondary = height < 30 ? 9 : height < 40 || width < 56 ? 10 :
      width >= 96 ? HitaDesign.label : HitaDesign.widgetLabel;
    const row = secondary + (height >= 40 ? 4 : 2);
    this.secondaryFont = secondary.toString() + 'vp sans-serif';
    if (height >= 24 && place) {
      this.place = place;
      this.placeHeight = row;
    }
    const budget = height - padding * 2 - this.placeHeight;
    const preferred = width >= 112 ? HitaDesign.body : width >= 72 ? HitaDesign.caption :
      width >= 44 ? HitaDesign.label : 10;
    const largest = Math.min(preferred, Math.floor(budget / 1.1));
    const smallest = Math.min(largest, width >= 72 ? HitaDesign.label : 9);
    const title = name === 'NULL' ? '' : name.trim().replace(/\s+/g, ' ');
    for (let size = largest; size >= smallest && size >= 8 && title.length > 0; size--) {
      this.lineHeight = Math.ceil(size * 1.1);
      this.titleFont = 'bold ' + size.toString() + 'vp sans-serif';
      ctx.font = this.titleFont;
      const rows = Math.min(4, Math.floor(budget / this.lineHeight));
      this.titleLines = TabletCardText.wrap(ctx, title, available, rows);
      if (this.titleLines.join('') === title) {
        TabletCardText.balance(ctx, this.titleLines, available);
        break;
      }
    }

    // Keep the course and room first. A teacher gets a separate line when possible,
    // or shares a short room line only when both fit without starting a marquee.
    const titleHeight = this.titleLines.length * this.lineHeight;
    ctx.font = this.secondaryFont;
    if (teacher && width >= 64 && height >= 36 && ctx.measureText(teacher).width <= available) {
      if (budget - titleHeight >= row) this.teacher = teacher;
      else if (this.place && ctx.measureText(this.place + ' · ' + teacher).width <= available) {
        this.place += ' · ' + teacher;
      }
    }
    const teacherHeight = this.teacher ? row : 0;
    const top = (height - titleHeight - teacherHeight - this.placeHeight) / 2;
    this.titleY = top + this.lineHeight / 2;
    this.teacherY = top + titleHeight + teacherHeight / 2;
    this.placeTop = top + titleHeight + teacherHeight;
  }

  /** Balance centred lines without leaving a lone character or a closing mark on the next line. */
  private static balance(ctx: CanvasRenderingContext2D, lines: string[], width: number): void {
    for (let i = lines.length - 1; i > 0; i--) {
      const chars = Array.from(lines[i - 1]);
      while (chars.length > 1) {
        const last = chars[chars.length - 1];
        const next = last + lines[i];
        const right = ctx.measureText(next).width;
        if (right > width) break;
        const left = ctx.measureText(chars.slice(0, -1).join('')).width;
        if (!/^[：:）)、，。]/.test(lines[i]) && !/[（(]/.test(last) &&
          (left < right || /[：:）)、，。]/.test(last))) break;
        chars.pop();
        lines[i - 1] = chars.join('');
        lines[i] = next;
      }
    }
  }

  /** Measure whole runs so narrow Latin letters and wide Chinese glyphs share a line correctly. */
  private static wrap(ctx: CanvasRenderingContext2D, text: string, width: number, rows: number): string[] {
    const lines: string[] = [];
    while (text.length > 0 && lines.length < rows) {
      if (ctx.measureText(text).width <= width) {
        lines.push(text);
        break;
      }
      const suffix = lines.length === rows - 1 ? '…' : '';
      const chars: string[] = Array.from(text);
      let low = 0;
      let high = chars.length - 1;
      while (low < high) {
        const mid = Math.ceil((low + high) / 2);
        if (ctx.measureText(chars.slice(0, mid).join('') + suffix).width <= width) low = mid;
        else high = mid - 1;
      }
      if (!low && !suffix) break;
      if (low || ctx.measureText(suffix).width <= width) lines.push(chars.slice(0, low).join('') + suffix);
      text = chars.slice(low).join('');
    }
    return lines;
  }
}
