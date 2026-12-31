import { EasCourseScoreItem } from '../eas/model/EasModels';
import { localScoreStatistics } from '../eas/data/ScoreData';

/** 多条成绩按证据强度合并。重修通过优先，未出分不能算已获学分。 */
export enum CreditStatus {
  UNKNOWN,
  OPEN,
  FAILED,
  PENDING,
  STUDYING,
  PASSED
}

export function creditStatus(text: string): CreditStatus {
  const value = text.trim();
  if (!value) return CreditStatus.UNKNOWN;
  if (/^(在修|在读|正在修读|修读中|在修中|学习中)$/.test(value)) return CreditStatus.STUDYING;
  if (/^(未修|未选|未修读)$/.test(value)) return CreditStatus.OPEN;
  const row = new EasCourseScoreItem();
  row.finalScoresText = value;
  const stats = localScoreStatistics([row]);
  if (stats.passed) return CreditStatus.PASSED;
  return stats.failed ? CreditStatus.FAILED : CreditStatus.PENDING;
}

export function creditStatusText(status: CreditStatus): string {
  switch (status) {
    case CreditStatus.PASSED: return '已修';
    case CreditStatus.FAILED: return '未通过';
    case CreditStatus.OPEN: return '未修';
    case CreditStatus.STUDYING: return '在修';
    case CreditStatus.PENDING: return '待核对成绩';
    default: return '状态未知';
  }
}
