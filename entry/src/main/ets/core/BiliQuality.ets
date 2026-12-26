// B 站普通视频单文件流。请求上限和实际返回档位必须分别处理。
export function biliQn(preference: string): number {
  switch (preference) {
    case '360p': return 16;
    case '540p': return 32;
    case '720p': return 64;
    case '1080p': return 80;
    default: return 127;
  }
}

export function biliQualityLabel(qn: number): string {
  switch (qn) {
    case 16: return '360P';
    case 32: return '480P';
    case 64: return '720P';
    case 74: return '720P 60帧';
    case 80: return '1080P';
    case 112: return '1080P+';
    case 116: return '1080P 60帧';
    case 120: return '4K';
    case 125: return 'HDR';
    case 126: return '杜比视界';
    case 127: return '8K';
    default: return '';
  }
}

export class BiliDashTrack {
  id: number = 0;
  url: string = '';
  bandwidth: number = 0;
  codecid: number = 0;
}

function codecRank(codecid: number): number {
  // H.264 (7) 兼容性最好，其次 HEVC (12)，最后 AV1 (13)
  if (codecid === 7) return 3;
  if (codecid === 12) return 2;
  if (codecid === 13) return 1;
  return 0;
}

/** 按清晰度偏好（最高 / 1080p / 720p / 540p / 360p）选择 B 站 DASH 视频流，自动向下逐级降级。 */
export function pickBiliDashVideo(tracks: BiliDashTrack[], preference: string): BiliDashTrack | undefined {
  const valid = tracks.filter((t: BiliDashTrack) => t && t.id > 0 && biliMediaUrl(t.url));
  if (valid.length === 0) return undefined;
  const cap = preference === 'highest' ? 999 : biliQn(preference);
  const under = valid.filter((t: BiliDashTrack) => t.id <= cap);
  const pool = under.length > 0 ? under : valid;
  const preferLowest = under.length === 0;
  pool.sort((a: BiliDashTrack, b: BiliDashTrack) => {
    if (a.id !== b.id) return preferLowest ? (a.id - b.id) : (b.id - a.id);
    // 4K/8K/HDR (id >= 120) 优先高码率，普通档优先 H.264/HEVC 兼容性
    if (a.id < 120 && a.codecid !== b.codecid) return codecRank(b.codecid) - codecRank(a.codecid);
    return b.bandwidth - a.bandwidth;
  });
  return pool[0];
}

export function pickBiliDashAudio(tracks: BiliDashTrack[]): BiliDashTrack | undefined {
  const valid = tracks.filter((t: BiliDashTrack) => t && biliMediaUrl(t.url));
  if (valid.length === 0) return undefined;
  valid.sort((a: BiliDashTrack, b: BiliDashTrack) => (b.bandwidth - a.bandwidth) || (b.id - a.id));
  return valid[0];
}

export function biliMediaUrl(url: string): boolean {
  return /^https:\/\/(?:[a-z0-9-]+\.)+bilivideo\.(?:com|cn)(?::443)?\//i.test(url);
}

export function biliPart(url: string, first: number, pages: number[]): number {
  const p = /[?&]p=(\d+)(?:[&#]|$)/.exec(url);
  const part = p ? Number(p[1]) : 1;
  const cid = part === 1 ? first : pages[part - 1];
  if (!Number.isSafeInteger(cid) || cid <= 0) throw new Error('B 站未找到指定分 P');
  return cid;
}
