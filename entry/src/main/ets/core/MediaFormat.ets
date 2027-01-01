export class MediaFormat {
  kind: string = '';
  extension: string = '';
  animated: boolean = false;

  constructor(kind: string, extension: string, animated: boolean = false) {
    this.kind = kind;
    this.extension = extension;
    this.animated = animated;
  }
}

// Keep a short extension-free title. Even 64 three-byte characters leave space for the suffix.
export function albumTitle(leaf: string): string {
  const base = leaf.replace(/\.[a-zA-Z0-9]{1,8}$/, '');
  return base.replace(/[^a-zA-Z0-9\u3400-\u9fff_-]+/g, '_')
    .replace(/^[_-]+/, '').slice(0, 64).replace(/[_-]+$/, '') || 'FlowGet';
}

function ascii(bytes: Uint8Array, start: number, length: number): string {
  let out = '';
  for (let i = start; i < start + length && i < bytes.length; i++) out += String.fromCharCode(bytes[i]);
  return out;
}

/** Only confirmed file signatures are sent to the system album; suffixes and URL parameters are untrusted. */
export function identifyMedia(bytes: Uint8Array): MediaFormat | undefined {
  if (bytes.length < 12) return undefined;
  if (bytes[0] === 0xFF && bytes[1] === 0xD8 && bytes[2] === 0xFF) return new MediaFormat('image', 'jpg');
  if (bytes[0] === 0x89 && ascii(bytes, 1, 3) === 'PNG') return new MediaFormat('image', 'png');
  if (ascii(bytes, 0, 6) === 'GIF87a' || ascii(bytes, 0, 6) === 'GIF89a') return new MediaFormat('image', 'gif', true);
  if (ascii(bytes, 0, 4) === 'RIFF' && ascii(bytes, 8, 4) === 'WEBP') {
    const header = ascii(bytes, 12, Math.min(116, bytes.length - 12));
    return new MediaFormat('image', 'webp', header.includes('ANIM') ||
      (header.startsWith('VP8X') && bytes.length > 20 && (bytes[20] & 2) !== 0));
  }
  if (ascii(bytes, 0, 2) === 'BM') return new MediaFormat('image', 'bmp');
  if (ascii(bytes, 4, 4) === 'ftyp') {
    const brand = ascii(bytes, 8, 4);
    if (brand === 'avif' || brand === 'avis') return new MediaFormat('image', 'avif', brand === 'avis');
    if (['heic', 'heix', 'hevc', 'hevx', 'mif1', 'msf1'].includes(brand)) return new MediaFormat('image', 'heic', brand === 'msf1');
    if (brand === 'qt  ') return new MediaFormat('video', 'mov');
    if (['isom', 'iso2', 'iso5', 'iso6', 'mp41', 'mp42', 'M4V ', 'avc1', 'hvc1', 'hev1'].includes(brand)) {
      return new MediaFormat('video', 'mp4');
    }
  }
  if (bytes[0] === 0x1A && bytes[1] === 0x45 && bytes[2] === 0xDF && bytes[3] === 0xA3 &&
    ascii(bytes, 0, bytes.length).toLowerCase().includes('webm')) return new MediaFormat('video', 'webm');
  return undefined;
}

const ALBUM_MEDIA_EXTENSIONS: string[] = [
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'avif', 'heic', 'heif',
  'mp4', 'mov', 'm4v', 'webm'
];

/** Quick path-extension heuristic used only to decide whether to show the first-time album permission guide. */
export function isLikelyAlbumMediaPath(path: string): boolean {
  const clean = path.split('?')[0].split('#')[0];
  const dot = clean.lastIndexOf('.');
  if (dot < 0 || dot >= clean.length - 1) return false;
  const ext = clean.substring(dot + 1).toLowerCase();
  return ALBUM_MEDIA_EXTENSIONS.includes(ext);
}

/**
 * Select the best stream index for a preferred video quality cap (e.g. 'highest', '1080p', '720p', '540p', '360p').
 * - 'highest': picks the highest available height.
 * - Specific cap (e.g. '720p'): picks the highest available height <= cap (automatic downward degradation,
 *   e.g. [1080, 540, 360] with '720p' -> 540).
 * - Fallback: if every available stream is higher than the cap, picks the lowest available height so resolution succeeds.
 */
export function pickQualityIndex(heights: number[], preference: string): number {
  if (heights.length === 0) return -1;
  const match = /^([0-9]+)p$/i.exec((preference || '').trim());
  if (!match) {
    let bestIdx = -1;
    let bestH = -1;
    for (let i = 0; i < heights.length; i++) {
      const h = heights[i];
      if (h > 0 && h > bestH) {
        bestH = h;
        bestIdx = i;
      }
    }
    return bestIdx;
  }
  const cap = Number(match[1]);
  let bestUnderIdx = -1;
  let bestUnderH = -1;
  let lowestOverIdx = -1;
  let lowestOverH = Number.MAX_SAFE_INTEGER;
  for (let i = 0; i < heights.length; i++) {
    const h = heights[i];
    if (h <= 0) continue;
    if (h <= cap) {
      if (h > bestUnderH) {
        bestUnderH = h;
        bestUnderIdx = i;
      }
    } else if (h < lowestOverH) {
      lowestOverH = h;
      lowestOverIdx = i;
    }
  }
  return bestUnderIdx >= 0 ? bestUnderIdx : lowestOverIdx;
}
