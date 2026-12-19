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
    task.relativePath === spec.path && (size < 0 || spec.size === size);
}
export class LocalEntry { exists: boolean = false; regular: boolean = false; size: number = -1; }
export interface LocalInspector { inspect(path: string): Promise<LocalEntry>; }
export class RecoveryPlan {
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
