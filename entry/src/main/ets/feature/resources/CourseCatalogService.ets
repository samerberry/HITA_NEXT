import { taskpool } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { fileIo } from '@kit.CoreFileKit';
import { CourseCatalog, CourseResource } from './CourseCatalog';

export interface PublicCourseIndex {
  source: string;
  savedAt: number;
  items: CourseResource[];
}

interface CatalogFetch {
  index: PublicCourseIndex;
  cacheHit: boolean;
}

/** 大目录在工作线程读取、筛选和压缩。网络请求只用固定公开地址，不接收搜索词或教务会话。 */
@Concurrent
async function downloadCatalog(source: string, directory: string, refresh: boolean): Promise<CatalogFetch> {
  const url = CourseCatalog.url(source);
  if (!url) throw new Error('未知资料来源');
  const path = directory + '/course-index-v2-' + source + '.json';
  const cacheLimit = 4 * 1024 * 1024;
  let cache: PublicCourseIndex | undefined = undefined;
  try {
    if (fileIo.statSync(path).size <= cacheLimit) {
      const saved = JSON.parse(fileIo.readTextSync(path)) as PublicCourseIndex;
      if (saved.source === source && Number.isSafeInteger(saved.savedAt) && saved.savedAt > 0 && saved.savedAt <= Date.now() &&
        Array.isArray(saved.items) && saved.items.length > 0 &&
        saved.items.every((item: CourseResource) => CourseCatalog.valid(item) && item.source === source)) {
        if (!refresh && Date.now() - saved.savedAt < 86400000) return { index: saved, cacheHit: true };
        cache = saved;
      }
    }
  } catch (_) {
    // 首次使用或系统已清理缓存。
  }
  let request: http.HttpRequest | undefined = undefined;
  try {
    request = http.createHttp();
    const response = await request.request(url, {
      method: http.RequestMethod.GET, header: { 'User-Agent': 'HITA-NEXT CourseCatalog' },
      connectTimeout: 8000, readTimeout: 18000, usingCache: false,
      maxLimit: 18 * 1024 * 1024, expectDataType: http.HttpDataType.STRING
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') throw new Error('资料目录暂不可用');
    const index: PublicCourseIndex = {
      source: source, savedAt: Date.now(), items: CourseCatalog.parse(source, response.result)
    };
    if (!index.items.length) throw new Error('未读到课程目录');
    const temp = path + '.tmp';
    try {
      const text = JSON.stringify(index);
      const file = fileIo.openSync(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, text);
      } finally {
        fileIo.closeSync(file);
      }
      if (fileIo.statSync(temp).size > cacheLimit || fileIo.readTextSync(temp) !== text) {
        throw new Error('资料目录缓存写入不完整');
      }
      fileIo.renameSync(temp, path);
    } catch (_) {
      try { fileIo.unlinkSync(temp); } catch (_) {}
    }
    return { index: index, cacheHit: false };
  } catch (_) {
    if (cache) {
      cache.savedAt = 0;
      return { index: cache, cacheHit: false };
    }
    throw new Error('资料目录暂不可用');
  } finally {
    try { request?.destroy(); } catch (_) {}
  }
}

export class CourseCatalogService {
  private static pending: Map<string, Promise<CatalogFetch>> = new Map<string, Promise<CatalogFetch>>();

  static async load(source: string, directory: string, refresh: boolean): Promise<PublicCourseIndex> {
    const key = JSON.stringify([directory, source]);
    const active = CourseCatalogService.pending.get(key);
    try {
      if (active) {
        const current = await active;
        // 并发刷新可共用已发起的请求。若前一个任务只读了缓存，则仍需实际联网刷新。
        if (refresh && current.cacheHit) return CourseCatalogService.load(source, directory, true);
        return current.index;
      }
      const job = taskpool.execute(downloadCatalog, source, directory, refresh) as Promise<CatalogFetch>;
      CourseCatalogService.pending.set(key, job);
      return (await job).index;
    } catch (_) {
      throw new Error('资料目录暂不可用');
    } finally {
      if (!active) CourseCatalogService.pending.delete(key);
    }
  }
}
