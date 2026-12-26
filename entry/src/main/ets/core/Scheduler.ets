import { DownloadTask, TaskState, isLive } from './Models';
export function nextTasks(tasks: DownloadTask[], maxActive: number): DownloadTask[] {
  if (!Number.isInteger(maxActive) || maxActive < 1 || maxActive > 512) throw new Error('并发设置无效');
  const occupied = tasks.filter((t: DownloadTask) => isLive(t.status) || t.status === TaskState.Unknown).length;
  let quarkSlots = 2 - tasks.filter((t: DownloadTask) => t.provider === 'quark-guest' &&
    (isLive(t.status) || t.status === TaskState.Unknown)).length;
  return tasks.filter((t: DownloadTask) => {
    if (t.status !== TaskState.Pending) return false;
    if (t.provider !== 'quark-guest') return true;
    if (quarkSlots <= 0) return false;
    quarkSlots--;
    return true;
  }).slice(0, Math.max(0, maxActive - occupied));
}
export class Segment { start: number = 0; end: number = 0; }
// RCP 分片规划的纯逻辑基础，实际网络传输尚未接入。
export function planSegments(bytes: number, connections: number, minChunk: number = 1048576): Segment[] {
  if (!Number.isSafeInteger(bytes) || bytes < 0 || !Number.isInteger(connections) || connections < 1 || connections > 512 || !Number.isSafeInteger(minChunk) || minChunk < 1) throw new Error('分片参数无效');
  const result: Segment[] = [];
  if (bytes === 0) return result;
  const count = Math.max(1, Math.min(connections, Math.floor(bytes / minChunk)));
  const width = Math.floor(bytes / count); const extra = bytes % count; let start = 0;
  for (let i = 0; i < count; i++) { const s = new Segment(); s.start = start; s.end = start + width + (i < extra ? 1 : 0) - 1; result.push(s); start = s.end + 1; }
  return result;
}
export function validContentRange(header: string, start: number, end: number, total: number): boolean { return Number.isSafeInteger(start) && Number.isSafeInteger(end) && Number.isSafeInteger(total) && start >= 0 && end >= start && total > end && header.trim().toLowerCase() === `bytes ${start}-${end}/${total}`; }

export function canFallbackQuark(t: DownloadTask): boolean {
  return t.provider === 'quark-guest' && t.status === TaskState.Failed && !t.singleConnection &&
    t.engineId === 'rcp:' + t.id && t.received === 0 && t.error.startsWith('分片下载失败');
}

export function quarkProtocolFailure(t: DownloadTask): boolean {
  return t.provider === 'quark-guest' && t.status === TaskState.Failed && t.received === 0 &&
    !!t.engineId && !t.engineId.startsWith('rcp:') && /http protocol error/i.test(t.error);
}
