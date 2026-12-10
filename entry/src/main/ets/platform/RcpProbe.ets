import { rcp } from '@kit.RemoteCommunicationKit';
// 首版仅提供可独立真机验证的 RCP 探测；不将响应整体读入内存作为大文件下载方式。
export async function probeHttpStatus(url: string): Promise<number> {
  const session = rcp.createSession();
  try { const response = await session.fetch(new rcp.Request(url, 'HEAD')); return response.statusCode; }
  finally { session.close(); }
}
