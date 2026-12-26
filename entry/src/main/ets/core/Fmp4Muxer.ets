// Pure ISO BMFF (fragmented MP4 / DASH .m4s) streaming remuxer.
// Merges one video fMP4 track (track_ID=1) and one audio fMP4 track (track_ID=2)
// into a single standard playable .mp4 without re-encoding or loading mdat into RAM.

export interface ByteSource {
  size: number;
  read(offset: number, length: number): Uint8Array;
}

export interface ByteSink {
  write(chunk: Uint8Array): void;
}

class Mp4Box {
  type: string = '';
  offset: number = 0;
  size: number = 0;
  headerSize: number = 8;
}

class FragmentPair {
  moofOffset: number = 0;
  moofSize: number = 0;
  mdatOffset: number = 0;
  mdatSize: number = 0;
}

class ParsedFmp4 {
  moov: Uint8Array = new Uint8Array(0);
  fragments: FragmentPair[] = [];
}

const STREAM_CHUNK_SIZE = 262144; // 256 KiB

function readU32(buf: Uint8Array, off: number): number {
  return ((buf[off] << 24) | (buf[off + 1] << 16) | (buf[off + 2] << 8) | buf[off + 3]) >>> 0;
}

function writeU32(buf: Uint8Array, off: number, val: number): void {
  buf[off] = (val >>> 24) & 0xFF;
  buf[off + 1] = (val >>> 16) & 0xFF;
  buf[off + 2] = (val >>> 8) & 0xFF;
  buf[off + 3] = val & 0xFF;
}

function readFourCC(buf: Uint8Array, off: number): string {
  return String.fromCharCode(buf[off], buf[off + 1], buf[off + 2], buf[off + 3]);
}

function writeFourCC(buf: Uint8Array, off: number, code: string): void {
  for (let i = 0; i < 4; i++) buf[off + i] = code.charCodeAt(i) & 0xFF;
}

function scanTopBoxes(src: ByteSource): Mp4Box[] {
  const boxes: Mp4Box[] = [];
  let pos = 0;
  while (pos + 8 <= src.size) {
    const hdr = src.read(pos, Math.min(16, src.size - pos));
    if (hdr.length < 8) break;
    let size = readU32(hdr, 0);
    const type = readFourCC(hdr, 4);
    let headerSize = 8;
    if (size === 1) {
      if (hdr.length < 16) break;
      const hi = readU32(hdr, 8);
      const lo = readU32(hdr, 12);
      size = hi * 4294967296 + lo;
      headerSize = 16;
    } else if (size === 0) {
      size = src.size - pos;
    }
    if (size < headerSize || pos + size > src.size) break;
    const box = new Mp4Box();
    box.type = type;
    box.offset = pos;
    box.size = size;
    box.headerSize = headerSize;
    boxes.push(box);
    pos += size;
  }
  return boxes;
}

function parseChildBoxes(buf: Uint8Array, start: number, end: number): Mp4Box[] {
  const boxes: Mp4Box[] = [];
  let pos = start;
  while (pos + 8 <= end) {
    let size = readU32(buf, pos);
    const type = readFourCC(buf, pos + 4);
    let headerSize = 8;
    if (size === 1 && pos + 16 <= end) {
      size = readU32(buf, pos + 8) * 4294967296 + readU32(buf, pos + 12);
      headerSize = 16;
    } else if (size === 0) {
      size = end - pos;
    }
    if (size < headerSize || pos + size > end) break;
    const box = new Mp4Box();
    box.type = type;
    box.offset = pos;
    box.size = size;
    box.headerSize = headerSize;
    boxes.push(box);
    pos += size;
  }
  return boxes;
}

function parseFmp4(src: ByteSource): ParsedFmp4 {
  const top = scanTopBoxes(src);
  const out = new ParsedFmp4();
  let pendingMoof: Mp4Box | undefined = undefined;
  for (const box of top) {
    if (box.type === 'moov' && out.moov.length === 0) {
      if (box.size > 16 * 1024 * 1024) throw new Error('MP4 moov 过大');
      out.moov = src.read(box.offset, box.size);
    } else if (box.type === 'moof') {
      pendingMoof = box;
    } else if (box.type === 'mdat' && pendingMoof) {
      const pair = new FragmentPair();
      pair.moofOffset = pendingMoof.offset;
      pair.moofSize = pendingMoof.size;
      pair.mdatOffset = box.offset;
      pair.mdatSize = box.size;
      out.fragments.push(pair);
      pendingMoof = undefined;
    }
  }
  if (out.moov.length < 16 || out.fragments.length === 0) {
    throw new Error('音视频分段格式不完整，无法合并');
  }
  return out;
}

function wrapBox(type: string, children: Uint8Array[]): Uint8Array {
  let total = 8;
  for (const c of children) total += c.length;
  const out = new Uint8Array(total);
  writeU32(out, 0, total);
  writeFourCC(out, 4, type);
  let pos = 8;
  for (const c of children) {
    out.set(c, pos);
    pos += c.length;
  }
  return out;
}

function rewriteTrakId(trakBytes: Uint8Array, trackId: number): Uint8Array {
  const copy = new Uint8Array(trakBytes.length);
  copy.set(trakBytes);
  const children = parseChildBoxes(copy, 8, copy.length);
  for (const c of children) {
    if (c.type === 'tkhd' && c.size >= 24) {
      const ver = copy[c.offset + 8];
      const idOff = c.offset + (ver === 1 ? 28 : 20);
      if (idOff + 4 <= c.offset + c.size) writeU32(copy, idOff, trackId);
    }
  }
  return copy;
}

function rewriteTrexId(trexBytes: Uint8Array, trackId: number): Uint8Array {
  const copy = new Uint8Array(trexBytes.length);
  copy.set(trexBytes);
  if (copy.length >= 16) writeU32(copy, 12, trackId);
  return copy;
}

function rewriteMvhdNextTrackId(mvhdBytes: Uint8Array, nextId: number): Uint8Array {
  const copy = new Uint8Array(mvhdBytes.length);
  copy.set(mvhdBytes);
  if (copy.length >= 16) writeU32(copy, copy.length - 4, nextId);
  return copy;
}

function buildFtyp(): Uint8Array {
  const out = new Uint8Array(28);
  writeU32(out, 0, 28);
  writeFourCC(out, 4, 'ftyp');
  writeFourCC(out, 8, 'isom');
  writeU32(out, 12, 0x200);
  writeFourCC(out, 16, 'isom');
  writeFourCC(out, 20, 'iso5');
  writeFourCC(out, 24, 'mp42');
  return out;
}

function buildMergedMoov(videoMoov: Uint8Array, audioMoov: Uint8Array): Uint8Array {
  const vChildren = parseChildBoxes(videoMoov, 8, videoMoov.length);
  const aChildren = parseChildBoxes(audioMoov, 8, audioMoov.length);
  let mvhd: Uint8Array | undefined = undefined;
  let vTrak: Uint8Array | undefined = undefined;
  let aTrak: Uint8Array | undefined = undefined;
  const mvexChildren: Uint8Array[] = [];

  for (const c of vChildren) {
    const slice = videoMoov.subarray(c.offset, c.offset + c.size);
    if (c.type === 'mvhd' && !mvhd) mvhd = rewriteMvhdNextTrackId(slice, 3);
    else if (c.type === 'trak' && !vTrak) vTrak = rewriteTrakId(slice, 1);
    else if (c.type === 'mvex') {
      for (const mc of parseChildBoxes(videoMoov, c.offset + c.headerSize, c.offset + c.size)) {
        const mSlice = videoMoov.subarray(mc.offset, mc.offset + mc.size);
        if (mc.type === 'trex') mvexChildren.push(rewriteTrexId(mSlice, 1));
        else if (mc.type === 'mehd') mvexChildren.push(mSlice);
      }
    }
  }
  for (const c of aChildren) {
    const slice = audioMoov.subarray(c.offset, c.offset + c.size);
    if (c.type === 'trak' && !aTrak) aTrak = rewriteTrakId(slice, 2);
    else if (c.type === 'mvex') {
      for (const mc of parseChildBoxes(audioMoov, c.offset + c.headerSize, c.offset + c.size)) {
        if (mc.type === 'trex') {
          mvexChildren.push(rewriteTrexId(audioMoov.subarray(mc.offset, mc.offset + mc.size), 2));
        }
      }
    }
  }
  if (!mvhd || !vTrak || !aTrak) throw new Error('MP4 轨道元数据缺失，无法合并');
  const moovChildren: Uint8Array[] = [mvhd, vTrak, aTrak];
  if (mvexChildren.length > 0) moovChildren.push(wrapBox('mvex', mvexChildren));
  return wrapBox('moov', moovChildren);
}

function patchMoof(moofBytes: Uint8Array, trackId: number, seqNum: number): Uint8Array {
  const copy = new Uint8Array(moofBytes.length);
  copy.set(moofBytes);
  const children = parseChildBoxes(copy, 8, copy.length);
  for (const c of children) {
    if (c.type === 'mfhd' && c.size >= 16) {
      writeU32(copy, c.offset + 12, seqNum);
    } else if (c.type === 'traf') {
      for (const tc of parseChildBoxes(copy, c.offset + c.headerSize, c.offset + c.size)) {
        if (tc.type === 'tfhd' && tc.size >= 16) {
          writeU32(copy, tc.offset + 12, trackId);
        }
      }
    }
  }
  return copy;
}

function copyRange(src: ByteSource, offset: number, length: number, sink: ByteSink): void {
  let pos = offset;
  let remain = length;
  while (remain > 0) {
    const step = Math.min(remain, STREAM_CHUNK_SIZE);
    const chunk = src.read(pos, step);
    if (chunk.length !== step) throw new Error('读取音视频数据失败');
    sink.write(chunk);
    pos += step;
    remain -= step;
  }
}

export function muxFmp4(videoSrc: ByteSource, audioSrc: ByteSource, sink: ByteSink): void {
  const v = parseFmp4(videoSrc);
  const a = parseFmp4(audioSrc);
  sink.write(buildFtyp());
  sink.write(buildMergedMoov(v.moov, a.moov));

  let vi = 0;
  let ai = 0;
  let seq = 1;
  while (vi < v.fragments.length || ai < a.fragments.length) {
    if (vi < v.fragments.length) {
      const f = v.fragments[vi++];
      const moof = videoSrc.read(f.moofOffset, f.moofSize);
      sink.write(patchMoof(moof, 1, seq++));
      copyRange(videoSrc, f.mdatOffset, f.mdatSize, sink);
    }
    if (ai < a.fragments.length) {
      const f = a.fragments[ai++];
      const moof = audioSrc.read(f.moofOffset, f.moofSize);
      sink.write(patchMoof(moof, 2, seq++));
      copyRange(audioSrc, f.mdatOffset, f.mdatSize, sink);
    }
  }
}
