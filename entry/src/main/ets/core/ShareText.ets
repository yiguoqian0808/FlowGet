// 将分享文案与链接分离，不联网、不输出提取码。
export class LinkInput {
  url: string = '';
  name: string = '';
  size: number = -1;
  code: string = '';
}

function readCode(text: string): string {
  const m = /(?:提取码|访问码|密码|分享码|验证码|校验码|口令|pwd)\s*(?:是|为|[:：=])?\s*([A-Za-z0-9]{3,8})(?![A-Za-z0-9])/i.exec(text);
  return m ? m[1] : '';
}

function readUrlCode(url: string): string {
  const m = /[?&](?:pwd|passcode|code)=([A-Za-z0-9]{3,8})(?:[&#]|$)/i.exec(url);
  return m ? m[1] : '';
}

export function parseInputs(text: string): LinkInput[] {
  const result: LinkInput[] = [];
  if (text.length > 4000000) throw new Error('输入内容过长，请分批导入');
  const lines = text.split(/\r?\n/);
  for (const line of lines) {
    if (!line.trim()) continue;
    const cols = line.split('\t');
    // 保留原有 TSV 格式；正文中的 Tab 不视为文件路径。
    if (cols.length > 1 && /^https?:\/\/[^\s]+$/i.test(cols[0].trim())) {
      if (cols.length > 3) throw new Error('批量格式无效');
      const item = new LinkInput();
      item.url = cols[0].trim();
      item.code = readUrlCode(item.url);
      item.name = cols[1].trim();
      item.size = cols.length > 2 && cols[2].trim() !== '' ? Number(cols[2]) : -1;
      if (item.size !== -1 && (!Number.isSafeInteger(item.size) || item.size < 0)) throw new Error('文件大小无效');
      result.push(item);
      if (result.length > 10000) throw new Error('单批最多 10000 个链接');
      continue;
    }
    // 中文分享文本中使用已编码 URL；原始中文路径请先做 URL 编码。
    const re = /https?:\/\/[^\s<>"'，。；！？、【】（）《》「」『』…\u3400-\u9fff]+/gi;
    const items: LinkInput[] = [];
    const starts: number[] = [];
    const ends: number[] = [];
    let match: RegExpExecArray | null = re.exec(line);
    while (match !== null) {
      let value = match[0];
      // Markdown 链接的外层右括号不属于 URL，保留配对括号；同时去掉中英文分享文案尾标点。
      while (value.endsWith(')') && value.split(')').length > value.split('(').length) value = value.slice(0, -1);
      value = value.replace(/[.,;!?\]}"'。，；！？、…]+$/, '');
      const item = new LinkInput(); item.url = value;
      items.push(item); starts.push(match.index); ends.push(match.index + match[0].length);
      match = re.exec(line);
    }
    for (let i = 0; i < items.length; i++) {
      const suffix = line.substring(ends[i], i + 1 < items.length ? starts[i + 1] : line.length);
      const prefix = i === 0 ? line.substring(0, starts[i]) : '';
      items[i].code = readUrlCode(items[i].url) || readCode(suffix) || readCode(prefix);
      result.push(items[i]);
      if (result.length > 10000) throw new Error('单批最多 10000 个链接');
    }
    // 独立的提取码行仅关联紧邻的单个链接；不把码广播给多个链接。
    if (items.length === 0 && result.length > 0 && /^\s*(?:提取码|访问码|密码|分享码|验证码|校验码|口令|pwd)\s*(?:是|为|[:：=])?/i.test(line)) {
      const last = result[result.length - 1];
      if (!last.code) last.code = readCode(line);
    }
  }
  if (result.length === 0) throw new Error('未发现 HTTP 或 HTTPS 链接，请检查分享文本');
  return result;
}
