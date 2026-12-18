class SpeedSample {
  bytes: number = 0;
  at: number = 0;
  constructor(bytes: number, at: number) {
    this.bytes = bytes;
    this.at = at;
  }
}

// 同一分片重试时只统计新增的有效区间，整片写入时补齐未上报的尾部。
export class ChunkProgress {
  private peak: number = 0;

  advance(bytes: number, length: number): number {
    if (!Number.isSafeInteger(bytes) || bytes <= this.peak || bytes > length) return 0;
    const delta = bytes - this.peak;
    this.peak = bytes;
    return delta;
  }
}

export class SpeedWindow {
  private samples: SpeedSample[] = [];
  private speed: number = 0;

  update(bytes: number, now: number): number {
    const win = this.samples;
    const last = win[win.length - 1];
    if (last && (bytes < last.bytes || now < last.at)) {
      win.length = 0;
      this.speed = 0;
    }
    win.push(new SpeedSample(bytes, now));
    while (win.length > 2 && now - win[0].at > 5000) {
      win.shift();
    }
    const elapsed = now - win[0].at;
    if (elapsed >= 400) {
      this.speed = Math.floor((bytes - win[0].bytes) * 1000 / elapsed);
    }
    return this.speed;
  }
}

// UI only. Never use provisional bytes to decide completion or resume offsets.
export function displayBytes(saved: number, incoming: number, total: number): number {
  if (!Number.isSafeInteger(incoming) || incoming <= saved) return saved;
  return total > 0 ? Math.min(total, incoming) : incoming;
}
