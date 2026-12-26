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
    case 80: case 112: return '1080P';
    case 116: return '1080P 60帧';
    case 120: return '4K';
    case 125: return 'HDR';
    case 126: return '杜比视界';
    case 127: return '8K';
    default: return '';
  }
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
