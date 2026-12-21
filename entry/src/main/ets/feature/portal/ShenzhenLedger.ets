import { BillRow, CardBalance, CampusCardClient, HistoryPage, HISTORY_PAGE_SIZE, ShenzhenBills,
  billDay, shanghaiTime } from './CampusCard';

const DAY = 86400000;
const OFFSET = 28800000;

export interface CardTransaction {
  id: string;
  time: number;
  cents: number;
  merchant: string;
  type: string;
}

export interface LedgerCheckpoint {
  card: CardBalance;
  balanceAt: number;
  updatedAt: number;
  complete: boolean;
  until: number;
  since: number;
  received: number;
  total: number;
  next: number;
}

export enum HistoryRange { MONTH, YEAR, ALL }

export class HistoryView {
  range: HistoryRange = HistoryRange.MONTH;
  year: number = 0;
  month: number = 0;
  years: number[] = [];
  page: number = 1;
  pages: number = 1;
  count: number = 0;
  amount: string = '';
  rows: CardTransaction[] = [];
  progress: string = '';
  updated: string = '';
  complete: boolean = false;
}

function midnight(time: number): number {
  return Math.floor((time + OFFSET) / DAY) * DAY - OFFSET;
}

function occurredAt(value: string | number): number {
  const text = String(value).trim();
  if (/^\d{10}$|^\d{13}$/.test(text)) return Number(text) * (text.length === 10 ? 1000 : 1);
  const date = billDay(value).split('/');
  const match = /^(?:\d{8}|\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?)(?:[ T]?(\d{2}):?(\d{2})(?::?(\d{2}))?)?$/.exec(text);
  if (!match) throw new Error('无法识别交易时间');
  const h = Number(match[1] ?? 0);
  const m = Number(match[2] ?? 0);
  const s = Number(match[3] ?? 0);
  if (h > 23 || m > 59 || s > 59) throw new Error('无法识别交易时间');
  return Date.UTC(Number(date[0]), Number(date[1]) - 1, Number(date[2]), h, m, s) - OFFSET;
}

function transaction(row: BillRow): CardTransaction {
  const amount = String(row?.tranamt ?? '').trim().replace(/^−/, '-');
  if (!/^[+-]?\d{1,10}(?:\.0+)?$/.test(amount)) throw new Error('无法识别交易金额');
  return { id: '', time: occurredAt(row.effectdate ?? ''), cents: Number(amount),
    merchant: String(row.mercname ?? '').trim(), type: String(row.tranname ?? '').trim() };
}

function keyOf(row: CardTransaction): string {
  return JSON.stringify([String(row.time), String(row.cents), row.merchant, row.type]);
}

export class ShenzhenLedger {
  state: LedgerCheckpoint | undefined = undefined;
  private entries: Map<string, CardTransaction> = new Map();
  private counts: Map<string, number> = new Map();
  private ordered: CardTransaction[] = [];

  restore(state: LedgerCheckpoint, entries: CardTransaction[]): void {
    if (!state || !/^-?\d+\.\d{2}$/.test(state.card?.amount ?? '') ||
      typeof state.complete !== 'boolean' || state.next < 1 ||
      ![state.balanceAt, state.updatedAt, state.since, state.until, state.next, state.received, state.total]
        .every((n: number) => Number.isSafeInteger(n) && n >= 0)) throw new Error('账本进度异常');
    const saved = new Map<string, CardTransaction>();
    for (const row of entries) {
      if (!row.id || !Number.isSafeInteger(row.time) || !Number.isSafeInteger(row.cents) ||
        typeof row.type !== 'string' || typeof row.merchant !== 'string') throw new Error('账本数据异常');
      saved.set(row.id, row);
    }
    if (saved.size !== entries.length || (!state.complete && state.received > entries.length)) {
      throw new Error('账本记录不完整');
    }
    this.state = state;
    this.entries = saved;
    this.sortRows();
  }

  private sortRows(): void {
    this.ordered = Array.from(this.entries.values()).sort((a: CardTransaction, b: CardTransaction) =>
      b.time - a.time || a.id.localeCompare(b.id));
  }

  private updateSince(): number {
    const latest = this.ordered[0]?.time ?? 0;
    return latest ? Math.max(0, midnight(latest) - DAY) : 0;
  }

  begin(card: CardBalance, now: number): void {
    const previous = this.state;
    this.counts.clear();
    if (previous && !previous.complete && previous.next > 1 && previous.received === this.ordered.length) {
      // A fixed cutoff keeps page boundaries stable while a first download is resumed.
      for (const row of this.ordered) {
        const key = keyOf(row);
        this.counts.set(key, (this.counts.get(key) ?? 0) + 1);
      }
      previous.card = card;
      previous.balanceAt = now;
      return;
    }
    // A replay interrupted before reaching the saved prefix must start at page one.
    const since = previous?.complete ? previous.since || this.updateSince() : 0;
    this.state = { card: card, balanceAt: now, complete: previous?.complete ?? false,
      updatedAt: previous?.updatedAt ?? 0, next: 1, until: now, since: since, received: 0, total: 0 };
  }

  private mergeBatch(batch: CardTransaction[]): void {
    for (const row of batch) {
      const key = keyOf(row);
      const count = this.counts.get(key) ?? 0;
      this.counts.set(key, count + 1);
      row.id = key + ':' + count;
      this.entries.set(row.id, row);
    }
    this.sortRows();
  }

  accept(page: HistoryPage, now: number, restart: boolean = false): CardTransaction[] {
    const state = this.state;
    if (!state || !state.until) throw new Error('请重新开始同步');
    const next = restart ? 1 : state.next;
    const received = (restart ? 0 : state.received) + page.rows.length;
    if (received > page.total || (next > 1 && state.total !== page.total) ||
      (received < page.total && (page.rows.length !== HISTORY_PAGE_SIZE || next >= 5000))) {
      throw new Error('交易明细不完整，请重试');
    }
    const batch = page.rows.map((row: BillRow) => transaction(row));
    if (restart) this.counts.clear();
    // Count occurrences within one snapshot: two identical payments are distinct,
    // but re-fetching the same day must not count either of them twice.
    this.mergeBatch(batch);
    state.received = received;
    state.total = page.total;
    state.next = next + 1;
    if (received === page.total) {
      // A resumed first download only covers its original cutoff. Catch up before reporting it as current.
      const catchUp = !state.complete && (state.until < state.balanceAt || midnight(state.until) < midnight(now));
      state.updatedAt = state.until;
      state.complete = true;
      state.until = 0;
      state.since = 0;
      if (catchUp) {
        this.counts.clear();
        state.since = this.updateSince();
        state.until = now;
        state.next = 1;
        state.received = 0;
        state.total = 0;
      }
    }
    return batch;
  }

  // The main campus exposes a rolling month. Keep older local history and
  // count repeated identical purchases separately, as for Shenzhen pages.
  mergeMonth(card: CardBalance, rows: BillRow[], now: number): CardTransaction[] {
    const batch = rows.map((row: BillRow) => transaction(row));
    this.counts.clear();
    this.mergeBatch(batch);
    this.state = { card: card, balanceAt: now, updatedAt: now, complete: true, until: 0, since: 0,
      received: this.ordered.length, total: this.ordered.length, next: 1 };
    return batch;
  }

  async sync(client: CampusCardClient, active: () => boolean,
    publish: (state: LedgerCheckpoint, rows: CardTransaction[]) => Promise<void>): Promise<void> {
    const state = this.state;
    if (!state) return;
    let restarted = false;
    await publish(state, []);
    while (active() && state.until) {
      let result = await client.historyPage(state.next, state.since, state.until);
      if (!active()) return;
      // Late postings can move page boundaries even with a fixed cutoff. Rebuild the incomplete prefix once.
      const restart = !restarted && !state.complete && state.next > 1 && state.total !== result.total;
      if (restart) {
        result = await client.historyPage(1, 0, state.until);
        if (!active()) return;
        restarted = true;
      }
      const batch = this.accept(result, Date.now(), restart);
      await publish(state, batch);
    }
  }

  query(selection: HistoryView, now: number): HistoryView {
    const current = new Date(now + OFFSET);
    const view = new HistoryView();
    view.year = selection.year || current.getUTCFullYear();
    view.month = selection.month || current.getUTCMonth() + 1;
    view.range = selection.range;
    const years = new Set<number>();
    years.add(current.getUTCFullYear());
    const month = view.range === HistoryRange.YEAR ? 0 : view.month - 1;
    const start = Date.UTC(view.year, month, 1) - OFFSET;
    const end = Date.UTC(view.year, month + (view.range === HistoryRange.YEAR ? 12 : 1), 1) - OFFSET;
    let debit = 0;
    const selected: CardTransaction[] = [];
    for (const row of this.ordered) {
      years.add(new Date(row.time + OFFSET).getUTCFullYear());
      if (view.range !== HistoryRange.ALL && (row.time < start || row.time >= end)) continue;
      selected.push(row);
      if (row.cents < 0 && row.time <= now) debit -= row.cents;
    }
    view.years = Array.from(years).sort((a: number, b: number) => b - a);
    view.count = selected.length;
    view.pages = Math.max(1, Math.ceil(selected.length / HISTORY_PAGE_SIZE));
    view.page = Math.max(1, Math.min(selection.page, view.pages));
    view.rows = selected.slice((view.page - 1) * HISTORY_PAGE_SIZE, view.page * HISTORY_PAGE_SIZE);
    const state = this.state;
    view.complete = !!state?.complete;
    if (view.complete || view.count) view.amount = (debit / 100).toFixed(2);
    if (state?.updatedAt) view.updated = shanghaiTime(state.updatedAt).slice(0, 16);
    if (state?.until) {
      view.progress = (state.complete ? '增量更新' : '首次同步') +
        (state.total ? '  ' + state.received + ' / ' + state.total + ' 笔' : '');
    }
    return view;
  }

  bills(now: number): ShenzhenBills | undefined {
    if (!this.state?.complete && !this.ordered.length) return undefined;
    const today = midnight(now);
    const local = new Date(now + OFFSET);
    const monday = today - (local.getUTCDay() + 6) % 7 * DAY;
    const month = Date.UTC(local.getUTCFullYear(), local.getUTCMonth(), 1) - OFFSET;
    const daily: number[] = [0, 0, 0, 0, 0, 0, 0];
    let week = 0;
    let monthly = 0;
    let latest = '';
    for (const row of this.ordered) {
      if (row.time > now) continue;
      if (!latest) latest = shanghaiTime(row.time).slice(0, 10);
      if (row.time < Math.min(month, today - 6 * DAY)) break;
      if (row.cents >= 0) continue;
      const index = 6 - (today - midnight(row.time)) / DAY;
      if (index >= 0) daily[index] -= row.cents;
      if (row.time >= monday) week -= row.cents;
      if (row.time >= month) monthly -= row.cents;
    }
    return { daily: daily, latestDay: latest, summary: { yesterday: (daily[5] / 100).toFixed(2),
      week: (week / 100).toFixed(2), month: (monthly / 100).toFixed(2) } };
  }
}
