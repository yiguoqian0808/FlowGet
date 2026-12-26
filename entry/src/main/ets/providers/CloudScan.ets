import { CloudProvider } from './Provider';
import { safeRelativePath, targetKey } from '../core/PathPolicy';

export class ScannedFile {
  fileId: string = '';
  path: string = '';
  size: number = -1;
}

class Folder {
  id: string = '';
  path: string = '';
  depth: number = 0;
}

export async function scanCloud(
  provider: CloudProvider,
  session: string,
  rootId: string,
  rootPath: string,
  canceled: () => boolean
): Promise<ScannedFile[]> {
  const root = new Folder();
  root.id = rootId;
  root.path = rootPath.trim() ? safeRelativePath(rootPath) : '';
  const queue: Folder[] = [root];
  const visited = new Map<string, string>();
  visited.set(rootId, root.path);
  const files = new Map<string, ScannedFile>();

  for (let i = 0; i < queue.length; i++) {
    const folder = queue[i];
    let cursor = '';
    const cursors = new Set<string>();
    for (let page = 0; ; page++) {
      if (canceled()) throw new Error('扫描已取消');
      if (page >= 1000 || cursors.has(cursor)) throw new Error('目录分页异常');
      cursors.add(cursor);
      const result = await provider.listFiles(session, folder.id, cursor);
      if (canceled()) throw new Error('扫描已取消');
      for (const item of result.entries) {
        const name = safeRelativePath(item.name);
        if (name.includes('/') || !item.id) throw new Error('网盘文件身份或名称异常');
        const path = safeRelativePath(folder.path ? (folder.path + '/' + name) : name);
        if (item.directory) {
          const old = visited.get(item.id);
          if (old !== undefined) {
            if (old !== path) throw new Error('重复目录身份或循环');
            continue;
          }
          const next = new Folder();
          next.id = item.id;
          next.path = path;
          next.depth = folder.depth + 1;
          if (next.depth > 64 || queue.length >= 10000) throw new Error('目录超过安全上限');
          visited.set(item.id, path);
          queue.push(next);
        } else {
          const key = targetKey(path) + '\u0000' + item.id;
          const old = files.get(key);
          if (old !== undefined) {
            if (old.fileId !== item.id || old.path !== path || old.size !== item.size) {
              throw new Error('多个文件映射到相同目标');
            }
            continue;
          }
          const f = new ScannedFile();
          f.fileId = item.id;
          f.path = path;
          f.size = item.size;
          files.set(key, f);
          if (files.size > 10000) throw new Error('文件数超过安全上限');
        }
      }
      if (!result.nextCursor) break;
      cursor = result.nextCursor;
    }
  }
  return Array.from(files.values());
}
