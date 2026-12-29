// 作业往往是一段通知共用一个截止时间。截图里的物理换行不代表任务边界。
const WORK = /作业|课后(?:练习|习题|题)|(?:完成|提交|上交|交)[^。!;\n]{0,18}(?:习题|实验报告|课程报告|读书报告|练习题)/;
const DEADLINE = /(?:截止(?:时间|日期)?|截至|提交(?:时间|期限)|上交时间)\s*[:为到至]?\s*/;

function reflow(text: string): string {
  const lines: string[] = [];
  for (const raw of text.split('\n')) {
    const line = raw.trim();
    if (!line) continue;
    const last = lines.length - 1;
    if (last < 0 || /[。!;】]$/.test(lines[last]) ||
      /^(?:截止|截至|提交(?:时间|方式|要求)|上交时间|请大家|注意事项|备注|要求|温馨提示)/.test(line) ||
      /^(?:\d+[.)、]|[-•])\s*[^\d\s]/.test(line) || (/\d{1,2}:\d{2}$/.test(lines[last]) && !/^[前之]/.test(line))) {
      lines.push(line);
    } else {
      const gap = /[a-z0-9]$/i.test(lines[last]) && /^[a-z0-9]/i.test(line);
      lines[last] += (gap ? ' ' : '') + line;
    }
  }
  return lines.join('\n').replace(/(\d)\s*(年|月|点|:)\s*(?=\d)/g, '$1$2')
    .replace(/(\d)\s+(日|号)/g, '$1$2')
    .replace(/([日号])(?=\d{1,2}:\d{2})/g, '$1 ')
    .replace(/([\u4e00-\u9fff]),/g, '$1，').replace(/([\u4e00-\u9fff]):/g, '$1：');
}

function courseName(source: string): string {
  const heading = /^(?:【([^】]{1,45})】|《([^》]{1,45})》|([^,。:!\n]{1,30})作业(?:通知|要求|安排|布置)?(?:$|[:\n]))/.exec(source);
  const label = /(?:课程名称|课程|科目)\s*:\s*([^,。:;\n]{1,30})/.exec(source);
  if (label) return label[1].trim();
  if (!heading) return '';
  const name = (heading[1] || heading[2] || heading[3]).replace(/^关于/, '')
    .replace(/(?:第[一二三四五六七八九十百\d]+[次周章])?(?:课后|本周|本次|课程|课堂)?作业.*$/, '')
    .replace(/^(?:通知|群公告|温馨提示|本周|本次)$/, '').replace(/[《》]/g, '').trim();
  if (/^(?:请|完成|提交|上交|交|本次|本周|第|明天|今天|下周|周[一二三四五六日天]|\d+[月年/.-])/.test(name) ||
    /(?:提交|上交|交|完成|截止|布置|下发)$/.test(name)) return '';
  return name;
}

function assignmentDetails(text: string): string {
  const parts: string[] = [];
  const questions = /第?(\d{1,4}(?:[、,和及至~-]\d{1,4}){0,24})题/.exec(text);
  if (questions) parts.push('第 ' + questions[1].replace(/[,和及]/g, '、') + ' 题');
  const format = /\b(?:PDF|Word|DOCX?|PPTX?|ZIP)\b/i.exec(text);
  const method = [/手写/.test(text) ? '手写' : '', format ? format[0].toUpperCase() : ''].filter(part => !!part);
  if (method.length) parts.push(method.join(' '));
  const platform = /雨课堂|学习通|智慧树|课堂派|学堂在线|GeniusTA|Grader|QQ群作业|邮箱/i.exec(text);
  if (platform) parts.push(platform[0]);
  return parts.join(' · ');
}

export class HomeworkNotice {
  source: string = '';
  course: string = '';
  title: string = '';
  details: string = '';
  deadline: string = '';

  static matches(text: string): boolean {
    return WORK.test(text.replace(/\s/g, ''));
  }

  static read(block: string): HomeworkNotice | undefined {
    if (!HomeworkNotice.matches(block)) return undefined;
    const work = new HomeworkNotice();
    work.source = reflow(block);
    const normalized = work.source.normalize('NFKC');
    const compact = normalized.replace(/\s/g, '');
    work.course = courseName(normalized);
    const chapter = /第[一二三四五六七八九十百零〇两\d]{1,6}(?:章|单元|讲|次|周(?=作业))(?:课后习题|课后练习|课后题|练习题|习题|作业|实验报告)?/.exec(compact);
    const topic = chapter ? chapter[0] : '';
    if (topic) {
      work.title = (work.course ? work.course + ' · ' : '') +
        (/(?:章|单元|讲|次|周)$/.test(topic) ? topic + '作业' : topic);
    } else if (work.course) {
      work.title = work.course + '作业';
    }
    work.details = assignmentDetails(compact);
    const deadline = DEADLINE.exec(normalized);
    if (deadline) {
      const lines = normalized.slice(deadline.index + deadline[0].length).split(/[。!;\n]/);
      work.deadline = lines[0];
      // 截止日期、截止时刻可能分别标注在相邻两行。
      if (lines.length > 1 && /^(?:截止|提交|上交)?时间\s*:/.test(lines[1])) {
        work.deadline += '\n' + lines[1];
      }
    }
    return work;
  }
}
