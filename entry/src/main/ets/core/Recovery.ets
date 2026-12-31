import { DownloadTask, TaskState, TransferSpec, isReserved } from './Models';
import { targetKey } from './PathPolicy';

// 仅用于冷启动加载。RCP 的 worker 和分片位图只存在于原进程，不能用旧 ID 查询或续写。
export function detachExpiredRange(task: DownloadTask): boolean {
  if (!task.id || task.engineId !== 'rcp:' + task.id ||
    task.status === TaskState.Unknown || task.status === TaskState.Completed) return false;
  task.engineId = '';
  task.speedBps = 0;
  if (task.status !== TaskState.Failed || task.error === '应用重启后分片会话已重置，请点击重试') {
    task.error = '应用重启后分片会话已结束，点击重试将重新下载';
  }
  task.status = TaskState.Failed;
  return true;
}

export function sameShareFile(task: DownloadTask, spec: TransferSpec): boolean {
  const size = task.expectedBytes >= 0 ? task.expectedBytes : task.total;
  return task.provider === spec.provider && task.fileId.length > 0 && task.fileId === spec.fileId &&
    (task.sourcePath || task.relativePath) === spec.path && (size < 0 || spec.size === size);
}
export class LocalEntry { exists: boolean = false; regular: boolean = false; size: number = -1; }
export interface LocalInspector { inspect(path: string): Promise<LocalEntry>; }
export class RecoveryPlan {
  renamed: number = 0;
  candidates: TransferSpec[] = []; complete: number = 0; active: number = 0;
  duplicates: number = 0; conflicts: string[] = []; scanned: number = 0;
}
// 先建立目标身份索引，再进行本地预检；未知大小绝不猜测为完成。
export async function planRecovery(specs: TransferSpec[], existing: DownloadTask[], files: LocalInspector): Promise<RecoveryPlan> {
  const plan = new RecoveryPlan();
  const seen = new Map<string, TransferSpec>();
  const reserved = new Set<string>();
  const directories = new Set<string>();
  const fileTargets = new Set<string>();
  existing.filter((t: DownloadTask) => isReserved(t.status) || t.engineId.length > 0).forEach((t: DownloadTask) => reserved.add(targetKey(t.relativePath)));
  for (const spec of specs) {
    const key = targetKey(spec.path);
    const previous = seen.get(key);
    if (previous !== undefined) {
      if (previous.path === spec.path && previous.provider === spec.provider && previous.fileId === spec.fileId && previous.size === spec.size) plan.duplicates++;
      else plan.conflicts.push(spec.path);
      continue;
    }
    seen.set(key, spec); plan.scanned++;
    let slash = key.indexOf('/');
    if (directories.has(key)) plan.conflicts.push(spec.path);
    while (slash >= 0) {
      const parent = key.substring(0, slash);
      if (fileTargets.has(parent) || reserved.has(parent)) plan.conflicts.push(spec.path);
      directories.add(parent); slash = key.indexOf('/', slash + 1);
    }
    fileTargets.add(key);
    if (reserved.has(key)) { plan.active++; continue; }
    const local = await files.inspect(spec.path);
    if (!local.exists) plan.candidates.push(spec);
    else if (local.regular && spec.size >= 0 && local.size === spec.size) plan.complete++;
    else plan.conflicts.push(spec.path);
  }
  return plan;
}

function numberedTarget(path: string, n: number): string {
  const slash = path.lastIndexOf('/') + 1;
  const dir = path.slice(0, slash);
  const leaf = path.slice(slash);
  const dot = leaf.lastIndexOf('.');
  const ext = dot > 0 ? leaf.slice(dot) : '';
  const suffix = ' (' + n.toString() + ')' + ext;
  const room = Math.min(120, 1024 - dir.length) - suffix.length;
  if (room < 1) throw new Error('路径过长，无法为同名文件添加编号');
  let base = (dot > 0 ? leaf.slice(0, dot) : leaf).slice(0, room);
  const last = base.charCodeAt(base.length - 1);
  if (last >= 0xD800 && last <= 0xDBFF) base = base.slice(0, -1);
  return dir + (base || '_') + suffix;
}

// 仅用于用户新建下载。重试仍使用 planRecovery 核对原目标，禁止并发写入同一路径。
export async function planNewDownloads(specs: TransferSpec[], existing: DownloadTask[], files: LocalInspector): Promise<RecoveryPlan> {
  const plan = new RecoveryPlan();
  const occupied = new Set<string>();
  const folders = new Set<string>();
  const counters = new Map<string, number>();
  const addParents = (key: string): void => {
    let slash = key.indexOf('/');
    while (slash >= 0) {
      folders.add(key.slice(0, slash));
      slash = key.indexOf('/', slash + 1);
    }
  };
  for (const t of existing) {
    if (t.status === TaskState.Completed && t.savedToAlbum && !t.albumCleanupPending) continue;
    const key = targetKey(t.relativePath);
    occupied.add(key);
    addParents(key);
  }
  for (const spec of specs) addParents(targetKey(spec.path));
  const checked = new Set<string>();
  for (const spec of specs) {
    plan.scanned++;
    const original = targetKey(spec.path);
    let slash = original.indexOf('/');
    while (slash >= 0) {
      const parent = original.slice(0, slash);
      if (!checked.has(parent)) {
        const local = await files.inspect(spec.path.slice(0, slash));
        if (occupied.has(parent) || local.regular) throw new Error('目标目录已被文件占用，请更换下载目录');
        checked.add(parent);
      }
      slash = original.indexOf('/', slash + 1);
    }
    let path = spec.path;
    let key = original;
    let count = counters.get(original) || 0;
    while (occupied.has(key) || folders.has(key) || (await files.inspect(path)).exists) {
      occupied.add(key);
      if (++count > 100000) throw new Error('同名文件过多，请更换下载目录');
      path = numberedTarget(spec.sourcePath || spec.path, count);
      key = targetKey(path);
    }
    counters.set(original, count);
    occupied.add(key);
    const copy = new TransferSpec();
    copy.path = path;
    copy.sourcePath = spec.sourcePath || spec.path;
    copy.fileId = spec.fileId;
    copy.provider = spec.provider;
    copy.qualityLabel = spec.qualityLabel;
    copy.size = spec.size;
    copy.url = spec.url;
    copy.audioUrl = spec.audioUrl;
    if (path !== copy.sourcePath) plan.renamed++;
    plan.candidates.push(copy);
  }
  return plan;
}
