import { Want } from '@kit.AbilityKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { TaskPhotoReader } from './TaskPhotoReader';

const TEXT_LIMIT: number = 8000;

/** 只读取系统分享记录。Want 的其他参数、标题、缩略图和链接都不作为通知正文。 */
export class StudyShareReader {
  static accepts(want: Want): boolean {
    return want.action === 'ohos.want.action.sendData';
  }

  private static imageType(utd: string): boolean {
    if (utd === uniformTypeDescriptor.UniformDataType.IMAGE) return true;
    try {
      return uniformTypeDescriptor.getTypeDescriptor(utd).belongsTo(uniformTypeDescriptor.UniformDataType.IMAGE);
    } catch (_) { return false; }
  }

  static async read(want: Want): Promise<string> {
    if (!StudyShareReader.accepts(want)) throw new Error('请选择系统分享中的 HITA NEXT');
    if (!canIUse('SystemCapability.Collaboration.SystemShare')) throw new Error('当前设备不支持系统分享');
    let records: systemShare.SharedRecord[];
    try {
      records = (await systemShare.getSharedData(want)).getRecords();
    } catch (_) {
      throw new Error('无法读取分享内容，请重新分享');
    }
    if (!Array.isArray(records) || !records.length) throw new Error('未收到分享内容，请重新分享');
    if (records.length !== 1) throw new Error('请一次分享一段文字或一张图片');
    const record = records[0];
    if (!record || typeof record.utd !== 'string') throw new Error('无法识别分享类型');
    let text: string;
    if (record.utd === uniformTypeDescriptor.UniformDataType.TEXT ||
      record.utd === uniformTypeDescriptor.UniformDataType.PLAIN_TEXT) {
      if (typeof record.content !== 'string' || !record.content.trim()) throw new Error('未收到文字，请选中正文后分享');
      text = record.content.trim();
    } else if (StudyShareReader.imageType(record.utd)) {
      if (typeof record.uri !== 'string' || !record.uri) throw new Error('未收到图片，请从相册重新分享');
      text = await TaskPhotoReader.readShared(record.uri);
    } else {
      throw new Error('暂不支持此类型，请分享纯文字或图片');
    }
    if (text.length > TEXT_LIMIT) throw new Error('识别内容超过 8000 字，请分段分享或裁切图片');
    return text;
  }
}
