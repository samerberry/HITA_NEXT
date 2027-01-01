import { EasTermItem } from '../model/EasModels';

/** 学期列表常把当前学期置顶，剩余项倒序。只从教务公布的学期中选取紧随当前学期的一项。 */
export function nextSelectionTerm(terms: EasTermItem[], now: number = Date.now()): number {
  const date = new Date(now);
  const month = date.getMonth() + 1;
  const year = date.getFullYear() - (month < 8 ? 1 : 0);
  const season = month === 1 || month >= 8 ? 1 : month <= 5 ? 2 : 3;
  const local = year * 10 + season;
  const order = (term: EasTermItem): number => {
    const start = Number(term.yearCode.substring(0, 4));
    const code = Number(term.termCode);
    if (!start || ![1, 2, 3, 4].includes(code)) return 0;
    return start * 10 + (code === 4 ? 1.5 : code);
  };
  const current = terms.find(term => term.isCurrent);
  const actual = current ? order(current) : 0;
  // 选课系统可能已经切到下一学期，避免再多跳一个学期。
  const base = actual && actual <= local ? actual : local;
  let index = -1;
  let best = Number.MAX_VALUE;
  for (let i = 0; i < terms.length; i++) {
    const key = order(terms[i]);
    if (key > base && key < best && key <= Math.floor(base / 10) * 10 + 11) {
      best = key;
      index = i;
    }
  }
  return index;
}
