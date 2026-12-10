// 采用严格的跨设备路径规则，拒绝有歧义的名称，不静默重命名。
export function safeRelativePath(input: string): string {
  if (!input || input.length > 1024 || input.includes('\\') || input.startsWith('/') || input.endsWith('/')) throw new Error('文件路径不合法');
  const parts: string[] = input.split('/');
  parts.forEach((part: string) => {
    if (!part || part === '.' || part === '..' || part !== part.trim() || part.endsWith('.') || /[<>:"|?*\x00-\x1f\x7f]/.test(part) || part.length > 120 || /^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)/i.test(part)) throw new Error('文件名包含不支持的字符或路径');
  });
  return parts.join('/');
}
export function targetKey(path: string): string { return safeRelativePath(path).toLowerCase(); }
export function validateDirectUrl(input: string): string {
  const text = input.trim();
  if (text.length > 8192 || !/^https?:\/\/[^\s/@?#]+(?:\/[^\s]*|\?[^\s]*)?$/i.test(text) || /[\x00-\x20\x7f]/.test(text)) throw new Error('请输入完整 HTTP 或 HTTPS 下载链接');
  if (text.includes('\\')) throw new Error('下载链接包含非法字符');
  return text.split('#')[0];
}
export function urlFileName(url: string): string {
  const path = url.split('?')[0].split('#')[0].replace(/^https?:\/\/[^/]+/i, '');
  const tail = path.split('/').pop() || 'download.bin';
  try { const decoded = decodeURIComponent(tail); if (decoded.includes('/')) return 'download.bin'; return safeRelativePath(decoded); } catch (_) { return 'download.bin'; }
}
