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
    return new MediaFormat('image', 'webp', header.includes('ANIM'));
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
