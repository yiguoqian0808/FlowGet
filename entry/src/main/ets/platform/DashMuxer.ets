import { fileIo as fs } from '@kit.CoreFileKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { ByteSink, ByteSource, muxFmp4 } from '../core/Fmp4Muxer';
import { biliMediaUrl } from '../core/BiliQuality';
import { biliHeaders } from './BilibiliResolver';
import { getAccountCookie } from './AccountStore';

class FileByteSource implements ByteSource {
  size: number;
  private fd: number;

  constructor(fd: number, size: number) {
    this.fd = fd;
    this.size = size;
  }

  read(offset: number, length: number): Uint8Array {
    const buf = new ArrayBuffer(length);
    const n = fs.readSync(this.fd, buf, { offset, length });
    return new Uint8Array(buf, 0, Math.max(0, n));
  }
}

class FileByteSink implements ByteSink {
  private fd: number;

  constructor(fd: number) {
    this.fd = fd;
  }

  write(chunk: Uint8Array): void {
    if (chunk.length === 0) return;
    const ab = chunk.buffer.slice(chunk.byteOffset, chunk.byteOffset + chunk.byteLength);
    fs.writeSync(this.fd, ab);
  }
}

async function downloadAudioFile(audioUrl: string, destPath: string, provider: string): Promise<void> {
  if (provider === 'bilibili' && !biliMediaUrl(audioUrl)) {
    throw new Error('B 站音频地址无效');
  }
  const session = rcp.createSession({
    requestConfiguration: {
      transfer: { autoRedirect: true, timeout: { connectMs: 12000, transferMs: 60000 } }
    }
  });
  try {
    const reqHeaders: rcp.RequestHeaders = {};
    if (provider === 'bilibili') {
      const h = biliHeaders();
      const keys = Object.keys(h);
      for (const k of keys) reqHeaders[k] = h[k];
      const ck = getAccountCookie('bilibili');
      if (ck) reqHeaders['Cookie'] = ck;
    }
    const req = new rcp.Request(audioUrl, 'GET', reqHeaders);
    const resp = await session.fetch(req);
    if (resp.statusCode < 200 || resp.statusCode >= 300 || !resp.body || resp.body.byteLength < 64) {
      throw new Error('下载伴音流失败（HTTP ' + resp.statusCode.toString() + '）');
    }
    const f: fs.File = await fs.open(destPath, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE);
    try {
      await fs.write(f.fd, resp.body);
    } finally {
      await fs.close(f);
    }
  } finally {
    session.close();
  }
}

function safeUnlink(path: string): void {
  try {
    if (fs.accessSync(path)) fs.unlinkSync(path);
  } catch (_) {}
}

/**
 * 下载 DASH 伴音流并与已下载的视频流无损流式混流为标准 MP4，
 * 成功后原子替换 videoTempPath 并返回最终 MP4 字节数。
 */
export async function muxDashAudioIntoVideo(videoTempPath: string, audioUrl: string, provider: string): Promise<number> {
  const audioPath = videoTempPath + '.audio';
  const muxPath = videoTempPath + '.mux';
  safeUnlink(audioPath);
  safeUnlink(muxPath);
  try {
    await downloadAudioFile(audioUrl, audioPath, provider);
    const vStat = fs.statSync(videoTempPath);
    const aStat = fs.statSync(audioPath);
    const vf = fs.openSync(videoTempPath, fs.OpenMode.READ_ONLY);
    const af = fs.openSync(audioPath, fs.OpenMode.READ_ONLY);
    const of = fs.openSync(muxPath, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE);
    try {
      muxFmp4(
        new FileByteSource(vf.fd, vStat.size),
        new FileByteSource(af.fd, aStat.size),
        new FileByteSink(of.fd)
      );
    } finally {
      try { fs.closeSync(vf); } catch (_) {}
      try { fs.closeSync(af); } catch (_) {}
      try { fs.closeSync(of); } catch (_) {}
    }
    const outStat = fs.statSync(muxPath);
    if (outStat.size <= 1024) throw new Error('混流输出文件异常');
    safeUnlink(audioPath);
    safeUnlink(videoTempPath);
    fs.renameSync(muxPath, videoTempPath);
    return outStat.size;
  } catch (e) {
    safeUnlink(audioPath);
    safeUnlink(muxPath);
    throw e instanceof Error ? e : new Error(String(e));
  }
}
