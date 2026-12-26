export enum TaskState { Pending='pending', Preparing='preparing', Running='running', Waiting='waiting', Paused='paused', Completed='completed', Failed='failed', Unknown='unknown' }
export class DownloadTask {
  id: string = '';
  batchId: string = '';
  provider: string = 'direct';
  qualityLabel: string = '';
  fileId: string = '';
  sourceUrl: string = '';
  audioUrl: string = '';
  relativePath: string = '';
  sourcePath: string = '';
  expectedBytes: number = -1;
  received: number = 0;
  total: number = -1;
  speedBps: number = 0;
  status: TaskState = TaskState.Pending;
  engineId: string = '';
  singleConnection: boolean = false;
  quarkTempUsed: boolean = false;
  error: string = '';
  albumPending: boolean = false;
  savedToAlbum: boolean = false;
  albumCleanupPending: boolean = false;
  albumSourceIno: string = '';
  albumError: string = '';
  createdAt: number = 0;
  updatedAt: number = 0;
}
export class TransferSpec {
  sourcePath: string = '';
  fileId: string = '';
  url: string = '';
  audioUrl: string = '';
  path: string = '';
  size: number = -1;
  provider: string = 'direct';
  qualityLabel: string = '';
}
export class Snapshot {
  total: number = 0; completed: number = 0; failed: number = 0;
  active: number = 0; waiting: number = 0; paused: number = 0; unknown: number = 0;
  received: number = 0; knownTotal: number = 0; unknownSizes: number = 0;
}
export function isReserved(state: TaskState): boolean {
  return state !== TaskState.Failed && state !== TaskState.Completed;
}
export function isLive(state: TaskState): boolean {
  return state === TaskState.Preparing || state === TaskState.Running || state === TaskState.Waiting;
}
export function summarize(tasks: DownloadTask[]): Snapshot {
  const s = new Snapshot();
  s.total = tasks.length;
  tasks.forEach((t: DownloadTask) => {
    if (t.status === TaskState.Completed) s.completed++;
    else if (t.status === TaskState.Failed) s.failed++;
    else if (t.status === TaskState.Pending) s.waiting++;
    else if (t.status === TaskState.Paused) s.paused++;
    else if (t.status === TaskState.Unknown) s.unknown++;
    else s.active++;
    s.received += Math.max(0, t.received);
    if (t.total >= 0) s.knownTotal += t.total; else s.unknownSizes++;
  });
  return s;
}
export function batchPercent(s: Snapshot): number {
  if (s.total === 0) return 0;
  if (s.completed === s.total) return 100;
  return Math.min(99, Math.floor(s.completed * 100 / s.total));
}

export class BatchSummary { id: string = ''; title: string = ''; stats: Snapshot = new Snapshot(); createdAt: number = 0; }
export class HistoryEntry {
  id: string = '';
  batchId: string = '';
  provider: string = 'direct';
  relativePath: string = '';
  size: number = -1;
  status: string = 'completed';
  accountId: string = '';
  finishedAt: number = 0;
}
export function groupBatches(tasks: DownloadTask[]): BatchSummary[] {
  const groups = new Map<string, DownloadTask[]>();
  tasks.forEach((t: DownloadTask) => { const group = groups.get(t.batchId); if (group) group.push(t); else groups.set(t.batchId,[t]); });
  const out: BatchSummary[] = [];
  groups.forEach((group: DownloadTask[], id: string) => { const s = new BatchSummary(); s.id = id; s.title = group[0].relativePath.split('/')[0]; s.createdAt = group[0].createdAt; s.stats = summarize(group); out.push(s); });
  return out.sort((a: BatchSummary,b: BatchSummary) => b.createdAt-a.createdAt);
}
